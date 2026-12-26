import '../models/period_episode.dart';
import 'cycle_dates.dart';
import 'cycle_episode_editor.dart';

/// 一段经期的保存预览。
class CyclePeriodPreview {
  const CyclePeriodPreview({
    required this.start,
    required this.end,
    required this.isExtension,
  });

  final DateTime start;
  final DateTime end;
  final bool isExtension;

  int get days => CycleDates.daysBetween(start, end) + 1;
}

/// 把「某天有月经」翻译成可预览、可复现的经期编辑计划。
///
/// 规则只有三条：
/// - 新建经期：从所选日铺开典型经期天数。
/// - 紧邻已有经期：只接续所选这一天，不重复铺开。
/// - 已在经期内调整天数：从该段开始日重算结束日。
class CycleEditPlan {
  CycleEditPlan._();

  static const minDays = 1;
  static const maxDays = 14;

  static CyclePeriodPreview? preview({
    required List<PeriodEpisode> episodes,
    required DateTime date,
    required bool on,
    required int days,
    required int typicalPeriodLength,
    required DateTime today,
  }) {
    if (!on) return null;
    final d = CycleDates.dateOnly(date);
    final clampedDays = days.clamp(minDays, maxDays);
    final containing = _containing(episodes, d, today: today);
    if (containing != null) {
      final start = CycleDates.dateOnly(containing.startDate);
      return CyclePeriodPreview(
        start: start,
        end: CycleDates.addDays(start, clampedDays - 1),
        isExtension: true,
      );
    }
    final adjacent = _adjacent(episodes, d, today: today);
    if (adjacent != null) {
      final start = adjacent.start.isBefore(d) ? adjacent.start : d;
      final end = adjacent.end.isAfter(d) ? adjacent.end : d;
      return CyclePeriodPreview(start: start, end: end, isExtension: true);
    }
    return CyclePeriodPreview(
      start: d,
      end: CycleDates.addDays(d, clampedDays - 1),
      isExtension: false,
    );
  }

  static List<PeriodEpisode> apply({
    required List<PeriodEpisode> episodes,
    required DateTime date,
    required bool on,
    required int days,
    required int typicalPeriodLength,
    required DateTime today,
  }) {
    final d = CycleDates.dateOnly(date);
    if (!on) {
      return CycleEpisodeEditor.setPeriodDay(episodes, d, false, today: today);
    }
    final containing = _containing(episodes, d, today: today);
    if (containing != null) {
      final clampedDays = days.clamp(minDays, maxDays);
      final start = CycleDates.dateOnly(containing.startDate);
      final end = CycleDates.addDays(start, clampedDays - 1);
      return [
        for (final episode in episodes)
          if (episode.startDate == containing.startDate)
            PeriodEpisode(id: episode.id, startDate: start, endDate: end)
          else
            episode,
      ];
    }
    if (_adjacent(episodes, d, today: today) != null) {
      return CycleEpisodeEditor.setPeriodDay(episodes, d, true, today: today);
    }
    final clampedDays = days.clamp(minDays, maxDays);
    return CycleEpisodeEditor.setPeriodRange(
      episodes,
      d,
      CycleDates.addDays(d, clampedDays - 1),
      true,
      today: today,
    );
  }

  static bool isAdjacentExtension(
    List<PeriodEpisode> episodes,
    DateTime date, {
    required DateTime today,
  }) {
    final d = CycleDates.dateOnly(date);
    return _containing(episodes, d, today: today) == null &&
        _adjacent(episodes, d, today: today) != null;
  }

  static PeriodEpisode? _containing(
    List<PeriodEpisode> episodes,
    DateTime date, {
    required DateTime today,
  }) {
    for (final episode in episodes) {
      final start = CycleDates.dateOnly(episode.startDate);
      final end = CycleDates.dateOnly(episode.endDate ?? today);
      if (!date.isBefore(start) && !date.isAfter(end)) return episode;
    }
    return null;
  }

  static ({DateTime start, DateTime end})? _adjacent(
    List<PeriodEpisode> episodes,
    DateTime date, {
    required DateTime today,
  }) {
    DateTime? start;
    DateTime? end;
    for (final episode in episodes) {
      final s = CycleDates.dateOnly(episode.startDate);
      final e = CycleDates.dateOnly(episode.endDate ?? today);
      if (CycleDates.daysBetween(e, date) == 1) {
        start = start == null || s.isBefore(start) ? s : start;
        end = end == null || e.isAfter(end) ? e : end;
      }
      if (CycleDates.daysBetween(date, s) == 1) {
        start = start == null || date.isBefore(start) ? date : start;
        end = end == null || e.isAfter(end) ? e : end;
      }
    }
    if (start == null || end == null) return null;
    return (start: start, end: end);
  }
}
