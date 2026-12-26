'use strict';

const {
  app,
  BrowserWindow,
  ipcMain,
  protocol,
  net,
  Tray,
  Menu,
  session,
  screen,
  shell,
  Notification,
} = require('electron');
const path = require('path');
const fs = require('fs');
const os = require('os');
const crypto = require('crypto');
const { pathToFileURL } = require('url');
const {
  createStore,
  whichDb,
  exportSnapshot,
  importSnapshot,
  isSnapshotEmpty,
} = require('./db');
const { whisperInfo, transcribe } = require('./whisper');

const APP_ROOT = path.join(__dirname, '..');
const WEB_ROOT = path.join(APP_ROOT, 'web');
const ENGINE_ROOT = path.join(APP_ROOT, 'engine');
const WEB_URL = 'app://float/index.html';

let store;
let whisper;
let mainWindow = null;
let overlayWindow = null;
let tray = null;
let isQuitting = false;
let dataVersion = 0;

// ---------------------------------------------------------------------------
// Cross-device sync state (snapshot based; see server/sync-server.mjs)
// ---------------------------------------------------------------------------

const SYNC_POLICIES = ['ask', 'local', 'remote'];
const SYNC_CHECK_MS = 20000;

let syncConfig = { enabled: false, url: '', token: '', policy: 'ask' };
let syncState = {
  lastRevision: 0,
  lastHash: null,
  lastSyncAt: 0,
  status: 'idle',
  error: null,
  lastAction: null,
};
let syncRunning = false;
let syncPending = false;
let syncDebounce = null;
let syncNotifyKey = '';
let pendingReloadAfterSync = false;

// ---------------------------------------------------------------------------
// Single instance
// ---------------------------------------------------------------------------

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
} else {
  app.on('second-instance', () => {
    showMainWindow();
  });
}

// Optional debugging aid: FLOAT_DEBUG_PORT=9222 npm start
if (process.env.FLOAT_DEBUG_PORT) {
  app.commandLine.appendSwitch('remote-debugging-port', String(process.env.FLOAT_DEBUG_PORT));
  app.commandLine.appendSwitch('remote-allow-origins', '*');
}

// Custom protocol so the Flutter web app is served from a secure, fetchable
// origin (localStorage, fetch, wasm all work) without a network server.
protocol.registerSchemesAsPrivileged([
  {
    scheme: 'app',
    privileges: {
      standard: true,
      secure: true,
      supportFetchAPI: true,
      corsEnabled: true,
      stream: true,
    },
  },
]);

// ---------------------------------------------------------------------------
// Windows
// ---------------------------------------------------------------------------

function webPreferences() {
  return {
    preload: path.join(__dirname, 'preload.js'),
    contextIsolation: true,
    nodeIntegration: false,
    sandbox: false,
    backgroundThrottling: false,
    spellcheck: false,
  };
}

function showMainWindow() {
  if (!mainWindow || mainWindow.isDestroyed()) {
    createMainWindow();
    return;
  }
  if (mainWindow.isMinimized()) mainWindow.restore();
  mainWindow.show();
  mainWindow.focus();
}

function createMainWindow() {
  mainWindow = new BrowserWindow({
    width: 440,
    height: 880,
    minWidth: 380,
    minHeight: 620,
    title: 'Float',
    icon: path.join(APP_ROOT, 'assets', 'icon.png'),
    backgroundColor: '#F7F5F0',
    autoHideMenuBar: true,
    show: false,
    webPreferences: webPreferences(),
  });
  mainWindow.setMenuBarVisibility(false);
  mainWindow.loadURL(WEB_URL);

  mainWindow.once('ready-to-show', () => {
    if (mainWindow && !mainWindow.isDestroyed()) mainWindow.show();
  });

  // Closing the main window keeps Float alive in the tray (and the orb on the
  // desktop). Use the tray menu to quit for real.
  mainWindow.on('close', (e) => {
    if (!isQuitting) {
      e.preventDefault();
      mainWindow.hide();
    }
  });
  mainWindow.on('closed', () => {
    mainWindow = null;
  });

  // A sync pull while the user was actively using the page is deferred; apply
  // it as soon as the window loses focus (or gets hidden to the tray).
  mainWindow.on('blur', () => {
    if (!pendingReloadAfterSync) return;
    pendingReloadAfterSync = false;
    setTimeout(() => {
      if (mainWindow && !mainWindow.isDestroyed() && !mainWindow.isFocused()) {
        mainWindow.webContents.reload();
      }
    }, 100);
  });
  mainWindow.on('hide', () => {
    if (!pendingReloadAfterSync) return;
    pendingReloadAfterSync = false;
    if (mainWindow && !mainWindow.isDestroyed()) {
      mainWindow.webContents.reload();
    }
  });

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:\/\//i.test(url)) shell.openExternal(url);
    return { action: 'deny' };
  });
  mainWindow.webContents.on('did-fail-load', (_e, code, desc) => {
    console.error('[Float] main window load failed:', code, desc);
  });
}

function overlayWorkArea() {
  const wa = screen.getPrimaryDisplay().workArea;
  return wa;
}

function createOverlayWindow() {
  if (overlayWindow && !overlayWindow.isDestroyed()) {
    overlayWindow.showInactive();
    updateTrayMenu();
    return;
  }
  const wa = overlayWorkArea();
  const size = 44;
  const x = Math.round(wa.x + wa.width - size);
  const y = Math.round(wa.y + (wa.height - size) / 2);

  overlayWindow = new BrowserWindow({
    width: size,
    height: size,
    x,
    y,
    frame: false,
    transparent: true,
    resizable: false,
    movable: false,
    alwaysOnTop: true,
    skipTaskbar: true,
    hasShadow: false,
    focusable: false,
    minimizable: false,
    maximizable: false,
    fullscreenable: false,
    show: false,
    backgroundColor: '#00000000',
    icon: path.join(APP_ROOT, 'assets', 'icon.png'),
    webPreferences: webPreferences(),
  });

  overlayWindow.setAlwaysOnTop(true, 'screen-saver');
  if (typeof overlayWindow.setVisibleOnAllWorkspaces === 'function') {
    try {
      overlayWindow.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
    } catch (_) {}
  }
  overlayWindow.loadURL(`${WEB_URL}?overlay=1`);

  overlayWindow.once('ready-to-show', () => {
    if (overlayWindow && !overlayWindow.isDestroyed()) {
      overlayWindow.showInactive();
    }
    updateTrayMenu();
  });
  overlayWindow.on('closed', () => {
    stopOverlayDrag();
    overlayWindow = null;
    updateTrayMenu();
  });
  overlayWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:\/\//i.test(url)) shell.openExternal(url);
    return { action: 'deny' };
  });
  overlayWindow.webContents.on('did-fail-load', (_e, code, desc) => {
    console.error('[Float] overlay load failed:', code, desc);
  });
  updateTrayMenu();
}

function destroyOverlayWindow() {
  stopOverlayDrag();
  if (overlayWindow && !overlayWindow.isDestroyed()) {
    overlayWindow.destroy();
  }
  overlayWindow = null;
  updateTrayMenu();
}

// ---------------------------------------------------------------------------
// Drag the orb window with the mouse. While a drag is active we follow the
// real OS cursor; this works even though the frameless window is not movable.
// ---------------------------------------------------------------------------

let dragTimer = null;
let dragOffset = null;

function stopOverlayDrag() {
  if (dragTimer) clearInterval(dragTimer);
  dragTimer = null;
  dragOffset = null;
}

function startOverlayDrag() {
  if (!overlayWindow || overlayWindow.isDestroyed() || dragTimer) return;
  try {
    const cursor = screen.getCursorScreenPoint();
    const bounds = overlayWindow.getBounds();
    dragOffset = { x: cursor.x - bounds.x, y: cursor.y - bounds.y };
    dragTimer = setInterval(() => {
      try {
        if (!overlayWindow || overlayWindow.isDestroyed()) {
          stopOverlayDrag();
          return;
        }
        const cur = screen.getCursorScreenPoint();
        const b = overlayWindow.getBounds();
        const wa = screen.getDisplayMatching(b).workArea;
        let x = cur.x - dragOffset.x;
        let y = cur.y - dragOffset.y;
        x = Math.min(Math.max(x, wa.x), wa.x + wa.width - b.width);
        y = Math.min(Math.max(y, wa.y), wa.y + wa.height - b.height);
        overlayWindow.setPosition(Math.round(x), Math.round(y));
      } catch (_) {
        stopOverlayDrag();
      }
    }, 16);
  } catch (_) {
    stopOverlayDrag();
  }
}

/**
 * Resize the orb window anchored to its right edge and vertical center, so the
 * orb stays visually put while the menu / capture panel expands to its left.
 */
function resizeOverlay(args) {
  if (!overlayWindow || overlayWindow.isDestroyed()) return;
  stopOverlayDrag();
  const w = Math.max(1, Math.round(Number(args.width) || 44));
  const h = Math.max(1, Math.round(Number(args.height) || 44));
  const b = overlayWindow.getBounds();
  const display = screen.getDisplayMatching(b);
  const wa = display.workArea;
  let x = b.x + b.width - w;
  let y = b.y + Math.round((b.height - h) / 2);
  x = Math.min(Math.max(x, wa.x), wa.x + wa.width - w);
  y = Math.min(Math.max(y, wa.y), wa.y + wa.height - h);
  overlayWindow.setBounds({ x, y, width: w, height: h });

  const wantFocus = !!args.focus;
  try {
    overlayWindow.setFocusable(wantFocus);
    if (wantFocus) overlayWindow.focus();
  } catch (_) {}
}

// ---------------------------------------------------------------------------
// Tray
// ---------------------------------------------------------------------------

function createTray() {
  const iconPath = path.join(APP_ROOT, 'assets', 'tray.png');
  tray = new Tray(iconPath);
  tray.setToolTip('Float');
  tray.on('click', () => {
    if (mainWindow && !mainWindow.isDestroyed() && mainWindow.isVisible()) {
      mainWindow.hide();
    } else {
      showMainWindow();
    }
  });
  updateTrayMenu();
}

// ---------------------------------------------------------------------------
// AI (OpenAI-compatible chat completions)
// ---------------------------------------------------------------------------

async function aiChat(p) {
  const apiKey = String(p.apiKey || '').trim();
  if (!apiKey) throw new Error('还没有配置 API Key，请先在设置里填写');
  let base = String(p.baseUrl || '').trim() || 'https://api.deepseek.com';
  base = base.replace(/\/+$/, '');
  if (!/\/chat\/completions$/.test(base)) base += '/chat/completions';

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 180000);
  try {
    let resp;
    try {
      resp = await net.fetch(base, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${apiKey}`,
        },
        body: JSON.stringify({
          model: p.model || 'deepseek-chat',
          messages: p.messages || [],
          stream: false,
        }),
        signal: controller.signal,
      });
    } catch (e) {
      if (e && e.name === 'AbortError') throw new Error('AI 请求超时，请稍后再试');
      throw new Error(`无法连接 AI 服务：${(e && e.message) || e}`);
    }

    if (!resp.ok) {
      let detail = '';
      try {
        detail = (await resp.text()).slice(0, 300);
      } catch (_) {}
      const status = resp.status;
      if (status === 401) throw new Error('API Key 无效，请检查设置里的密钥');
      if (status === 403) throw new Error('没有权限访问该模型（HTTP 403）');
      if (status === 404) throw new Error('接口地址不存在，请检查「API 地址」（HTTP 404）');
      if (status === 429) throw new Error('请求太频繁了，稍等片刻再试');
      if (status === 400) {
        throw new Error(`请求格式有误（HTTP 400）${detail ? '：' + detail : ''}`);
      }
      if (status >= 500) throw new Error('AI 服务暂时不可用，请稍后再试');
      throw new Error(`请求失败（HTTP ${status}）${detail ? '：' + detail : ''}`);
    }

    const data = await resp.json();
    const content =
      data &&
      data.choices &&
      data.choices[0] &&
      data.choices[0].message &&
      data.choices[0].message.content;
    if (!content || !String(content).trim()) throw new Error('模型没有返回内容');
    return { content: String(content).trim() };
  } finally {
    clearTimeout(timer);
  }
}

// ---------------------------------------------------------------------------
// Cross-device sync helpers
// ---------------------------------------------------------------------------

function syncConfigPath() {
  return path.join(app.getPath('userData'), 'sync-config.json');
}

function syncStatePath() {
  return path.join(app.getPath('userData'), 'sync-state.json');
}

function readJsonFile(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (_) {
    return fallback;
  }
}

function writeJsonFile(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(data, null, 2));
}

function loadSync() {
  const cfg = readJsonFile(syncConfigPath(), {});
  syncConfig = {
    enabled: cfg.enabled === true,
    url: String(cfg.url || ''),
    token: String(cfg.token || ''),
    policy: SYNC_POLICIES.includes(cfg.policy) ? cfg.policy : 'ask',
  };
  const st = readJsonFile(syncStatePath(), {});
  syncState = {
    lastRevision: Number.isFinite(Number(st.lastRevision)) ? Number(st.lastRevision) : 0,
    lastHash: typeof st.lastHash === 'string' ? st.lastHash : null,
    lastSyncAt: Number(st.lastSyncAt) || 0,
    status: ['idle', 'ok', 'error', 'conflict'].includes(st.status) ? st.status : 'idle',
    error: st.error ? String(st.error) : null,
    lastAction: st.lastAction || null,
  };
  if (!syncConfig.enabled) syncState.status = 'idle';
}

function saveSyncConfig() {
  writeJsonFile(syncConfigPath(), syncConfig);
}

function saveSyncState() {
  writeJsonFile(syncStatePath(), syncState);
}

function syncEndpoint(url) {
  let u = String(url || '').trim().replace(/\/+$/, '');
  if (!/^https?:\/\//i.test(u)) {
    throw new Error('同步服务器地址需要以 http:// 或 https:// 开头');
  }
  if (!/\/api\/state$/i.test(u)) u += '/api/state';
  try {
    new URL(u);
  } catch (_) {
    throw new Error('同步服务器地址格式不正确');
  }
  return u;
}

function syncStatusPayload() {
  return {
    config: { ...syncConfig },
    state: { ...syncState },
    deviceName: os.hostname(),
  };
}

function hashSnapshot(snapshot) {
  return crypto.createHash('sha256').update(JSON.stringify(snapshot)).digest('hex');
}

function backupSnapshot(kind, snapshot) {
  try {
    const dir = path.join(app.getPath('userData'), 'sync-backups');
    fs.mkdirSync(dir, { recursive: true });
    const stamp = new Date().toISOString().replace(/[:.]/g, '-');
    fs.writeFileSync(
      path.join(dir, `${kind}-${stamp}.json`),
      JSON.stringify({ createdAt: Date.now(), kind, snapshot }),
    );
    const files = fs.readdirSync(dir).filter((f) => f.endsWith('.json')).sort();
    const max = kind === 'local' ? 10 : 5;
    while (files.length > max) {
      fs.unlinkSync(path.join(dir, files.shift()));
    }
  } catch (e) {
    console.error('[Float] snapshot backup failed:', e.message);
  }
}

function notifySync(title, body) {
  try {
    if (Notification.isSupported()) {
      new Notification({ title, body }).show();
    }
  } catch (_) {}
}

function syncSummaryLabel() {
  if (!syncConfig.enabled) return null;
  let text;
  switch (syncState.status) {
    case 'conflict':
      text = '有冲突';
      break;
    case 'error':
      text = '同步失败';
      break;
    case 'ok':
      text = '已同步';
      break;
    default:
      text = '等待同步';
  }
  return { label: `同步：${text}`, enabled: false };
}

function updateTrayMenu() {
  if (!tray || tray.isDestroyed()) return;
  const overlayOn = !!overlayWindow && !overlayWindow.isDestroyed();
  const syncLabel = syncSummaryLabel();
  const items = [
    { label: '打开 Float', click: () => showMainWindow() },
    {
      label: overlayOn ? '隐藏悬浮球' : '显示悬浮球',
      click: () => (overlayOn ? destroyOverlayWindow() : createOverlayWindow()),
    },
  ];
  if (syncLabel) items.push({ type: 'separator' }, syncLabel);
  items.push(
    { type: 'separator' },
    {
      label: '退出 Float',
      click: () => {
        isQuitting = true;
        app.quit();
      },
    },
  );
  tray.setContextMenu(Menu.buildFromTemplate(items));
}

function applySyncConfig(args) {
  const next = {
    enabled: args.enabled === true,
    url: String(args.url || '').trim().replace(/\/+$/, ''),
    token: String(args.token || '').trim(),
    policy: SYNC_POLICIES.includes(args.policy) ? args.policy : 'ask',
  };
  if (next.url) syncEndpoint(next.url);
  if (next.enabled) {
    if (!next.url) throw new Error('请填写同步服务器地址');
    if (!next.token) throw new Error('请填写同步令牌');
  }
  const endpointChanged =
    next.url !== syncConfig.url || next.token !== syncConfig.token;
  const wasEnabled = syncConfig.enabled;
  syncConfig = next;
  saveSyncConfig();
  if (endpointChanged) {
    // Pointing at another server / token invalidates the old baseline.
    syncState.lastRevision = 0;
    syncState.lastHash = null;
    syncState.lastSyncAt = 0;
    syncState.lastAction = null;
    syncState.status = 'idle';
    syncState.error = null;
    syncNotifyKey = '';
    syncPending = false;
    saveSyncState();
  }
  if (!next.enabled) {
    syncState.status = 'idle';
    syncState.error = null;
    saveSyncState();
    if (syncDebounce) clearTimeout(syncDebounce);
    syncDebounce = null;
  }
  updateTrayMenu();
  if (next.enabled && (!wasEnabled || endpointChanged) && !syncRunning) {
    scheduleAutoSync(600);
  }
  return syncStatusPayload();
}

function scheduleAutoSync(delayMs = 2500) {
  if (!syncConfig.enabled) return;
  if (syncDebounce) clearTimeout(syncDebounce);
  syncDebounce = setTimeout(() => {
    syncDebounce = null;
    runAutoSync();
  }, delayMs);
  if (syncDebounce.unref) syncDebounce.unref();
}

function runAutoSync() {
  if (!syncConfig.enabled) return;
  if (syncRunning) {
    syncPending = true;
    return;
  }
  if (syncState.status === 'conflict') return; // wait for a manual decision
  performSync({ manual: false }).catch(() => {});
}

async function syncRequest(method, body, query = '') {
  const url = syncEndpoint(syncConfig.url) + (query || '');
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 90000);
  try {
    let resp;
    try {
      resp = await net.fetch(url, {
        method,
        headers: {
          Authorization: `Bearer ${syncConfig.token}`,
          ...(body ? { 'Content-Type': 'application/json' } : {}),
        },
        body: body ? JSON.stringify(body) : undefined,
        signal: controller.signal,
      });
    } catch (e) {
      if (e && e.name === 'AbortError') throw new Error('同步请求超时，请检查网络');
      throw new Error(`无法连接同步服务器：${(e && e.message) || e}`);
    }
    let text = '';
    try {
      text = await resp.text();
    } catch (_) {}
    let data = null;
    try {
      data = text ? JSON.parse(text) : null;
    } catch (_) {}
    if (resp.status === 409) {
      return {
        conflict: true,
        revision: data && data.revision ? Number(data.revision) : 0,
        updatedAt: data && data.updatedAt ? Number(data.updatedAt) : 0,
        deviceName: (data && data.deviceName) || '',
      };
    }
    if (resp.status === 401 || resp.status === 403) {
      throw new Error(`同步令牌不正确（HTTP ${resp.status}）`);
    }
    if (resp.status === 404) {
      throw new Error('找不到同步接口，请检查服务器地址');
    }
    if (resp.status === 413) {
      throw new Error('同步数据过大，服务器拒绝保存');
    }
    if (!resp.ok || !data || data.ok !== true) {
      throw new Error(
        (data && data.error) || `同步服务器返回错误（HTTP ${resp.status}）`,
      );
    }
    return data;
  } finally {
    clearTimeout(timer);
  }
}

function enterSyncConflict(manual, info) {
  syncState.status = 'conflict';
  syncState.error = null;
  saveSyncState();
  updateTrayMenu();
  if (!manual) {
    const key = `conflict:${info.revision || 0}:${info.deviceName || ''}`;
    if (key !== syncNotifyKey) {
      syncNotifyKey = key;
      notifySync(
        'Float 同步冲突',
        '本机和云端都有新的修改。打开设置 → 立即同步，选择要保留的一边。',
      );
    }
  }
  return {
    status: 'conflict',
    action: 'conflict',
    revision: Number(info.revision) || 0,
    updatedAt: Number(info.updatedAt) || 0,
    deviceName: info.deviceName || '',
  };
}

async function performSync({ manual = false, policyOverride = null } = {}) {
  if (!syncConfig.enabled) {
    throw new Error('同步未启用：请先填写服务器地址和令牌，并打开“启用同步”');
  }
  if (syncRunning) {
    syncPending = true;
    return { status: 'busy' };
  }
  syncRunning = true;
  try {
    const policy =
      policyOverride && SYNC_POLICIES.includes(policyOverride)
        ? policyOverride
        : syncConfig.policy;

    const localSnapshot = exportSnapshot(store);
    const localHash = hashSnapshot(localSnapshot);
    const localEmpty = isSnapshotEmpty(localSnapshot);
    const lastHash = syncState.lastHash;
    const lastRevision = Number(syncState.lastRevision) || 0;
    const neverSynced = lastHash == null;

    const remote = await syncRequest(
      'GET',
      null,
      lastRevision > 0 ? `?rev=${lastRevision}` : '',
    );
    const remoteRevision = Number(remote.revision) || 0;

    // Nothing changed on the server since our last sync: only local edits need
    // uploading, and no snapshot has to be downloaded (or parsed) at all.
    if (remote.unchanged === true && remoteRevision === lastRevision) {
      if (lastHash != null && localHash === lastHash) {
        syncState.status = 'ok';
        syncState.error = null;
        syncState.lastSyncAt = Date.now();
        syncState.lastAction = 'noop';
        syncNotifyKey = '';
        saveSyncState();
        updateTrayMenu();
        return {
          status: 'ok',
          action: 'noop',
          revision: remoteRevision,
          updatedAt: Number(remote.updatedAt) || 0,
          unchanged: true,
        };
      }
      const resp = await syncRequest('PUT', {
        baseRevision: remoteRevision,
        deviceName: os.hostname(),
        snapshot: localSnapshot,
      });
      if (resp.conflict) return enterSyncConflict(manual, resp);
      syncState.lastRevision = Number(resp.revision) || remoteRevision + 1;
      syncState.lastHash = localHash;
      syncState.lastSyncAt = Date.now();
      syncState.status = 'ok';
      syncState.error = null;
      syncState.lastAction = 'push';
      syncNotifyKey = '';
      saveSyncState();
      if (hashSnapshot(exportSnapshot(store)) !== localHash) syncPending = true;
      updateTrayMenu();
      return {
        status: 'ok',
        action: 'push',
        revision: syncState.lastRevision,
        updatedAt: Number(resp.updatedAt) || 0,
      };
    }

    const remoteSnapshot =
      remote.snapshot && typeof remote.snapshot === 'object'
        ? remote.snapshot
        : null;

    let action = 'noop';
    if (neverSynced) {
      if (!remoteSnapshot) {
        action = localEmpty ? 'noop' : 'push';
      } else if (localEmpty) {
        action = 'pull';
      } else {
        action =
          policy === 'remote' ? 'pull' : policy === 'local' ? 'push' : 'conflict';
      }
    } else if (remoteRevision === lastRevision) {
      action = localHash !== lastHash ? 'push' : 'noop';
    } else {
      const dirty = localHash !== lastHash;
      if (!dirty) action = 'pull';
      else {
        action =
          policy === 'remote' ? 'pull' : policy === 'local' ? 'push' : 'conflict';
      }
    }

    if (action === 'conflict') {
      return enterSyncConflict(manual, {
        revision: remoteRevision,
        updatedAt: remote.updatedAt,
        deviceName: remote.deviceName,
      });
    }

    if (action === 'pull') {
      // Never overwrite data that changed locally while we were waiting on
      // the network; the retry will fetch the latest remote state again.
      if (hashSnapshot(exportSnapshot(store)) !== localHash) {
        syncPending = true;
        return { status: 'retry' };
      }
      backupSnapshot('local', localSnapshot);
      importSnapshot(store, remoteSnapshot);
      // Snapshot import normalizes missing defaults, so hash what is stored.
      const newHash = hashSnapshot(exportSnapshot(store));
      syncState.lastRevision = remoteRevision;
      syncState.lastHash = newHash;
      syncState.lastSyncAt = Date.now();
      syncState.status = 'ok';
      syncState.error = null;
      syncState.lastAction = 'pull';
      syncNotifyKey = '';
      saveSyncState();
      dataVersion += 1;
      if (!manual) refreshMainAfterPull();
      updateTrayMenu();
      return {
        status: 'ok',
        action: 'pull',
        revision: remoteRevision,
        updatedAt: Number(remote.updatedAt) || 0,
        deviceName: remote.deviceName || '',
      };
    }

    if (action === 'push') {
      const resp = await syncRequest('PUT', {
        baseRevision: remoteRevision,
        deviceName: os.hostname(),
        snapshot: localSnapshot,
      });
      if (resp.conflict) {
        return enterSyncConflict(manual, resp);
      }
      syncState.lastRevision = Number(resp.revision) || remoteRevision + 1;
      syncState.lastHash = localHash;
      syncState.lastSyncAt = Date.now();
      syncState.status = 'ok';
      syncState.error = null;
      syncState.lastAction = 'push';
      syncNotifyKey = '';
      saveSyncState();
      if (hashSnapshot(exportSnapshot(store)) !== localHash) {
        syncPending = true;
      }
      updateTrayMenu();
      return {
        status: 'ok',
        action: 'push',
        revision: syncState.lastRevision,
        updatedAt: Number(resp.updatedAt) || 0,
      };
    }

    // noop — record the successful check and establish the initial baseline.
    syncState.lastRevision = remoteRevision;
    if (neverSynced) syncState.lastHash = localHash;
    syncState.lastSyncAt = Date.now();
    syncState.status = 'ok';
    syncState.error = null;
    syncState.lastAction = 'noop';
    syncNotifyKey = '';
    saveSyncState();
    updateTrayMenu();
    return {
      status: 'ok',
      action: 'noop',
      revision: remoteRevision,
      updatedAt: Number(remote.updatedAt) || 0,
    };
  } catch (e) {
    const message = (e && e.message) || String(e);
    syncState.status = 'error';
    syncState.error = message;
    saveSyncState();
    updateTrayMenu();
    if (manual) throw e;
    const key = `error:${message}`;
    if (key !== syncNotifyKey) {
      syncNotifyKey = key;
      notifySync('Float 同步失败', message);
    }
    return { status: 'error', error: message };
  } finally {
    syncRunning = false;
    if (syncPending) {
      syncPending = false;
      if (syncConfig.enabled) scheduleAutoSync(1200);
    }
  }
}

function refreshMainAfterPull() {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  if (mainWindow.isFocused()) {
    // Don't yank the page out from under the user. Refresh once focus leaves.
    pendingReloadAfterSync = true;
    return;
  }
  pendingReloadAfterSync = false;
  mainWindow.webContents.reload();
}

function reloadMainWindowSoon() {
  pendingReloadAfterSync = false;
  if (!mainWindow || mainWindow.isDestroyed()) return;
  setTimeout(() => {
    if (mainWindow && !mainWindow.isDestroyed()) {
      mainWindow.webContents.reload();
    }
  }, 120);
}

// ---------------------------------------------------------------------------
// Media permissions
// ---------------------------------------------------------------------------

function installPermissions() {
  const allowed = new Set([
    'media',
    'audioCapture',
    'videoCapture',
    'clipboard-read',
    'clipboard-sanitized-write',
    'clipboard-write',
    'notifications',
    'fullscreen',
  ]);
  session.defaultSession.setPermissionRequestHandler((_wc, permission, callback) => {
    callback(allowed.has(permission));
  });
  session.defaultSession.setPermissionCheckHandler((_wc, permission) => {
    return allowed.has(permission);
  });
}

// ---------------------------------------------------------------------------
// IPC
// ---------------------------------------------------------------------------

function registerIpc() {
  ipcMain.handle('dfloat', async (_event, method, payload) => {
    try {
      const args = payload ? JSON.parse(payload) : null;
      const data = await handleMethod(method, args);
      return JSON.stringify({ ok: true, data });
    } catch (e) {
      return JSON.stringify({
        ok: false,
        error: (e && e.message) || String(e),
      });
    }
  });

  ipcMain.handle('audio-save', async (_event, wav) => {
    const dir = path.join(app.getPath('userData'), 'voice');
    fs.mkdirSync(dir, { recursive: true });
    const file = path.join(dir, `voice_${Date.now()}.wav`);
    const buf = Buffer.isBuffer(wav) ? wav : Buffer.from(wav);
    fs.writeFileSync(file, buf);
    try {
      const files = fs
        .readdirSync(dir)
        .filter((f) => f.endsWith('.wav'))
        .sort();
      while (files.length > 20) {
        fs.unlinkSync(path.join(dir, files.shift()));
      }
    } catch (_) {}
    return { path: file };
  });
}

async function handleMethod(method, args) {
  switch (method) {
    case 'dbQuery': {
      const db = whichDb(store, args.sql);
      return db.query(args.sql, args.params || []);
    }
    case 'dbRun': {
      const db = whichDb(store, args.sql);
      const result = db.run(args.sql, args.params || []);
      dataVersion += 1;
      if (syncConfig.enabled) scheduleAutoSync(2500);
      return result;
    }
    case 'dataVersion':
      return dataVersion;
    case 'aiChat':
      return aiChat(args);
    case 'whisperStatus':
      return { ready: whisper.ready };
    case 'whisperTranscribe': {
      const text = await transcribe(whisper, args.path, args.language);
      return { text };
    }
    case 'overlayShow':
      createOverlayWindow();
      return true;
    case 'overlayClose':
      destroyOverlayWindow();
      return true;
    case 'overlayIsActive':
      return !!(overlayWindow && !overlayWindow.isDestroyed());
    case 'overlayResize':
      resizeOverlay(args);
      return true;
    case 'overlayDragStart':
      startOverlayDrag();
      return true;
    case 'overlayDragEnd':
      stopOverlayDrag();
      return true;
    case 'openAppSettings': {
      showMainWindow();
      return true;
    }
    case 'syncStatus':
      return syncStatusPayload();
    case 'syncSetConfig':
      return applySyncConfig(args || {});
    case 'syncNow': {
      const override =
        args && (args.policy === 'local' || args.policy === 'remote')
          ? args.policy
          : null;
      return performSync({ manual: true, policyOverride: override });
    }
    case 'reloadMain':
      reloadMainWindowSoon();
      return true;
    case 'info':
      return {
        version: app.getVersion(),
        userData: app.getPath('userData'),
        capturesDb: store.captures.file,
        cycleDb: store.cycle.file,
        whisperReady: whisper.ready,
        whisperExe: whisper.exe,
        modelFile: whisper.model,
        dragActive: !!dragTimer,
      };
    default:
      throw new Error(`未知操作：${method}`);
  }
}

// ---------------------------------------------------------------------------
// App lifecycle
// ---------------------------------------------------------------------------

app.whenReady().then(async () => {
  try {
    if (process.platform === 'win32') app.setAppUserModelId('com.float.win');
    installPermissions();
    store = await createStore(app.getPath('userData'));
    whisper = whisperInfo(ENGINE_ROOT);
    loadSync();

    protocol.handle('app', async (request) => {
      try {
        const u = new URL(request.url);
        let rel = decodeURIComponent(u.pathname);
        if (!rel || rel === '/') rel = '/index.html';
        const full = path.normalize(path.join(WEB_ROOT, rel));
        if (!full.startsWith(WEB_ROOT)) {
          return new Response('Not found', { status: 404 });
        }
        if (!fs.existsSync(full)) {
          return new Response('Not found', { status: 404 });
        }
        return net.fetch(pathToFileURL(full).toString());
      } catch (e) {
        return new Response(`Bad request: ${e.message}`, { status: 400 });
      }
    });

    registerIpc();
    Menu.setApplicationMenu(null);
    createTray();
    createMainWindow();
    setInterval(() => {
      if (syncConfig.enabled) runAutoSync();
    }, SYNC_CHECK_MS);
    if (syncConfig.enabled) scheduleAutoSync(800);
  } catch (e) {
    console.error('[Float] startup failed:', e);
  }
});

app.on('before-quit', () => {
  isQuitting = true;
});

// Keep running in the tray when every window is hidden/closed.
app.on('window-all-closed', () => {});

app.on('activate', () => {
  showMainWindow();
});
