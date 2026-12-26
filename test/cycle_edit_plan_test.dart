import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/cycle_settings.dart';
import 'package:float/models/day_record.dart';
import 'package:float/models/period_episode.dart';
import 'package:float/services/cycle_edit_plan.dart';
import 'package:float/services/cycle_insights.dart';
import 'package:float/services/cycle_predictor.dart';

void main() {
  group('CycleEditPlan', () {
    test('新建经期默认铺开 5 天并可预览完整区间', () {
      final today = DateTime(2026, 6, 10);
      final episodes = CycleEditPlan.apply(
        episodes: const [],
        date: today,
        on: true,
        days: 5,
        typicalPeriodLength: 5,
        today: today,
      );
      expect(episodes, hasLength(1));
      expect(episodes.single.startDate, today);
      expect(episodes.single.endDate, DateTime(2026, 6, 14));

      final preview = CycleEditPlan.preview(
        episodes: const [],
        date: today,
        on: true,
        days: 5,
        typicalPeriodLength: 5,
        today: today,
      );
      expect(preview!.start, today);
      expect(preview.end, DateTime(2026, 6, 14));
      expect(preview.days, 5);
      expect(preview.isExtension, isFalse);
    });

    test('紧邻已有经期的第 6 天只延长 1 天，不重复铺开 5 天', () {
      final existing = [
        PeriodEpisode(
          startDate: DateTime(2026, 6, 10),
          endDate: DateTime(2026, 6, 14),
        ),
      ];
      final day6 = DateTime(2026, 6, 15);
      final episodes = CycleEditPlan.apply(
        episodes: existing,
        date: day6,
        on: true,
        days: 5,
        typicalPeriodLength: 5,
        today: day6,
      );
      expect(episodes, hasLength(1));
      expect(episodes.single.startDate, DateTime(2026, 6, 10));
      expect(episodes.single.periodLengthDays(day6), 6);

      final preview = CycleEditPlan.preview(
        episodes: existing,
        date: day6,
        on: true,
        days: 5,
        typicalPeriodLength: 5,
        today: day6,
      );
      expect(preview!.start, DateTime(2026, 6, 10));
      expect(preview.end, day6);
      expect(preview.days, 6);
      expect(preview.isExtension, isTrue);
    });

    test('区间结束日在今天之后时仍标记为经期中', () {
      final today = DateTime(2026, 6, 12);
      final prediction = CyclePredictor().predict(
        episodes: [
          PeriodEpisode(
            startDate: DateTime(2026, 6, 10),
            endDate: DateTime(2026, 6, 14),
          ),
        ],
        settings: const CycleSettings(),
        today: today,
      );
      expect(prediction.isCurrentlyMenstruating, isTrue);
    });
  });

  group('CycleInsights', () {
    test('进行中与未来计划不计入平均经期，周期统计使用同一批有效样本', () {
      final today = DateTime(2026, 4, 3);
      final episodes = [
        PeriodEpisode(
          startDate: DateTime(2026, 1, 1),
          endDate: DateTime(2026, 1, 5),
        ),
        PeriodEpisode(
          startDate: DateTime(2026, 1, 29),
          endDate: DateTime(2026, 2, 2),
        ),
        PeriodEpisode(
          startDate: DateTime(2026, 2, 26),
          endDate: DateTime(2026, 3, 2),
        ),
        PeriodEpisode(startDate: DateTime(2026, 4, 1)),
        PeriodEpisode(
          startDate: DateTime(2026, 5, 1),
          endDate: DateTime(2026, 5, 5),
        ),
      ];
      final insights = CycleInsights.compute(
        episodes: episodes,
        dayRecords: {
          '2026-03-01': const DayRecord(
            date: '2026-03-01',
            flow: FlowLevel.heavy,
            cramps: CrampLevel.moderate,
          ),
        },
        settings: const CycleSettings(),
        today: today,
      );

      expect(insights.completePeriods, hasLength(3));
      expect(insights.averagePeriod, 5);
      expect(insights.minPeriod, 5);
      expect(insights.maxPeriod, 5);
      expect(insights.cycles, hasLength(3));
      expect(insights.averageCycle, 30);
      expect(insights.minCycle, 28);
      expect(insights.maxCycle, 34);
      expect(insights.trend.length, 3);
      expect(insights.flowCounts[FlowLevel.heavy], 1);
      expect(insights.crampCounts[CrampLevel.moderate], 1);
      expect(insights.menstrualDay, 3);
    });

    test('排除疑似漏记的长间隔并报告数量', () {
      final insights = CycleInsights.compute(
        episodes: [
          PeriodEpisode(
            startDate: DateTime(2026, 1, 1),
            endDate: DateTime(2026, 1, 5),
          ),
          PeriodEpisode(
            startDate: DateTime(2026, 1, 29),
            endDate: DateTime(2026, 2, 2),
          ),
          PeriodEpisode(
            startDate: DateTime(2026, 3, 15),
            endDate: DateTime(2026, 3, 19),
          ),
        ],
        dayRecords: const {},
        settings: const CycleSettings(),
        today: DateTime(2026, 4, 1),
      );
      expect(insights.cycles, hasLength(1));
      expect(insights.cycles.single.days, 28);
      expect(insights.excludedLongGaps, 1);
      expect(insights.averageCycle, 28);
      expect(insights.trend.single.days, 28);
    });
  });
}
