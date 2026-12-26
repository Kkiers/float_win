import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const initSqlJs = require('sql.js');
const { createStore, exportSnapshot, importSnapshot, isSnapshotEmpty } = require('../desktop/db.js');

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'float-desktop-db-test-'));

try {
  const SQL = await initSqlJs({
    wasmBinary: fs.readFileSync(require.resolve('sql.js/dist/sql-wasm.wasm')),
  });

  // Simulate the previous Windows schema (version 3) with one existing capture.
  const old = new SQL.Database();
  old.exec(`
    CREATE TABLE captures (
      id INTEGER PRIMARY KEY AUTOINCREMENT, content TEXT NOT NULL, reaction TEXT,
      source_hint TEXT, captured_at INTEGER NOT NULL
    );
    CREATE TABLE capture_appends (id INTEGER PRIMARY KEY AUTOINCREMENT, capture_id INTEGER NOT NULL, content TEXT NOT NULL, created_at INTEGER NOT NULL);
    CREATE TABLE chat_sessions (id INTEGER PRIMARY KEY AUTOINCREMENT, capture_id INTEGER NOT NULL, persona_id TEXT NOT NULL, created_at INTEGER NOT NULL);
    CREATE TABLE chat_messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id INTEGER NOT NULL, role TEXT NOT NULL, content TEXT NOT NULL, created_at INTEGER NOT NULL);
    CREATE TABLE sync_meta (key TEXT PRIMARY KEY, value TEXT);
    INSERT INTO captures (content, reaction, source_hint, captured_at) VALUES ('旧版电脑端想法', '保留', 'pc', 1700000000000);
  `);
  fs.writeFileSync(path.join(tempDir, 'captures.db'), Buffer.from(old.export()));
  old.close();

  const store = await createStore(tempDir);
  const captureColumns = store.captures.query('PRAGMA table_info(captures)').map((r) => r.name);
  const chatColumns = store.captures.query('PRAGMA table_info(chat_sessions)').map((r) => r.name);
  for (const column of ['favorite_at', 'favorite_note', 'tag_status', 'tag_generated_at']) {
    assert.ok(captureColumns.includes(column), `captures missing migrated column ${column}`);
  }
  for (const column of ['capture_ids', 'title', 'title_source', 'updated_at', 'context_label', 'context_text']) {
    assert.ok(chatColumns.includes(column), `chat_sessions missing migrated column ${column}`);
  }
  assert.equal(store.captures.query('SELECT content FROM captures')[0].content, '旧版电脑端想法');
  assert.equal(store.captures.query('SELECT COUNT(*) AS c FROM tags')[0].c, 4);
  assert.equal(
    store.captures.query("SELECT value FROM app_meta WHERE key = 'favorite_layout_version'")[0].value,
    '2',
  );

  let snapshot = exportSnapshot(store);
  assert.equal(snapshot.captures.chat_highlights.length, 0);
  assert.equal(snapshot.captures.tags.length, 4);
  assert.equal(snapshot.captures.capture_tags.length, 0);
  assert.equal(isSnapshotEmpty(snapshot), false);

  // Simulate a snapshot sent by the updated phone, including favorites etc.
  const now = 1798314000000;
  const rows = snapshot.captures.captures;
  rows[0] = {
    ...rows[0],
    favorite_at: now,
    favorite_note: '星标备注',
    tag_status: 'manual',
    tag_generated_at: now,
  };
  rows.push({
    id: 2,
    content: '被收藏的第二条',
    reaction: null,
    source_hint: 'phone',
    captured_at: now,
    favorite_at: now,
    favorite_note: null,
    tag_status: 'pending',
    tag_generated_at: null,
  });
  snapshot.captures.tags.push({
    id: 5,
    key: 'custom_test',
    name: '测试标签',
    color_argb: 0xff2e8b8b,
    sort_order: 50,
    is_builtin: 0,
    created_at: now,
  });
  snapshot.captures.capture_tags = [
    { capture_id: 1, tag_id: 1, created_at: now },
    { capture_id: 1, tag_id: 5, created_at: now },
  ];
  snapshot.captures.favorite_nodes = [{ capture_id: 1, x: 12.5, y: 34.5 }];
  snapshot.captures.favorite_links = [
    { from_capture_id: 1, to_capture_id: 2, created_at: now },
  ];
  snapshot.captures.chat_sessions.push({
    id: 1,
    capture_id: 1,
    capture_ids: '[1,2]',
    context_label: '两条收藏',
    context_text: '一起追问的背景',
    title: '手动标题',
    title_source: 'manual',
    persona_id: 'thinker',
    created_at: now,
    updated_at: now,
  });
  snapshot.captures.chat_messages.push({
    id: 1,
    session_id: 1,
    role: 'user',
    content: '带高亮的消息',
    created_at: now,
  });
  snapshot.captures.chat_highlights.push({
    id: 1,
    group_id: 'g1',
    session_id: 1,
    message_id: 1,
    start_offset: 0,
    end_offset: 2,
    quote: '带高',
    color_index: 1,
    created_at: now,
  });
  snapshot.cycle.cycle_settings = [
    { id: 1, typical_cycle_length: 29, typical_period_length: 6, onboarded: 1 },
  ];

  importSnapshot(store, snapshot);
  assert.deepEqual(exportSnapshot(store), snapshot);
  assert.equal(store.captures.query('SELECT COUNT(*) AS c FROM favorite_links')[0].c, 1);
  assert.equal(store.cycle.query('SELECT COUNT(*) AS c FROM cycle_settings')[0].c, 1);

  // An old snapshot without the new tables/columns must still import cleanly.
  const legacy = {
    format: 1,
    app: 'float',
    captures: {
      captures: [{ id: 7, content: '旧快照想法', reaction: null, source_hint: null, captured_at: 1700000000000 }],
      capture_appends: [],
      chat_sessions: [],
      chat_messages: [],
    },
    cycle: { period_episodes: [], day_records: [], cycle_settings: [] },
  };
  importSnapshot(store, legacy);
  const afterLegacy = exportSnapshot(store);
  assert.equal(afterLegacy.captures.captures[0].content, '旧快照想法');
  assert.equal(afterLegacy.captures.tags.length, 4);
  assert.equal(afterLegacy.captures.favorite_links.length, 0);
  assert.equal(afterLegacy.cycle.cycle_settings.length, 1);

  const builtinsOnly = exportSnapshot(await createStore(path.join(tempDir, 'empty')));
  assert.equal(isSnapshotEmpty(builtinsOnly), true);

  console.log('desktop sync db migration/import tests passed');
} finally {
  fs.rmSync(tempDir, { recursive: true, force: true });
}
