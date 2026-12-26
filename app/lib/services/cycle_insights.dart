import '../models/cycle_settings.dart';
import '../models/day_record.dart';
import '../models/period_episode.dart';
import 'cycle_dates.dart';
import 'cycle_phase.dart';
import 'cycle_predictor.dart';

/// 周期统计的统一口径。
///
/// 周期样本与经期样本都只使用已结束且早于或等于今天的记录；进行中、未来计划
/// 以及疑似漏记的超长间隔不会混入平均值、范围或趋势图。
class CycleInsights {
  const CycleInsights({
    required this.cycles,
    required this.excludedLongGaps,
    required this.completePeriods,
    required this.flowCounts,
    required this.crampCounts,
    required this.phase,
    required this.menstrualDay,
  });

  final List<RobustCycle> cycles;
  final int excludedLongGaps;
  final List<PeriodEpisode> completePeriods;
  final Map<FlowLevel, int> flowCounts;
  final Map<CrampLevel, int> crampCounts;
  final CyclePhase phase;
  final int? menstrualDay;

  bool get hasAnyData =>
      cycles.isNotEmpty ||
      completePeriods.isNotEmpty ||
      flowCounts.isNotEmpty ||
      crampCounts.isNotEmpty;

  int? get averageCycle => cycles.isEmpty
      ? null
      : (cycles.fold<int>(0, (sum, c) => sum + c.days) / cycles.length).round();

  int? get minCycle {
    if (cycles.isEmpty) return null;
    return cycles.map((e) => e.days).reduce((a, b) => a < b ? a : b);
  }

  int? get maxCycle {
    if (cycles.isEmpty) return null;
    return cycles.map((e) => e.days).reduce((a, b) => a > b ? a : b);
  }

  List<RobustCycle> get trend =>
      cycles.length <= 6 ? cycles : cycles.sublist(cycles.length - 6);

  int? get averagePeriod {
    if (completePeriods.isEmpty) return null;
    final total = completePeriods.fold<int>(
      0,
      (sum, e) => sum + e.periodLengthDays(e.endDate!),
    );
    return (total / completePeriods.length).round();
  }

  int? get minPeriod {
    if (completePeriods.isEmpty) return null;
    return completePeriods
        .map((e) => e.periodLengthDays(e.endDate!))
        .reduce((a, b) => a < b ? a : b);
  }

  int? get maxPeriod {
    if (completePeriods.isEmpty) return null;
    return completePeriods
        .map((e) => e.periodLengthDays(e.endDate!))
        .reduce((a, b) => a > b ? a : b);
  }

  static CycleInsights compute({
    required List<PeriodEpisode> episodes,
    required Map<String, DayRecord> dayRecords,
    required CycleSettings settings,
    required DateTime today,
  }) {
    final t = CycleDates.dateOnly(today);
    final starts = <DateTime>[];
    final seen = <String>{};
    for (final episode in episodes) {
      final start = CycleDates.dateOnly(episode.startDate);
      if (!start.isAfter(t) && seen.add(CycleDates.dateKey(start))) {
        starts.add(start);
      }
    }
    starts.sort();
    final rawGapCount = starts.length < 2 ? 0 : starts.length - 1;
    final cycles = CyclePredictor.robustCycles(starts,
        typical: settings.typicalCycleLength);
    final complete = episodes
        .where((e) => e.endDate != null && !e.endDate!.isAfter(t))
        .where((e) => !CycleDates.dateOnly(e.endDate!)
            .isBefore(CycleDates.dateOnly(e.startDate)))
        .toList()
      ..sort((a, b) => a.startDate.compareTo(b.startDate));

    final flow = <FlowLevel, int>{};
    final cramps = <CrampLevel, int>{};
    for (final record in dayRecords.values) {
      if (record.flow != null) {
        flow[record.flow!] = (flow[record.flow!] ?? 0) + 1;
      }
      if (record.cramps != null) {
        cramps[record.cramps!] = (cramps[record.cramps!] ?? 0) + 1;
      }
    }

    final latestStart = starts.isEmpty ? null : starts.last;
    final cycleFallback = cycles.isEmpty
        ? settings.typicalCycleLength
        : (cycles.fold<int>(0, (sum, c) => sum + c.days) / cycles.length)
            .round();
    final periodFallback = complete.isEmpty
        ? settings.typicalPeriodLength
        : (complete.fold<int>(
                  0,
                  (sum, e) => sum + e.periodLengthDays(e.endDate!),
                ) /
                complete.length)
            .round();
    final phase = CyclePhaseResolver.resolve(
      lastStart: latestStart,
      averageCycleLength: cycleFallback,
      averagePeriodLength: periodFallback,
      today: t,
    );
    int? menstrualDay;
    for (final episode in episodes) {
      final start = CycleDates.dateOnly(episode.startDate);
      final end =
          episode.endDate == null ? t : CycleDates.dateOnly(episode.endDate!);
      if (!start.isAfter(t) && !end.isBefore(t)) {
        menstrualDay = CycleDates.daysBetween(start, t) + 1;
      }
    }

    return CycleInsights(
      cycles: cycles,
      excludedLongGaps: rawGapCount - cycles.length,
      completePeriods: complete,
      flowCounts: flow,
      crampCounts: cramps,
      phase: phase,
      menstrualDay: menstrualDay,
    );
  }
}
