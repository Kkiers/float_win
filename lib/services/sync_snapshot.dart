import 'package:sqflite/sqflite.dart';

import '../models/capture_tag.dart';

/// 快照校验或写入失败时抛出，消息可直接展示给用户。
class SyncSnapshotException implements Exception {
  const SyncSnapshotException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SyncTableSpec {
  const SyncTableSpec({
    required this.database,
    required this.name,
    required this.columns,
    required this.orderBy,
    this.required = false,
  });

  /// `captures` 或 `cycle`，对应快照里的顶层分组。
  final String database;
  final String name;
  final List<String> columns;
  final String orderBy;

  /// 旧版快照必须包含的表；新版新增表对旧快照可缺省。
  final bool required;
}

/// 与 Windows 端 `desktop/db.js` 保持完全一致的同步范围与列顺序。
/// `sync_meta` 等本地辅助表不参与同步。
const List<SyncTableSpec> syncTableSpecs = [
  SyncTableSpec(
    database: 'captures',
    name: 'captures',
    columns: [
      'id',
      'content',
      'reaction',
      'source_hint',
      'captured_at',
      'favorite_at',
      'favorite_note',
      'tag_status',
      'tag_generated_at',
    ],
    orderBy: 'id',
    required: true,
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'capture_appends',
    columns: ['id', 'capture_id', 'content', 'created_at'],
    orderBy: 'id',
    required: true,
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'chat_sessions',
    columns: [
      'id',
      'capture_id',
      'capture_ids',
      'context_label',
      'context_text',
      'title',
      'title_source',
      'persona_id',
      'created_at',
      'updated_at',
    ],
    orderBy: 'id',
    required: true,
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'chat_messages',
    columns: ['id', 'session_id', 'role', 'content', 'created_at'],
    orderBy: 'id',
    required: true,
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'chat_highlights',
    columns: [
      'id',
      'group_id',
      'session_id',
      'message_id',
      'start_offset',
      'end_offset',
      'quote',
      'color_index',
      'created_at',
    ],
    orderBy: 'id',
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'tags',
    columns: [
      'id',
      'key',
      'name',
      'color_argb',
      'sort_order',
      'is_builtin',
      'created_at',
    ],
    orderBy: 'id',
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'capture_tags',
    columns: ['capture_id', 'tag_id', 'created_at'],
    orderBy: 'capture_id, tag_id',
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'favorite_nodes',
    columns: ['capture_id', 'x', 'y'],
    orderBy: 'capture_id',
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'favorite_links',
    columns: ['from_capture_id', 'to_capture_id', 'created_at'],
    orderBy: 'from_capture_id, to_capture_id',
  ),
  SyncTableSpec(
    database: 'captures',
    name: 'app_meta',
    columns: ['key', 'value'],
    orderBy: 'key',
  ),
  SyncTableSpec(
    database: 'cycle',
    name: 'period_episodes',
    columns: ['id', 'start_date', 'end_date'],
    orderBy: 'id',
    required: true,
  ),
  SyncTableSpec(
    database: 'cycle',
    name: 'day_records',
    columns: ['date', 'flow', 'cramps', 'note'],
    orderBy: 'date',
    required: true,
  ),
  SyncTableSpec(
    database: 'cycle',
    name: 'cycle_settings',
    columns: [
      'id',
      'typical_cycle_length',
      'typical_period_length',
      'onboarded',
    ],
    orderBy: 'id',
    required: true,
  ),
];

Map<String, Object?> _orderedRow(
  SyncTableSpec spec,
  Map<String, Object?> row,
) {
  return {
    for (final column in spec.columns) column: row[column],
  };
}

/// 导出整库快照。格式与 Windows 端 `exportSnapshot` / 同步服务器一致：
/// `{format: 1, app: "float", captures: {...}, cycle: {...}}`。
Future<Map<String, dynamic>> exportSyncSnapshot(
  Database capturesDb,
  Database cycleDb,
) async {
  final snapshot = <String, dynamic>{
    'format': 1,
    'app': 'float',
    'captures': <String, dynamic>{},
    'cycle': <String, dynamic>{},
  };

  for (final spec in syncTableSpecs) {
    final db = spec.database == 'captures' ? capturesDb : cycleDb;
    final rows = await db.query(
      spec.name,
      columns: spec.columns,
      orderBy: spec.orderBy,
    );
    final group = snapshot[spec.database] as Map<String, dynamic>;
    group[spec.name] =
        rows.map((row) => _orderedRow(spec, row)).toList(growable: false);
  }
  return snapshot;
}

/// 校验快照的结构；旧版核心表必须存在，新版扩展表允许从旧快照缺省。
void validateSyncSnapshot(Object? snapshot) {
  if (snapshot is! Map) {
    throw const SyncSnapshotException('同步数据格式无效');
  }
  final format = snapshot['format'];
  if (format != null && format != 1) {
    throw const SyncSnapshotException('同步数据版本不受支持');
  }

  for (final spec in syncTableSpecs) {
    final group = snapshot[spec.database];
    final rows = group is Map ? group[spec.name] : null;
    if (rows == null) {
      if (!spec.required) continue;
      throw SyncSnapshotException('同步数据缺少数据表：${spec.name}');
    }
    if (rows is! List) {
      throw SyncSnapshotException('同步数据缺少数据表：${spec.name}');
    }
    for (final row in rows) {
      if (row is! Map) {
        throw SyncSnapshotException('同步数据表 ${spec.name} 含有无效记录');
      }
    }
  }
}

/// 只有设置行、没有任何实际记录时也视为空库，避免把初始设置当成用户数据。
bool isSyncSnapshotEmpty(Map<String, dynamic> snapshot) {
  for (final spec in syncTableSpecs) {
    if (spec.name == 'cycle_settings' || spec.name == 'app_meta') continue;
    final group = snapshot[spec.database] as Map;
    final rows = group[spec.name] as List? ?? const [];
    if (spec.name == 'tags') {
      // 内置标签由应用自动创建，不代表用户已有数据；自定义标签才算。
      final hasCustomTag = rows.any(
        (row) => row is Map && (row['is_builtin'] as num?)?.toInt() != 1,
      );
      if (hasCustomTag) return false;
      continue;
    }
    if (rows.isNotEmpty) return false;
  }
  return true;
}

Future<void> _replaceTables(
  Database db,
  Map snapshot,
  String database,
) async {
  for (final spec in syncTableSpecs.where((s) => s.database == database)) {
    await db.delete(spec.name);
    final group = snapshot[database] as Map;
    final rows = group[spec.name] as List? ?? const [];
    if (rows.isEmpty) continue;

    // 这里已经由调用方开启跨库事务；不能再用 batch.commit()，否则 sqflite
    // 会尝试嵌套开启事务。
    for (final raw in rows) {
      final row = raw as Map;
      final values = <String, Object?>{};
      for (final column in spec.columns) {
        var value = row[column];
        if (value is bool) value = value ? 1 : 0;
        values[column] = value;
      }
      await db.insert(spec.name, values);
    }
  }
}

/// 用快照整体替换本机两份数据库。
///
/// 两端各自先开启事务，任一步失败都会回滚，避免只替换了一半数据。导入前
/// 仍会由同步服务在本地保留一份快照备份。
Future<void> importSyncSnapshot(
  Database capturesDb,
  Database cycleDb,
  Object? snapshot,
) async {
  validateSyncSnapshot(snapshot);
  final data = snapshot as Map;

  var capturesBegun = false;
  var cycleBegun = false;
  try {
    await capturesDb.execute('BEGIN IMMEDIATE');
    capturesBegun = true;
    await cycleDb.execute('BEGIN IMMEDIATE');
    cycleBegun = true;

    await _replaceTables(capturesDb, data, 'captures');
    await _replaceTables(cycleDb, data, 'cycle');

    // 周期模块要求始终存在唯一一行设置；云端旧快照没有该行时补默认值。
    await cycleDb.rawInsert(
      'INSERT INTO cycle_settings '
      '(id, typical_cycle_length, typical_period_length, onboarded) '
      'SELECT 1, 28, 5, 0 WHERE NOT EXISTS (SELECT 1 FROM cycle_settings)',
    );

    // 旧快照没有标签表时恢复内置标签，保证标签筛选与 AI 分类可继续使用。
    final tagCount = Sqflite.firstIntValue(
      await capturesDb.rawQuery('SELECT COUNT(*) AS c FROM tags'),
    );
    if ((tagCount ?? 0) == 0) {
      for (final tag in CaptureTag.builtIns) {
        await capturesDb.insert('tags', tag.toMap()..remove('id'));
      }
    }
    await capturesDb.rawInsert(
      "INSERT OR IGNORE INTO app_meta (key, value) "
      "VALUES ('favorite_layout_version', '2')",
    );

    await cycleDb.execute('COMMIT');
    cycleBegun = false;
    await capturesDb.execute('COMMIT');
    capturesBegun = false;
  } catch (e) {
    if (cycleBegun) {
      try {
        await cycleDb.execute('ROLLBACK');
      } catch (_) {}
    }
    if (capturesBegun) {
      try {
        await capturesDb.execute('ROLLBACK');
      } catch (_) {}
    }
    if (e is SyncSnapshotException) rethrow;
    throw SyncSnapshotException('写入同步数据失败：$e');
  }
}
