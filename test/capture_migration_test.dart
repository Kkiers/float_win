import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/chat_highlight.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/chat_storage.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDir;
  late String dbPath;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('float_migration_');
    dbPath = p.join(tempDir.path, 'captures.db');
    CaptureStorage.instance.testDbPath = dbPath;
    await CaptureStorage.instance.closeForTesting();
  });

  tearDown(() async {
    await CaptureStorage.instance.closeForTesting();
    CaptureStorage.instance.testDbPath = null;
    await tempDir.delete(recursive: true);
  });

  test('v3 迁移到 v6 保留旧数据、追问、标题并写入内置标签', () async {
    final db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE captures (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              content TEXT NOT NULL,
              reaction TEXT,
              source_hint TEXT,
              captured_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE capture_appends (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              capture_id INTEGER NOT NULL,
              content TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE chat_sessions (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              capture_id INTEGER NOT NULL,
              persona_id TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE chat_messages (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              session_id INTEGER NOT NULL,
              role TEXT NOT NULL,
              content TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
        },
      ),
    );
    await db.insert('captures', {
      'content': '迁移前灵感',
      'reaction': '保留',
      'source_hint': 'voice',
      'captured_at': DateTime(2026, 5, 20).millisecondsSinceEpoch,
    });
    await db.insert('chat_sessions', {
      'capture_id': 1,
      'persona_id': 'socratic',
      'created_at': DateTime(2026, 5, 21).millisecondsSinceEpoch,
    });
    await db.insert('chat_messages', {
      'session_id': 1,
      'role': 'user',
      'content': 'old question',
      'created_at': DateTime(2026, 5, 21).millisecondsSinceEpoch,
    });
    await db.close();

    final item = await CaptureStorage.instance.getById(1);
    expect(item, isNotNull);
    expect(item!.content, '迁移前灵感');
    expect(item.reaction, '保留');
    expect(item.sourceHint, 'voice');
    expect(item.favoriteAt, isNull);
    expect(item.tagStatus, isNull);

    final tags = await CaptureStorage.instance.getAllTags();
    expect(tags.length, 4);
    expect(tags.map((e) => e.key), ['work', 'business', 'long_term', 'other']);

    await CaptureStorage.instance.setFavorite(1, favorite: true);
    final updated = await CaptureStorage.instance.getById(1);
    expect(updated!.isFavorite, isTrue);

    final oldSessions = await ChatStorage.instance.getSessions(1);
    expect(oldSessions, hasLength(1));
    expect(oldSessions.single.captureIds, [1]);
    expect(oldSessions.single.messages.single.content, 'old question');
    expect(oldSessions.single.contextText, isNull);
    expect(oldSessions.single.title, isNull);

    final multiId = await ChatStorage.instance.createSession(
      0,
      'socratic',
      captureIds: [1, 2, 3],
      contextLabel: '3 selected ideas',
      contextText: 'combined context',
    );
    final all = await ChatStorage.instance.getAllSessions();
    expect(all.first.id, multiId);
    expect(all.first.isMulti, isTrue);
    expect(all.first.captureIds, [1, 2, 3]);
    expect(all.first.contextLabel, '3 selected ideas');
    expect(all.first.contextText, 'combined context');

    await ChatStorage.instance.updateTitle(
      multiId,
      '转化率复盘',
      source: 'manual',
    );
    final titled = await ChatStorage.instance.getSession(multiId);
    expect(titled!.title, '转化率复盘');
    expect(titled.titleSource, 'manual');
  });

  test('v6 迁移到 v7 创建 chat_highlights 并立即可用', () async {
    final oldDb = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE captures (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              content TEXT NOT NULL,
              reaction TEXT,
              source_hint TEXT,
              captured_at INTEGER NOT NULL,
              favorite_at INTEGER,
              favorite_note TEXT,
              tag_status TEXT,
              tag_generated_at INTEGER
            )
          ''');
          await db.execute('''
            CREATE TABLE chat_sessions (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              capture_id INTEGER NOT NULL,
              persona_id TEXT NOT NULL,
              created_at INTEGER NOT NULL,
              capture_ids TEXT,
              context_label TEXT,
              context_text TEXT,
              updated_at INTEGER,
              title TEXT,
              title_source TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE chat_messages (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              session_id INTEGER NOT NULL,
              role TEXT NOT NULL,
              content TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
        },
      ),
    );
    await oldDb.insert('chat_sessions', {
      'capture_id': 1,
      'persona_id': 'socratic',
      'created_at': DateTime(2026, 11, 12).millisecondsSinceEpoch,
    });
    await oldDb.insert('chat_messages', {
      'session_id': 1,
      'role': 'assistant',
      'content': '迁移前的高亮目标',
      'created_at': DateTime(2026, 11, 12).millisecondsSinceEpoch,
    });
    await oldDb.close();

    expect(
      await ChatStorage.instance.getHighlightsForSession(1),
      isEmpty,
    );
    await ChatStorage.instance.addHighlights([
      ChatHighlight(
        groupId: 'migration',
        sessionId: 1,
        messageId: 1,
        startOffset: 0,
        endOffset: 2,
        quote: '迁移',
        colorIndex: 0,
        createdAt: DateTime(2026, 11, 12),
      ),
    ]);
    final highlights = await ChatStorage.instance.getHighlightsForSession(1);
    expect(highlights, hasLength(1));
    expect(highlights.single.groupId, 'migration');
  });

  test('完整 v7 表的 user_version 被旧包降为 3 后仍可幂等升级', () async {
    await CaptureStorage.instance.insert(
      CaptureItem(
        content: '降级前的收藏数据',
        capturedAt: DateTime(2026, 11, 13),
      ),
    );
    await CaptureStorage.instance.setFavorite(1, favorite: true);
    await CaptureStorage.instance.closeForTesting();

    // 模拟上游旧版试用包：列已存在，但 sqlite user_version 被改回 3。
    final raw = await databaseFactory.openDatabase(dbPath);
    await raw.execute('PRAGMA user_version = 3');
    await raw.close();

    final restored = await CaptureStorage.instance.getById(1);
    expect(restored, isNotNull);
    expect(restored!.content, '降级前的收藏数据');
    expect(restored.isFavorite, isTrue);
    expect(await CaptureStorage.instance.getAllTags(), hasLength(4));
  });
}
