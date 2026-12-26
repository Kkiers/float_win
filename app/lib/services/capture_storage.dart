import 'dart:ui';

import '../models/capture_append.dart';
import '../models/capture_item.dart';
import '../models/capture_tag.dart';
import '../models/favorite_graph.dart';
import 'analytics_service.dart';
import 'bridge_db.dart';

class CaptureStorage {
  CaptureStorage._();
  static final CaptureStorage instance = CaptureStorage._();
  static const _tag = 'CaptureStorage';

  final Database _db = Database();

  Future<Database> get database async => _db;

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
  }

  Future<int> insert(CaptureItem item) async {
    final db = await database;
    final values = item.toMap()..remove('id');
    values['tag_status'] = item.tagStatus ?? 'pending';
    final id = await db.insert('captures', values);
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
  }

  Future<void> updateFavoriteNote(int captureId, String? note) async {
    final db = await database;
    await db.update(
      'captures',
      {'favorite_note': note?.trim().isEmpty == true ? null : note?.trim()},
      where: 'id = ?',
      whereArgs: [captureId],
    );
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
