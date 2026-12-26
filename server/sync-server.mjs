#!/usr/bin/env node
/**
 * Float sync server — a small, dependency-free snapshot store.
 *
 * One token = one personal dataset (the app is single-user). Deploy it on a
 * host reachable from both the phone and the PC, always behind HTTPS or a
 * private tunnel. See README.md in this folder.
 */
import http from 'node:http';
import https from 'node:https';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PORT = Number(process.env.PORT) || 8787;
const HOST = process.env.HOST || '0.0.0.0';
const DATA_DIR = process.env.DATA_DIR || path.join(__dirname, 'data');
const TOKEN = String(process.env.FLOAT_SYNC_TOKEN || '').trim();
const MAX_BYTES = Math.max(1, Number(process.env.MAX_BODY_MB) || 64) * 1024 * 1024;
const HISTORY_KEEP = Math.max(0, Number(process.env.HISTORY_KEEP ?? 5));

const STATE_FILE = path.join(DATA_DIR, 'state.json');
const HISTORY_DIR = path.join(DATA_DIR, 'history');

const SYNC_TABLES = {
  captures: ['captures', 'capture_appends', 'chat_sessions', 'chat_messages'],
  cycle: ['period_episodes', 'day_records', 'cycle_settings'],
};
// Added by the newer Android client (favorites, tags, chat enhancements).
// Optional so snapshots from older clients remain readable.
const OPTIONAL_SYNC_TABLES = {
  captures: [
    'chat_highlights',
    'tags',
    'capture_tags',
    'favorite_nodes',
    'favorite_links',
    'app_meta',
  ],
};

if (!TOKEN) {
  console.error('FLOAT_SYNC_TOKEN is required. Generate one with:\n' +
    '  node -e "console.log(require(\'crypto\').randomBytes(24).toString(\'base64url\'))"');
  process.exit(1);
}
if (TOKEN.length < 16) {
  console.warn('[sync] Warning: FLOAT_SYNC_TOKEN is short. Use a long random token.');
}

fs.mkdirSync(DATA_DIR, { recursive: true });

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function loadState() {
  if (!fs.existsSync(STATE_FILE)) {
    return { revision: 0, updatedAt: 0, deviceName: null, snapshot: null };
  }
  // Never silently reset to empty on corruption: that would look like a
  // deliberate delete-all and wipe the other device on its next pull.
  let parsed;
  try {
    parsed = JSON.parse(fs.readFileSync(STATE_FILE, 'utf8'));
  } catch (e) {
    console.error(`[sync] Cannot parse ${STATE_FILE}: ${e.message}. Restore a backup instead of starting with an empty file.`);
    process.exit(1);
  }
  return {
    revision: Number.isInteger(parsed.revision) && parsed.revision >= 0 ? parsed.revision : 0,
    updatedAt: Number(parsed.updatedAt) || 0,
    deviceName: parsed.deviceName ? String(parsed.deviceName) : null,
    snapshot: parsed.snapshot && typeof parsed.snapshot === 'object' ? parsed.snapshot : null,
  };
}

let state = loadState();

function persistState(next) {
  const tmp = `${STATE_FILE}.tmp-${process.pid}`;
  fs.writeFileSync(tmp, JSON.stringify(next), { mode: 0o600 });
  fs.renameSync(tmp, STATE_FILE);
}

function pruneHistory() {
  if (HISTORY_KEEP <= 0) return;
  try {
    const files = fs
      .readdirSync(HISTORY_DIR)
      .filter((f) => f.endsWith('.json'))
      .sort();
    while (files.length > HISTORY_KEEP) {
      fs.unlinkSync(path.join(HISTORY_DIR, files.shift()));
    }
  } catch (_) {}
}

function archiveState(current) {
  if (!current.snapshot || current.revision <= 0 || HISTORY_KEEP <= 0) return;
  try {
    fs.mkdirSync(HISTORY_DIR, { recursive: true });
    const file = path.join(HISTORY_DIR, `${String(current.revision).padStart(8, '0')}.json`);
    if (!fs.existsSync(file)) {
      fs.writeFileSync(file, JSON.stringify(current), { mode: 0o600 });
      pruneHistory();
    }
  } catch (e) {
    console.error('[sync] Could not archive previous revision:', e.message);
  }
}

function authorized(req) {
  const header = String(req.headers.authorization || '');
  const match = /^Bearer\s+(.+)$/i.exec(header);
  if (!match) return false;
  const given = crypto.createHash('sha256').update(match[1].trim()).digest();
  const expected = crypto.createHash('sha256').update(TOKEN).digest();
  return crypto.timingSafeEqual(given, expected);
}

function validateSnapshot(snapshot) {
  if (!snapshot || typeof snapshot !== 'object' || Array.isArray(snapshot)) {
    return '快照不是对象';
  }
  if (snapshot.format !== undefined && snapshot.format !== 1) {
    return '快照版本不受支持';
  }
  for (const [db, tables] of Object.entries(SYNC_TABLES)) {
    for (const table of tables) {
      const rows = snapshot[db] && snapshot[db][table];
      if (!Array.isArray(rows)) return `缺少数据表：${table}`;
      if (rows.length > 1_000_000) return `数据表 ${table} 记录过多`;
    }
  }
  for (const [db, tables] of Object.entries(OPTIONAL_SYNC_TABLES)) {
    for (const table of tables) {
      const rows = snapshot[db] && snapshot[db][table];
      if (rows === undefined) continue;
      if (!Array.isArray(rows)) return `数据表 ${table} 格式无效`;
      if (rows.length > 1_000_000) return `数据表 ${table} 记录过多`;
    }
  }
  return null;
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const declared = Number(req.headers['content-length'] || 0);
    if (declared > MAX_BYTES) {
      reject(new HttpError(413, '同步数据过大'));
      req.resume();
      return;
    }
    let size = 0;
    const chunks = [];
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_BYTES) {
        reject(new HttpError(413, '同步数据过大'));
        req.pause();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      try {
        const text = Buffer.concat(chunks).toString('utf8');
        resolve(text ? JSON.parse(text) : null);
      } catch (_) {
        reject(new HttpError(400, 'JSON 格式无效'));
      }
    });
    req.on('error', reject);
  });
}

function corsHeaders() {
  return {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type',
    'Access-Control-Allow-Methods': 'GET, PUT, OPTIONS',
  };
}

function sendJson(res, status, payload) {
  const body = Buffer.from(JSON.stringify(payload), 'utf8');
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': body.length,
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    ...corsHeaders(),
  });
  res.end(body);
}

async function handle(req, res) {
  if (req.method === 'OPTIONS') {
    res.writeHead(204, corsHeaders());
    res.end();
    return;
  }

  const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const pathname = url.pathname.replace(/\/+$/, '') || '/';

  if (pathname === '/health' && req.method === 'GET') {
    sendJson(res, 200, { ok: true, service: 'float-sync' });
    return;
  }

  if (pathname === '/api/state') {
    if (!authorized(req)) {
      sendJson(res, 401, { ok: false, error: 'unauthorized' });
      return;
    }

    if (req.method === 'GET') {
      const known = Number.parseInt(url.searchParams.get('rev') || '', 10);
      if (state.revision > 0 && Number.isInteger(known) && known === state.revision) {
        sendJson(res, 200, {
          ok: true,
          revision: state.revision,
          updatedAt: state.updatedAt,
          deviceName: state.deviceName,
          unchanged: true,
        });
      } else {
        sendJson(res, 200, {
          ok: true,
          revision: state.revision,
          updatedAt: state.updatedAt,
          deviceName: state.deviceName,
          snapshot: state.snapshot,
        });
      }
      return;
    }

    if (req.method === 'PUT') {
      let body;
      try {
        body = await readJsonBody(req);
      } catch (e) {
        if (res.writableEnded) return;
        const status = e instanceof HttpError ? e.status : 400;
        sendJson(res, status, { ok: false, error: e.message || '请求无效' });
        return;
      }
      if (!body || typeof body !== 'object') {
        sendJson(res, 400, { ok: false, error: '请求体无效' });
        return;
      }
      const baseRevision = Number(body.baseRevision);
      if (!Number.isInteger(baseRevision) || baseRevision !== state.revision) {
        sendJson(res, 409, {
          ok: false,
          error: 'conflict',
          revision: state.revision,
          updatedAt: state.updatedAt,
          deviceName: state.deviceName,
        });
        return;
      }
      const validation = validateSnapshot(body.snapshot);
      if (validation) {
        sendJson(res, 400, { ok: false, error: validation });
        return;
      }
      const deviceName = String(body.deviceName || '').slice(0, 120);
      const next = {
        revision: state.revision + 1,
        updatedAt: Date.now(),
        deviceName: deviceName || null,
        snapshot: body.snapshot,
      };
      archiveState(state);
      try {
        persistState(next);
      } catch (e) {
        console.error('[sync] Failed to persist state:', e.message);
        sendJson(res, 500, { ok: false, error: '服务器保存失败' });
        return;
      }
      state = next;
      console.log(`[sync] revision ${state.revision} saved from ${deviceName || 'unknown device'}`);
      sendJson(res, 200, {
        ok: true,
        revision: state.revision,
        updatedAt: state.updatedAt,
      });
      return;
    }

    res.writeHead(405, { 'Content-Type': 'application/json; charset=utf-8', ...corsHeaders() });
    res.end(JSON.stringify({ ok: false, error: 'method not allowed' }));
    return;
  }

  sendJson(res, 404, { ok: false, error: 'not found' });
}

function makeServer() {
  const onRequest = (req, res) => {
    handle(req, res).catch((e) => {
      console.error('[sync] request failed:', e);
      if (!res.headersSent) {
        sendJson(res, 500, { ok: false, error: '服务器内部错误' });
      } else if (!res.writableEnded) {
        res.end();
      }
    });
  };
  const certPath = process.env.TLS_CERT;
  const keyPath = process.env.TLS_KEY;
  if (certPath && keyPath) {
    return https.createServer(
      { cert: fs.readFileSync(certPath), key: fs.readFileSync(keyPath) },
      onRequest,
    );
  }
  return http.createServer(onRequest);
}

const server = makeServer();
server.listen(PORT, HOST, () => {
  const scheme = process.env.TLS_CERT && process.env.TLS_KEY ? 'https' : 'http';
  console.log(`[sync] float-sync listening on ${scheme}://${HOST}:${PORT}`);
  console.log(`[sync] data directory: ${DATA_DIR}`);
  console.log(`[sync] stored revision: ${state.revision}${state.updatedAt ? ` (${new Date(state.updatedAt).toISOString()})` : ''}`);
  if (scheme === 'http') {
    console.warn('[sync] HTTP is not encrypted. Use HTTPS (Caddy/Nginx/TLS_CERT+TLS_KEY) or a private tunnel when accessing over the internet.');
  }
});

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => {
    console.log(`[sync] ${signal} received, shutting down`);
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 3000).unref();
  });
}
