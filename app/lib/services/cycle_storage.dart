import '../models/cycle_settings.dart';
import '../models/day_record.dart';
import '../models/period_episode.dart';
import 'analytics_service.dart';
import 'bridge.dart';

/// 月经周期模块的本地存储（独立 `cycle.db`，由 Electron 主进程持有）。
class CycleStorage {
  CycleStorage._();
  static final CycleStorage instance = CycleStorage._();

  // -------------------------------------------------------------------------
  // 经期事件
  // -------------------------------------------------------------------------

  Future<int> insertEpisode(PeriodEpisode episode) async {
    final m = episode.toMap()..remove('id');
    final r = await Bridge.dbRun(
      'INSERT INTO period_episodes (start_date, end_date) VALUES (?, ?)',
      [m['start_date'], m['end_date']],
    );
    final id = (r['lastId'] as num?)?.toInt() ?? 0;
    AnalyticsService.instance.trackEvent('cycle_episode_insert',
        properties: {'id': id, 'start_date': m['start_date']});
    return id;
  }

  Future<void> updateEpisode(PeriodEpisode episode) async {
    if (episode.id == null) return;
    final m = episode.toMap()..remove('id');
    await Bridge.dbRun(
      'UPDATE period_episodes SET start_date = ?, end_date = ? WHERE id = ?',
      [m['start_date'], m['end_date'], episode.id],
    );
    AnalyticsService.instance
        .trackEvent('cycle_episode_update', properties: {'id': episode.id});
  }

  Future<void> deleteEpisode(int id) async {
    await Bridge.dbRun('DELETE FROM period_episodes WHERE id = ?', [id]);
    AnalyticsService.instance
        .trackEvent('cycle_episode_delete', properties: {'id': id});
  }

  /// 用给定列表整体重写经期事件（清空后重插）。
  Future<void> saveEpisodes(List<PeriodEpisode> episodes) async {
    await Bridge.dbRun('DELETE FROM period_episodes', []);
    for (final e in episodes) {
      final m = e.toMap()..remove('id');
      await Bridge.dbRun(
        'INSERT INTO period_episodes (start_date, end_date) VALUES (?, ?)',
        [m['start_date'], m['end_date']],
      );
    }
    AnalyticsService.instance.trackEvent('cycle_episodes_rewritten',
        properties: {'count': episodes.length});
  }

  Future<List<PeriodEpisode>> getAllEpisodes() async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM period_episodes ORDER BY start_date ASC',
      [],
    );
    return rows.map(PeriodEpisode.fromMap).toList();
  }

  Future<PeriodEpisode?> getOpenEpisode() async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM period_episodes WHERE end_date IS NULL '
      'ORDER BY start_date DESC LIMIT 1',
      [],
    );
    if (rows.isEmpty) return null;
    return PeriodEpisode.fromMap(rows.first);
  }

  Future<PeriodEpisode?> getLastClosedEpisode() async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM period_episodes WHERE end_date IS NOT NULL '
      'ORDER BY start_date DESC LIMIT 1',
      [],
    );
    if (rows.isEmpty) return null;
    return PeriodEpisode.fromMap(rows.first);
  }

  // -------------------------------------------------------------------------
  // 按天记录
  // -------------------------------------------------------------------------

  Future<void> upsertDayRecord(DayRecord record) async {
    final m = record.toMap();
    await Bridge.dbRun(
      'INSERT OR REPLACE INTO day_records (date, flow, cramps, note) '
      'VALUES (?, ?, ?, ?)',
      [m['date'], m['flow'], m['cramps'], m['note']],
    );
    AnalyticsService.instance
        .trackEvent('cycle_day_record_upsert', properties: {'date': record.date});
  }

  Future<DayRecord?> getDayRecord(String date) async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM day_records WHERE date = ?',
      [date],
    );
    if (rows.isEmpty) return null;
    return DayRecord.fromMap(rows.first);
  }

  Future<List<DayRecord>> getAllDayRecords() async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM day_records ORDER BY date ASC',
      [],
    );
    return rows.map(DayRecord.fromMap).toList();
  }

  Future<List<DayRecord>> getDayRecordsBetween(String from, String to) async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM day_records WHERE date BETWEEN ? AND ? ORDER BY date ASC',
      [from, to],
    );
    return rows.map(DayRecord.fromMap).toList();
  }

  Future<void> deleteDayRecord(String date) async {
    await Bridge.dbRun('DELETE FROM day_records WHERE date = ?', [date]);
    AnalyticsService.instance
        .trackEvent('cycle_day_record_delete', properties: {'date': date});
  }

  // -------------------------------------------------------------------------
  // 设置
  // -------------------------------------------------------------------------

  Future<CycleSettings> getSettings() async {
    final rows = await Bridge.dbQuery(
      'SELECT * FROM cycle_settings LIMIT 1',
      [],
    );
    if (rows.isEmpty) return const CycleSettings();
    return CycleSettings.fromMap(rows.first);
  }

  Future<void> saveSettings(CycleSettings settings) async {
    final m = settings.toMap();
    await Bridge.dbRun(
      'INSERT OR REPLACE INTO cycle_settings '
      '(id, typical_cycle_length, typical_period_length, onboarded) '
      'VALUES (1, ?, ?, ?)',
      [m['typical_cycle_length'], m['typical_period_length'], m['onboarded']],
    );
    AnalyticsService.instance.trackEvent('cycle_settings_saved', properties: {
      'typical_cycle_length': settings.typicalCycleLength,
      'typical_period_length': settings.typicalPeriodLength,
    });
  }
}
