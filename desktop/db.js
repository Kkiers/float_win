'use strict';

const fs = require('fs');
const path = require('path');
const initSqlJs = require('sql.js');

// Same tables as the latest Android Float app (captures.db, schema version 7).
const CAPTURES_SCHEMA = `
CREATE TABLE IF NOT EXISTS captures (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  content TEXT NOT NULL,
  reaction TEXT,
  source_hint TEXT,
  captured_at INTEGER NOT NULL,
  favorite_at INTEGER,
  favorite_note TEXT,
  tag_status TEXT,
  tag_generated_at INTEGER
);
CREATE TABLE IF NOT EXISTS capture_appends (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  capture_id INTEGER NOT NULL,
  content TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS chat_sessions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  capture_id INTEGER NOT NULL,
  capture_ids TEXT,
  context_label TEXT,
  context_text TEXT,
  title TEXT,
  title_source TEXT,
  persona_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER
);
CREATE TABLE IF NOT EXISTS chat_messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id INTEGER NOT NULL,
  role TEXT NOT NULL,
  content TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS chat_highlights (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  group_id TEXT NOT NULL,
  session_id INTEGER NOT NULL,
  message_id INTEGER NOT NULL,
  start_offset INTEGER NOT NULL,
  end_offset INTEGER NOT NULL,
  quote TEXT NOT NULL,
  color_index INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS tags (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  key TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL UNIQUE,
  color_argb INTEGER NOT NULL,
  sort_order INTEGER NOT NULL,
  is_builtin INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS capture_tags (
  capture_id INTEGER NOT NULL,
  tag_id INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (capture_id, tag_id)
);
CREATE TABLE IF NOT EXISTS favorite_nodes (
  capture_id INTEGER PRIMARY KEY,
  x REAL NOT NULL,
  y REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS favorite_links (
  from_capture_id INTEGER NOT NULL,
  to_capture_id INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (from_capture_id, to_capture_id)
);
CREATE TABLE IF NOT EXISTS app_meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sync_meta (
  key TEXT PRIMARY KEY,
  value TEXT
);
CREATE INDEX IF NOT EXISTS idx_chat_highlights_message
  ON chat_highlights(session_id, message_id);
CREATE INDEX IF NOT EXISTS idx_chat_highlights_group
  ON chat_highlights(group_id);
CREATE INDEX IF NOT EXISTS idx_capture_tags_tag
  ON capture_tags(tag_id);
`;

// Same tables as the Android Float app (cycle.db).
const CYCLE_SCHEMA = `
CREATE TABLE IF NOT EXISTS period_episodes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  start_date TEXT NOT NULL,
  end_date TEXT
);
CREATE TABLE IF NOT EXISTS day_records (
  date TEXT PRIMARY KEY,
  flow TEXT,
  cramps TEXT,
  note TEXT
);
CREATE TABLE IF NOT EXISTS cycle_settings (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  typical_cycle_length INTEGER NOT NULL DEFAULT 28,
  typical_period_length INTEGER NOT NULL DEFAULT 5,
  onboarded INTEGER NOT NULL DEFAULT 0
);
`;

const CAPTURES_COLUMN_MIGRATIONS = {
  captures: [
    ['favorite_at', 'INTEGER'],
    ['favorite_note', 'TEXT'],
    ['tag_status', 'TEXT'],
    ['tag_generated_at', 'INTEGER'],
  ],
  chat_sessions: [
    ['capture_ids', 'TEXT'],
    ['context_label', 'TEXT'],
    ['context_text', 'TEXT'],
    ['updated_at', 'INTEGER'],
    ['title', 'TEXT'],
    ['title_source', 'TEXT'],
  ],
};

const BUILTIN_TAGS = [
  { id: 1, key: 'work', name: '工作', colorArgb: 0xFF4E6EF2, sortOrder: 10 },
  { id: 2, key: 'business', name: '生意', colorArgb: 0xFFC4761A, sortOrder: 20 },
  { id: 3, key: 'long_term', name: '长期规划', colorArgb: 0xFF7357D9, sortOrder: 30 },
  { id: 4, key: 'other', name: '其他', colorArgb: 0xFF64748B, sortOrder: 40 },
];

function seedCaptureDefaults(file) {
  const countRows = file.query('SELECT COUNT(*) AS c FROM tags');
  const count = Number(countRows[0] && countRows[0].c) || 0;
  if (count === 0) {
    for (const tag of BUILTIN_TAGS) {
      file.db.run(
        'INSERT OR IGNORE INTO tags ' +
          '(id, key, name, color_argb, sort_order, is_builtin, created_at) ' +
          'VALUES (?, ?, ?, ?, ?, 1, ?)',
        [
          tag.id,
          tag.key,
          tag.name,
          tag.colorArgb,
          tag.sortOrder,
          Date.UTC(2026, 0, 1),
        ],
      );
    }
  }
  file.db.run(
    "INSERT OR IGNORE INTO app_meta (key, value) VALUES ('favorite_layout_version', '2')",
  );
}

// Existing Windows users have an older captures.db. CREATE TABLE IF NOT EXISTS
// does not add new columns, so apply column migrations before syncing/using it.
function migrateCapturesSchema(file) {
  for (const [table, columns] of Object.entries(CAPTURES_COLUMN_MIGRATIONS)) {
    const existing = new Set(file.query(`PRAGMA table_info(${table})`).map((row) => row.name));
    for (const [name, type] of columns) {
      if (!existing.has(name)) {
        file.run(`ALTER TABLE ${table} ADD COLUMN ${name} ${type}`);
      }
    }
  }
  seedCaptureDefaults(file);
}

class DbFile {
  constructor(sql, file) {
    this.db = sql;
    this.file = file;
  }

  persist() {
    fs.writeFileSync(this.file, Buffer.from(this.db.export()));
  }

  query(sql, params = []) {
    const stmt = this.db.prepare(sql);
    const rows = [];
    try {
      stmt.bind(params);
      while (stmt.step()) rows.push(stmt.getAsObject());
    } finally {
      stmt.free();
    }
    return rows;
  }

  run(sql, params = []) {
    this.db.run(sql, params);
    const idRows = this.query('SELECT last_insert_rowid() AS id');
    const changes = this.db.getRowsModified();
    this.persist();
    return {
      lastId: idRows.length ? Number(idRows[0].id) : 0,
      changes: Number(changes),
    };
  }
}

async function openDb(SQL, file, schema) {
  let db;
  if (fs.existsSync(file)) {
    try {
      db = new SQL.Database(new Uint8Array(fs.readFileSync(file)));
    } catch (e) {
      // Keep the corrupt file for recovery and start fresh.
      try {
        fs.copyFileSync(file, `${file}.corrupt-${Date.now()}`);
      } catch (_) {}
      db = new SQL.Database();
    }
  } else {
    db = new SQL.Database();
  }
  db.exec(schema);
  const wrapper = new DbFile(db, file);
  wrapper.persist();
  return wrapper;
}

async function createStore(userDataDir) {
  const wasmBinary = fs.readFileSync(require.resolve('sql.js/dist/sql-wasm.wasm'));
  const SQL = await initSqlJs({ wasmBinary });
  fs.mkdirSync(userDataDir, { recursive: true });
  const captures = await openDb(SQL, path.join(userDataDir, 'captures.db'), CAPTURES_SCHEMA);
  migrateCapturesSchema(captures);
  captures.persist();
  const cycle = await openDb(SQL, path.join(userDataDir, 'cycle.db'), CYCLE_SCHEMA);
  return { captures, cycle, SQL };
}

function whichDb(store, sql) {
  return /period_episodes|day_records|cycle_settings/.test(sql)
    ? store.cycle
    : store.captures;
}

// ---------------------------------------------------------------------------
// Sync snapshots
// ---------------------------------------------------------------------------

// Explicit columns keep snapshots stable across schema versions and match the
// Android app's tables. `sync_meta` is local-only and never synced.
const SYNC_TABLES = [
  {
    db: 'captures',
    name: 'captures',
    columns: ['id', 'content', 'reaction', 'source_hint', 'captured_at', 'favorite_at', 'favorite_note', 'tag_status', 'tag_generated_at'],
    order: 'id',
    required: true,
  },
  { db: 'captures', name: 'capture_appends', columns: ['id', 'capture_id', 'content', 'created_at'], order: 'id', required: true },
  {
    db: 'captures',
    name: 'chat_sessions',
    columns: ['id', 'capture_id', 'capture_ids', 'context_label', 'context_text', 'title', 'title_source', 'persona_id', 'created_at', 'updated_at'],
    order: 'id',
    required: true,
  },
  { db: 'captures', name: 'chat_messages', columns: ['id', 'session_id', 'role', 'content', 'created_at'], order: 'id', required: true },
  { db: 'captures', name: 'chat_highlights', columns: ['id', 'group_id', 'session_id', 'message_id', 'start_offset', 'end_offset', 'quote', 'color_index', 'created_at'], order: 'id' },
  { db: 'captures', name: 'tags', columns: ['id', 'key', 'name', 'color_argb', 'sort_order', 'is_builtin', 'created_at'], order: 'id' },
  { db: 'captures', name: 'capture_tags', columns: ['capture_id', 'tag_id', 'created_at'], order: 'capture_id, tag_id' },
  { db: 'captures', name: 'favorite_nodes', columns: ['capture_id', 'x', 'y'], order: 'capture_id' },
  { db: 'captures', name: 'favorite_links', columns: ['from_capture_id', 'to_capture_id', 'created_at'], order: 'from_capture_id, to_capture_id' },
  { db: 'captures', name: 'app_meta', columns: ['key', 'value'], order: 'key' },
  { db: 'cycle', name: 'period_episodes', columns: ['id', 'start_date', 'end_date'], order: 'id', required: true },
  { db: 'cycle', name: 'day_records', columns: ['date', 'flow', 'cramps', 'note'], order: 'date', required: true },
  { db: 'cycle', name: 'cycle_settings', columns: ['id', 'typical_cycle_length', 'typical_period_length', 'onboarded'], order: 'id', required: true },
];

function exportSnapshot(store) {
  const snapshot = {
    format: 1,
    app: 'float',
    captures: {},
    cycle: {},
  };
  for (const t of SYNC_TABLES) {
    snapshot[t.db][t.name] = store[t.db].query(
      `SELECT ${t.columns.join(', ')} FROM ${t.name} ORDER BY ${t.order}`,
    );
  }
  return snapshot;
}

function validateSnapshot(snapshot) {
  if (!snapshot || typeof snapshot !== 'object') {
    throw new Error('同步数据格式无效');
  }
  if (snapshot.format !== undefined && snapshot.format !== 1) {
    throw new Error('同步数据版本不受支持');
  }
  for (const t of SYNC_TABLES) {
    const rows = snapshot[t.db] && snapshot[t.db][t.name];
    if (rows === undefined && !t.required) continue;
    if (!Array.isArray(rows)) {
      throw new Error(`同步数据缺少数据表：${t.name}`);
    }
    for (const row of rows) {
      if (!row || typeof row !== 'object') {
        throw new Error(`同步数据表 ${t.name} 含有无效记录`);
      }
    }
  }
}

function isSnapshotEmpty(snapshot) {
  for (const t of SYNC_TABLES) {
    if (t.name === 'cycle_settings' || t.name === 'app_meta') continue;
    const rows = snapshot[t.db] && snapshot[t.db][t.name];
    if (!Array.isArray(rows)) continue;
    if (t.name === 'tags') {
      if (rows.some((row) => Number(row.is_builtin) !== 1)) return false;
      continue;
    }
    if (Array.isArray(rows) && rows.length > 0) return false;
  }
  return true;
}

/**
 * Replace local data with a snapshot. Used when pulling from the sync server,
 * or for restoring a backup.
 */
function importSnapshot(store, snapshot) {
  validateSnapshot(snapshot);
  const dbs = [store.captures, store.cycle];
  for (const d of dbs) d.db.exec('BEGIN');
  try {
    for (const t of SYNC_TABLES) {
      const file = store[t.db];
      file.db.exec(`DELETE FROM ${t.name}`);
      const rows = snapshot[t.db] && snapshot[t.db][t.name];
      if (Array.isArray(rows) && rows.length > 0) {
        const sql = `INSERT INTO ${t.name} (${t.columns.join(', ')}) VALUES (${t.columns.map(() => '?').join(', ')})`;
        const stmt = file.db.prepare(sql);
        try {
          for (const row of rows) {
            const values = t.columns.map((c) => (row[c] === undefined ? null : row[c]));
            stmt.run(values);
          }
        } finally {
          stmt.free();
        }
      }
    }
    // The cycle module expects its single settings row to exist.
    store.cycle.db.exec(
      'INSERT INTO cycle_settings (id, typical_cycle_length, typical_period_length, onboarded) ' +
        'SELECT 1, 28, 5, 0 WHERE NOT EXISTS (SELECT 1 FROM cycle_settings)',
    );
    seedCaptureDefaults(store.captures);
    for (const d of dbs) d.db.exec('COMMIT');
  } catch (e) {
    for (const d of dbs) {
      try {
        d.db.exec('ROLLBACK');
      } catch (_) {}
    }
    throw e;
  }
  for (const d of dbs) d.persist();
}

module.exports = {
  createStore,
  whichDb,
  exportSnapshot,
  importSnapshot,
  isSnapshotEmpty,
};
