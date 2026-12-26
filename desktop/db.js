'use strict';

const fs = require('fs');
const path = require('path');
const initSqlJs = require('sql.js');

// Same tables as the Android Float app (captures.db).
const CAPTURES_SCHEMA = `
CREATE TABLE IF NOT EXISTS captures (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  content TEXT NOT NULL,
  reaction TEXT,
  source_hint TEXT,
  captured_at INTEGER NOT NULL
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
  persona_id TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS chat_messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id INTEGER NOT NULL,
  role TEXT NOT NULL,
  content TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS sync_meta (
  key TEXT PRIMARY KEY,
  value TEXT
);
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
  { db: 'captures', name: 'captures', columns: ['id', 'content', 'reaction', 'source_hint', 'captured_at'], order: 'id' },
  { db: 'captures', name: 'capture_appends', columns: ['id', 'capture_id', 'content', 'created_at'], order: 'id' },
  { db: 'captures', name: 'chat_sessions', columns: ['id', 'capture_id', 'persona_id', 'created_at'], order: 'id' },
  { db: 'captures', name: 'chat_messages', columns: ['id', 'session_id', 'role', 'content', 'created_at'], order: 'id' },
  { db: 'cycle', name: 'period_episodes', columns: ['id', 'start_date', 'end_date'], order: 'id' },
  { db: 'cycle', name: 'day_records', columns: ['date', 'flow', 'cramps', 'note'], order: 'date' },
  { db: 'cycle', name: 'cycle_settings', columns: ['id', 'typical_cycle_length', 'typical_period_length', 'onboarded'], order: 'id' },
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
    if (t.name === 'cycle_settings') continue;
    const rows = snapshot[t.db] && snapshot[t.db][t.name];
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
      if (snapshot[t.db][t.name].length > 0) {
        const sql = `INSERT INTO ${t.name} (${t.columns.join(', ')}) VALUES (${t.columns.map(() => '?').join(', ')})`;
        const stmt = file.db.prepare(sql);
        try {
          for (const row of snapshot[t.db][t.name]) {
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
