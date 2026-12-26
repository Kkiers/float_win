import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../models/capture_append.dart';
import '../models/capture_item.dart';
import '../models/capture_tag.dart';
import '../models/favorite_graph.dart';
import 'analytics_service.dart';
import 'sync_service.dart';

class CaptureStorage {
  CaptureStorage._();
  static final CaptureStorage instance = CaptureStorage._();
  static const _tag = 'CaptureStorage';

  Database? _db;

  /// 测试用：设置数据库路径。
  /// - `null`（默认）→ 使用 getDatabasesPath() + 'captures.db'
  /// - `inMemoryDatabasePath` → 使用内存数据库
  @visibleForTesting
  String? testDbPath;

  /// 测试用：关闭当前数据库并清空内部引用，让下一次操作重新打开数据库。
  @visibleForTesting
  Future<void> closeForTesting() async {
    await _db?.close();
    _db = null;
  }

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _open();
    return _db!;
  }

  Future<Database> _open() async {
    final path = testDbPath ?? join(await getDatabasesPath(), 'captures.db');
    AnalyticsService.instance.info(_tag, '打开数据库', properties: {'path': path});

    return openDatabase(
      path,
      version: 7,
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
        await _createChatTables(db);
        await _upgradeChatSessionMetadata(db);
        await _addChatTitleColumns(db);
        await _createChatHighlightTable(db);
        await _createAppMetaTable(db);
        await db.insert('app_meta', {
          'key': 'favorite_layout_version',
          'value': '2',
        });
        await _createAppendsTable(db);
        await _createTagTables(db);
        await _createFavoriteTables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createChatTables(db);
        if (oldVersion < 3) await _createAppendsTable(db);
        if (oldVersion < 4) {
          await _addColumnIfMissing(db, 'captures', 'favorite_at', 'INTEGER');
          await _addColumnIfMissing(db, 'captures', 'favorite_note', 'TEXT');
          await _addColumnIfMissing(db, 'captures', 'tag_status', 'TEXT');
          await _addColumnIfMissing(
              db, 'captures', 'tag_generated_at', 'INTEGER');
          await _createTagTables(db);
          await _createFavoriteTables(db);
        }
        if (oldVersion < 5) {
          await _upgradeChatSessionMetadata(db);
          await _createAppMetaTable(db);
        }
        if (oldVersion < 6) {
          await _addChatTitleColumns(db);
        }
        if (oldVersion < 7) {
          await _createChatHighlightTable(db);
        }
      },
    );
  }

  Future<void> _createChatHighlightTable(Database db) async {
    await db.execute('''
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
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_chat_highlights_message
      ON chat_highlights(session_id, message_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_chat_highlights_group
      ON chat_highlights(group_id)
    ''');
  }

  Future<void> _addChatTitleColumns(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(chat_sessions)');
    final names = columns.map((row) => row['name'] as String).toSet();
    if (!names.contains('title')) {
      await db.execute('ALTER TABLE chat_sessions ADD COLUMN title TEXT');
    }
    if (!names.contains('title_source')) {
      await db.execute(
        'ALTER TABLE chat_sessions ADD COLUMN title_source TEXT',
      );
    }
  }

  Future<void> _createAppMetaTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }

  Future<void> _upgradeChatSessionMetadata(Database db) async {
    await _addColumnIfMissing(db, 'chat_sessions', 'capture_ids', 'TEXT');
    await _addColumnIfMissing(db, 'chat_sessions', 'context_label', 'TEXT');
    await _addColumnIfMissing(db, 'chat_sessions', 'context_text', 'TEXT');
    await _addColumnIfMissing(db, 'chat_sessions', 'updated_at', 'INTEGER');
  }

  /// 旧版试用包可能只降级了 user_version 而没有删除列，因此升级必须幂等。
  Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    final exists = columns.any((row) => row['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  Future<String?> getMeta(String key) async {
    final db = await database;
    final rows = await db.query(
      'app_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setMeta(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_meta',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    SyncService.instance.markLocalDirty();
  }

  Future<void> _createTagTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tags (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        key TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL UNIQUE,
        color_argb INTEGER NOT NULL,
        sort_order INTEGER NOT NULL,
        is_builtin INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS capture_tags (
        capture_id INTEGER NOT NULL,
        tag_id INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        PRIMARY KEY (capture_id, tag_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_capture_tags_tag ON capture_tags(tag_id)',
    );
    final count = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) AS c FROM tags'),
    );
    if ((count ?? 0) == 0) {
      for (final tag in CaptureTag.builtIns) {
        await db.insert('tags', tag.toMap()..remove('id'));
      }
    }
  }

  Future<void> _createFavoriteTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS favorite_nodes (
        capture_id INTEGER PRIMARY KEY,
        x REAL NOT NULL,
        y REAL NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS favorite_links (
        from_capture_id INTEGER NOT NULL,
        to_capture_id INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        PRIMARY KEY (from_capture_id, to_capture_id)
      )
    ''');
  }

  Future<void> _createAppendsTable(Database db) async {
    await db.execute('''
      CREATE TABLE capture_appends (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        capture_id INTEGER NOT NULL,
        content TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _createChatTables(Database db) async {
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
  }

  Future<int> insert(CaptureItem item) async {
    final db = await database;
    final values = item.toMap()..remove('id');
    values['tag_status'] = item.tagStatus ?? 'pending';
    final id = await db.insert('captures', values);
    SyncService.instance.markLocalDirty();
    AnalyticsService.instance.trackEvent('db_insert', properties: {
      'id': id,
      'content_length': item.content.length,
      'has_reaction': item.reaction != null,
    });
    return id;
  }

  Future<List<CaptureItem>> getAll() async {
    final db = await database;
    final rows = await db.query(
      'captures',
      orderBy: 'captured_at DESC',
    );
    AnalyticsService.instance
        .debug(_tag, '查询全部', properties: {'count': rows.length});
    return _attachTags(db, rows);
  }

  Future<List<CaptureItem>> search(String query) async {
    final db = await database;
    final like = '%$query%';
    final rows = await db.query(
      'captures',
      where: 'content LIKE ? OR source_hint LIKE ?',
      whereArgs: [like, like],
      orderBy: 'captured_at DESC',
    );
    AnalyticsService.instance
        .debug(_tag, '搜索', properties: {'query': query, 'count': rows.length});
    return _attachTags(db, rows);
  }

  Future<CaptureItem?> getById(int id) async {
    final db = await database;
    final rows = await db.query(
      'captures',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final items = await _attachTags(db, rows);
    return items.first;
  }

  /// 把一段文字作为「追加块」存到某条想法下方（独立小卡片，不拼进正文）。
  Future<void> appendBlock(int captureId, String content) async {
    final db = await database;
    await db.insert('capture_appends', {
      'capture_id': captureId,
      'content': content,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    SyncService.instance.markLocalDirty();
    AnalyticsService.instance
        .trackEvent('db_append', properties: {'id': captureId});
  }

  /// 某条想法的全部追加块（旧→新）。
  Future<List<CaptureAppend>> getAppends(int captureId) async {
    final db = await database;
    final rows = await db.query(
      'capture_appends',
      where: 'capture_id = ?',
      whereArgs: [captureId],
      orderBy: 'created_at ASC',
    );
    return rows.map(CaptureAppend.fromMap).toList();
  }

  /// 编辑想法正文（覆盖内容）。
  Future<void> updateContent(int id, String content) async {
    final db = await database;
    await db.update('captures', {'content': content},
        where: 'id = ?', whereArgs: [id]);
    SyncService.instance.markLocalDirty();
    AnalyticsService.instance.trackEvent('db_edit', properties: {'id': id});
  }

  Future<void> delete(int id) async {
    final db = await database;
    await db.delete('favorite_links',
        where: 'from_capture_id = ? OR to_capture_id = ?', whereArgs: [id, id]);
    await db.delete('favorite_nodes', where: 'capture_id = ?', whereArgs: [id]);
    await db.delete('capture_tags', where: 'capture_id = ?', whereArgs: [id]);
    await db
        .delete('capture_appends', where: 'capture_id = ?', whereArgs: [id]);
    await db.delete('captures', where: 'id = ?', whereArgs: [id]);
    SyncService.instance.markLocalDirty();
    AnalyticsService.instance.trackEvent('db_delete', properties: {'id': id});
  }

  Future<int> count() async {
    // noop
    final db = await database;
    final result = await db.rawQuery('SELECT COUNT(*) AS c FROM captures');
    final c = Sqflite.firstIntValue(result) ?? 0;
    AnalyticsService.instance.debug(_tag, '计数', properties: {'count': c});
    return c;
  }

  // ── 标签 ─────────────────────────────────────────────────────────────

  Future<List<CaptureItem>> _attachTags(
    Database db,
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final items = rows.map(CaptureItem.fromMap).toList(growable: false);
    final ids = items.map((e) => e.id).whereType<int>().toList(growable: false);
    if (ids.isEmpty) return items;

    final placeholders = List.filled(ids.length, '?').join(',');
    final tagRows = await db.rawQuery(
      '''
      SELECT ct.capture_id, t.*
      FROM capture_tags ct
      JOIN tags t ON t.id = ct.tag_id
      WHERE ct.capture_id IN ($placeholders)
      ORDER BY t.sort_order ASC, t.name COLLATE NOCASE ASC
      ''',
      ids,
    );
    final byCapture = <int, List<CaptureTag>>{};
    for (final row in tagRows) {
      final captureId = row['capture_id'] as int;
      (byCapture[captureId] ??= []).add(CaptureTag.fromMap(row));
    }
    return [
      for (final item in items)
        item.copyWith(tags: byCapture[item.id] ?? const []),
    ];
  }

  Future<List<CaptureTag>> getAllTags() async {
    final db = await database;
    final rows = await db.query(
      'tags',
      orderBy: 'sort_order ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(CaptureTag.fromMap).toList(growable: false);
  }

  Future<CaptureTag?> getTagById(int id) async {
    final db = await database;
    final rows = await db.query(
      'tags',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : CaptureTag.fromMap(rows.first);
  }

  /// 创建一个自定义标签。名称最多 16 个字符，重名时直接复用已有标签。
  Future<CaptureTag> createTag(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) throw ArgumentError.value(rawName, 'name', '标签名不能为空');
    if (name.runes.length > 16) {
      throw ArgumentError.value(rawName, 'name', '标签名最多 16 个字符');
    }
    final db = await database;
    final existing = await db.query(
      'tags',
      where: 'name = ? COLLATE NOCASE',
      whereArgs: [name],
      limit: 1,
    );
    if (existing.isNotEmpty) return CaptureTag.fromMap(existing.first);

    final row = await db.rawQuery(
      'SELECT COALESCE(MAX(sort_order), 40) AS m, COUNT(*) AS c FROM tags',
    );
    final maxOrder = (row.first['m'] as int?) ?? 40;
    final count = (row.first['c'] as int?) ?? 0;
    final now = DateTime.now();
    final tag = CaptureTag(
      key: 'custom_${now.microsecondsSinceEpoch}_${count + 1}',
      name: name,
      colorArgb:
          CaptureTag.customPalette[count % CaptureTag.customPalette.length],
      sortOrder: maxOrder + 10,
      isBuiltin: false,
      createdAt: now,
    );
    final id = await db.insert('tags', tag.toMap()..remove('id'));
    SyncService.instance.markLocalDirty();
    return tag.copyWith(id: id);
  }

  /// 替换某条想法的标签，并记为手动选择，后续 AI 分类不会覆盖。
  Future<void> setTagsForCapture(int captureId, Iterable<int> tagIds) async {
    final ids = tagIds.toSet().toList(growable: false);
    final db = await database;
    await db.transaction((txn) async {
      if (ids.isNotEmpty) {
        final placeholders = List.filled(ids.length, '?').join(',');
        final valid = await txn.rawQuery(
          'SELECT id FROM tags WHERE id IN ($placeholders)',
          ids,
        );
        if (valid.length != ids.length) throw ArgumentError('包含不存在的标签');
      }
      await txn.delete('capture_tags',
          where: 'capture_id = ?', whereArgs: [captureId]);
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final tagId in ids) {
        await txn.insert('capture_tags', {
          'capture_id': captureId,
          'tag_id': tagId,
          'created_at': now,
        });
      }
      await txn.update(
        'captures',
        {'tag_status': 'manual', 'tag_generated_at': now},
        where: 'id = ?',
        whereArgs: [captureId],
      );
    });
    SyncService.instance.markLocalDirty();
    AnalyticsService.instance.trackEvent('capture_tags_manual', properties: {
      'capture_id': captureId,
      'tag_count': ids.length,
    });
  }

  /// 保存 AI/本地规则结果。用户手动设置过的条目永不被覆盖。
  Future<bool> saveTaggingResult(
    int captureId,
    Iterable<int> tagIds, {
    required String status,
  }) async {
    final ids = tagIds.toSet().toList(growable: false);
    final db = await database;
    final changed = await db.transaction((txn) async {
      final rows = await txn.query(
        'captures',
        columns: ['tag_status'],
        where: 'id = ?',
        whereArgs: [captureId],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['tag_status'] == 'manual') return false;
      if (ids.isNotEmpty) {
        final placeholders = List.filled(ids.length, '?').join(',');
        final valid = await txn.rawQuery(
          'SELECT id FROM tags WHERE id IN ($placeholders)',
          ids,
        );
        if (valid.length != ids.length) throw ArgumentError('包含不存在的标签');
      }
      await txn.delete('capture_tags',
          where: 'capture_id = ?', whereArgs: [captureId]);
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final tagId in ids) {
        await txn.insert('capture_tags', {
          'capture_id': captureId,
          'tag_id': tagId,
          'created_at': now,
        });
      }
      await txn.update(
        'captures',
        {'tag_status': status, 'tag_generated_at': now},
        where: 'id = ?',
        whereArgs: [captureId],
      );
      return true;
    });
    if (changed) SyncService.instance.markLocalDirty();
    return changed;
  }

  Future<int> countPendingTagging() async {
    final db = await database;
    const sql =
        'SELECT COUNT(*) AS c FROM captures WHERE tag_generated_at IS NULL';
    return Sqflite.firstIntValue(await db.rawQuery(sql)) ?? 0;
  }

  Future<List<CaptureItem>> getPendingTagging({int limit = 20}) async {
    final db = await database;
    final rows = await db.query(
      'captures',
      where:
          'tag_generated_at IS NULL AND (tag_status IS NULL OR tag_status = ? OR tag_status = ?)',
      whereArgs: ['pending', 'failed'],
      orderBy: 'captured_at ASC',
      limit: limit,
    );
    return _attachTags(db, rows);
  }

  // ── 收藏星图 ─────────────────────────────────────────────────────────

  Future<void> setFavorite(
    int captureId, {
    required bool favorite,
    String? note,
    Offset? position,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      if (favorite) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final values = <String, Object?>{'favorite_at': now};
        if (note != null) values['favorite_note'] = note;
        await txn.update('captures', values,
            where: 'id = ?', whereArgs: [captureId]);
        if (position != null) {
          await txn.insert(
            'favorite_nodes',
            {
              'capture_id': captureId,
              'x': position.dx,
              'y': position.dy,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      } else {
        await txn.delete(
          'favorite_links',
          where: 'from_capture_id = ? OR to_capture_id = ?',
          whereArgs: [captureId, captureId],
        );
        await txn.delete('favorite_nodes',
            where: 'capture_id = ?', whereArgs: [captureId]);
        await txn.update(
          'captures',
          {'favorite_at': null, 'favorite_note': null},
          where: 'id = ?',
          whereArgs: [captureId],
        );
      }
    });
    SyncService.instance.markLocalDirty();
  }

  Future<void> updateFavoriteNote(int captureId, String? note) async {
    final db = await database;
    await db.update(
      'captures',
      {'favorite_note': note?.trim().isEmpty == true ? null : note?.trim()},
      where: 'id = ?',
      whereArgs: [captureId],
    );
    SyncService.instance.markLocalDirty();
  }

  Future<FavoriteGraph> loadFavoriteGraph() async {
    final db = await database;
    final favoriteRows = await db.query(
      'captures',
      columns: ['id'],
      where: 'favorite_at IS NOT NULL',
    );
    final nodeRows = await db.query('favorite_nodes');
    final linkRows = await db.query('favorite_links');
    final nodes = <int, FavoriteNode>{};
    for (final row in favoriteRows) {
      final id = row['id'] as int;
      nodes[id] = FavoriteNode(captureId: id, position: Offset.zero);
    }
    for (final row in nodeRows) {
      final id = row['capture_id'] as int;
      if (!nodes.containsKey(id)) continue;
      nodes[id] = FavoriteNode(
        captureId: id,
        position: Offset(
          (row['x'] as num).toDouble(),
          (row['y'] as num).toDouble(),
        ),
      );
    }
    final links = <FavoriteLink>[
      for (final row in linkRows)
        if (nodes.containsKey(row['from_capture_id'] as int) &&
            nodes.containsKey(row['to_capture_id'] as int))
          FavoriteLink(
            fromCaptureId: row['from_capture_id'] as int,
            toCaptureId: row['to_capture_id'] as int,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              row['created_at'] as int,
            ),
          ),
    ];
    return FavoriteGraph(nodes: nodes, links: links);
  }

  Future<void> saveFavoritePosition(int captureId, Offset position) async {
    await saveFavoritePositions({captureId: position});
  }

  Future<void> saveFavoritePositions(Map<int, Offset> positions) async {
    if (positions.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      for (final entry in positions.entries) {
        await txn.insert(
          'favorite_nodes',
          {
            'capture_id': entry.key,
            'x': entry.value.dx,
            'y': entry.value.dy,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    SyncService.instance.markLocalDirty();
  }

  Future<bool> addFavoriteLink({
    required int fromCaptureId,
    required int toCaptureId,
  }) async {
    final graph = await loadFavoriteGraph();
    final error = graph.validateNewLink(fromCaptureId, toCaptureId);
    if (error != null) return false;
    final db = await database;
    await db.insert(
      'favorite_links',
      {
        'from_capture_id': fromCaptureId,
        'to_capture_id': toCaptureId,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    SyncService.instance.markLocalDirty();
    return true;
  }

  Future<void> deleteFavoriteLink({
    required int fromCaptureId,
    required int toCaptureId,
  }) async {
    final db = await database;
    await db.delete(
      'favorite_links',
      where: 'from_capture_id = ? AND to_capture_id = ?',
      whereArgs: [fromCaptureId, toCaptureId],
    );
    SyncService.instance.markLocalDirty();
  }

  Future<List<FavoriteLink>> getFavoriteLinksFor(int captureId) async {
    final db = await database;
    final rows = await db.query(
      'favorite_links',
      where: 'from_capture_id = ? OR to_capture_id = ?',
      whereArgs: [captureId, captureId],
    );
    return [
      for (final row in rows)
        FavoriteLink(
          fromCaptureId: row['from_capture_id'] as int,
          toCaptureId: row['to_capture_id'] as int,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at'] as int,
          ),
        ),
    ];
  }
}
