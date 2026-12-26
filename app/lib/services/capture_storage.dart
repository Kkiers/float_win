import '../models/capture_append.dart';
import '../models/capture_item.dart';
import 'analytics_service.dart';
import 'bridge.dart';

class CaptureStorage {
  CaptureStorage._();
  static final CaptureStorage instance = CaptureStorage._();
  static const _tag = 'CaptureStorage';

  Future<int> insert(CaptureItem item) async {
    final m = item.toMap()..remove('id');
    final r = await Bridge.dbRun(
      'INSERT INTO captures (content, reaction, source_hint, captured_at) '
      'VALUES (?, ?, ?, ?)',
      [m['content'], m['reaction'], m['source_hint'], m['captured_at']],
    );
    final id = (r['lastId'] as num?)?.toInt() ?? 0;
    AnalyticsService.instance.trackEvent('db_insert', properties: {
      'id': id,
      'content_length': item.content.length,
      'has_reaction': item.reaction != null,
    });
    return id;
  }

  Future<List<CaptureItem>> getAll() async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM captures ORDER BY captured_at DESC',
      [],
    );
    AnalyticsService.instance
        .debug(_tag, '查询全部', properties: {'count': rows.length});
    return rows.map(CaptureItem.fromMap).toList();
  }

  Future<List<CaptureItem>> search(String query) async {
    final like = '%$query%';
    final rows = await Bridge.dbQuery(
      'SELECT * FROM captures WHERE content LIKE ? OR source_hint LIKE ? '
      'ORDER BY captured_at DESC',
      [like, like],
    );
    AnalyticsService.instance
        .debug(_tag, '搜索', properties: {'query': query, 'count': rows.length});
    return rows.map(CaptureItem.fromMap).toList();
  }

  Future<CaptureItem?> getById(int id) async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM captures WHERE id = ? LIMIT 1',
      [id],
    );
    if (rows.isEmpty) return null;
    return CaptureItem.fromMap(rows.first);
  }

  /// 把一段文字作为「追加块」存到某条想法下方（独立小卡片，不拼进正文）。
  Future<void> appendBlock(int captureId, String content) async {
    await Bridge.dbRun(
      'INSERT INTO capture_appends (capture_id, content, created_at) '
      'VALUES (?, ?, ?)',
      [captureId, content, DateTime.now().millisecondsSinceEpoch],
    );
    AnalyticsService.instance
        .trackEvent('db_append', properties: {'id': captureId});
  }

  /// 某条想法的全部追加块（旧→新）。
  Future<List<CaptureAppend>> getAppends(int captureId) async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM capture_appends WHERE capture_id = ? ORDER BY created_at ASC',
      [captureId],
    );
    return rows.map(CaptureAppend.fromMap).toList();
  }

  /// 编辑想法正文（覆盖内容）。
  Future<void> updateContent(int id, String content) async {
    await Bridge.dbRun(
      'UPDATE captures SET content = ? WHERE id = ?',
      [content, id],
    );
    AnalyticsService.instance.trackEvent('db_edit', properties: {'id': id});
  }

  Future<void> delete(int id) async {
    await Bridge.dbRun(
      'DELETE FROM capture_appends WHERE capture_id = ?',
      [id],
    );
    await Bridge.dbRun('DELETE FROM captures WHERE id = ?', [id]);
    AnalyticsService.instance.trackEvent('db_delete', properties: {'id': id});
  }

  Future<int> count() async {
    final rows = await Bridge.dbQuery(
      'SELECT COUNT(*) AS c FROM captures',
      [],
    );
    final c = (rows.isEmpty ? 0 : (rows.first['c'] as num?)?.toInt()) ?? 0;
    AnalyticsService.instance.debug(_tag, '计数', properties: {'count': c});
    return c;
  }
}
