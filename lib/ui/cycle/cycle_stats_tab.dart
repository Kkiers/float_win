import 'package:flutter/material.dart';

import '../../models/cycle_settings.dart';
import '../../models/day_record.dart';
import '../../models/period_episode.dart';
import '../../services/cycle_dates.dart';
import '../../services/cycle_insights.dart';
import '../../services/cycle_phase.dart';
import '../../services/cycle_predictor.dart';
import '../../theme/app_theme.dart';

/// 健康概览：当前阶段、周期与经期样本、症状分布和最近趋势。
///
/// 所有统计共用同一批有效完整周期；预测和区间都明确标注为基于记录数据的估算。
class CycleStatsTab extends StatelessWidget {
  const CycleStatsTab({
    super.key,
    required this.episodes,
    required this.dayRecords,
    required this.prediction,
    required this.settings,
    required this.today,
  });

  final List<PeriodEpisode> episodes;
  final Map<String, DayRecord> dayRecords;
  final CyclePrediction prediction;
  final CycleSettings settings;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final insights = CycleInsights.compute(
      episodes: episodes,
      dayRecords: dayRecords,
      settings: settings,
      today: today,
    );
    if (episodes.isEmpty && dayRecords.isEmpty) return const _StatsEmpty();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _OverviewCard(
          prediction: prediction,
          insights: insights,
        ),
        if (insights.excludedLongGaps > 0) ...[
          const SizedBox(height: 10),
          _InfoBanner(
            icon: Icons.filter_alt_outlined,
            text: '已排除 ${insights.excludedLongGaps} 段较长间隔，避免疑似漏记影响平均值。',
          ),
        ],
        const SizedBox(height: 22),
        const _SectionTitle(title: '周期估计', subtitle: '基于相邻两次开始日'),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _StatCard(
                label: '平均周期',
                value: insights.averageCycle?.toString(),
                unit: '天',
                sample: '${insights.cycles.length} 个有效周期',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatCard(
                label: '周期波动',
                value: insights.minCycle == null
                    ? null
                    : '${insights.minCycle}–${insights.maxCycle}',
                unit: insights.minCycle == null ? '' : '天',
                sample: '最短至最长',
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        const _SectionTitle(title: '经期长度', subtitle: '仅统计已经结束的经期'),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _StatCard(
                label: '平均经期',
                value: insights.averagePeriod?.toString(),
                unit: '天',
                sample: '${insights.completePeriods.length} 次完整经期',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatCard(
                label: '经期范围',
                value: insights.minPeriod == null
                    ? null
                    : '${insights.minPeriod}–${insights.maxPeriod}',
                unit: insights.minPeriod == null ? '' : '天',
                sample: '进行中与未来计划不计入',
              ),
            ),
          ],
        ),
        if (insights.cycles.isEmpty) ...[
          const SizedBox(height: 12),
          const _InfoBanner(
            icon: Icons.info_outline_rounded,
            text: '至少需要两次完整的经期开始记录，才能计算周期与趋势。',
          ),
        ],
        const SizedBox(height: 24),
        const _SectionTitle(title: '最近 6 个有效周期', subtitle: '与上方平均值使用同一批样本'),
        const SizedBox(height: 10),
        _CycleTrendCard(cycles: insights.trend),
        const SizedBox(height: 24),
        const _SectionTitle(title: '症状记录分布', subtitle: '仅统计你主动记录的日期'),
        const SizedBox(height: 10),
        _DistributionCard(
          flowCounts: insights.flowCounts,
          crampCounts: insights.crampCounts,
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF4F1EC),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.shield_outlined, size: 17, color: Color(0xFF7D7871)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  '统计只依据你记录的数据，预测日期为估算。若记录长期不规律或身体不适，请咨询专业医疗人员。',
                  style: TextStyle(
                      fontSize: 12, height: 1.55, color: Color(0xFF7D7871)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatsEmpty extends StatelessWidget {
  const _StatsEmpty();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(30, 90, 30, 30),
      children: [
        Icon(Icons.insights_outlined,
            size: 58, color: AppTheme.cycleRose.withValues(alpha: 0.55)),
        const SizedBox(height: 16),
        const Center(
          child: Text(
            '还没有可统计的记录',
            style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTheme.cycleTextNavy),
          ),
        ),
        const SizedBox(height: 7),
        const Center(
          child: Text(
            '至少记录一次经期和结束日后，这里会开始形成你的周期概览。',
            textAlign: TextAlign.center,
            style:
                TextStyle(fontSize: 13, height: 1.6, color: Color(0xFF8A857D)),
          ),
        ),
      ],
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.prediction, required this.insights});

  final CyclePrediction prediction;
  final CycleInsights insights;

  @override
  Widget build(BuildContext context) {
    final phase = _phaseLabel(insights.phase);
    final current = prediction.isCurrentlyMenstruating;
    final headline = current && insights.menstrualDay != null
        ? '月经期 · 第 ${insights.menstrualDay} 天'
        : phase;
    final next = prediction.nextPeriodStart;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFF7F8), Color(0xFFFFFCF8)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFF2DDE1)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x0E6E4450), blurRadius: 20, offset: Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: (current ? AppTheme.cycleRose : AppTheme.cycleAccent)
                      .withValues(alpha: 0.11),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  current
                      ? Icons.water_drop_outlined
                      : Icons.auto_awesome_outlined,
                  size: 19,
                  color: current ? AppTheme.cycleRose : AppTheme.cycleAccent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  headline,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.cycleTextNavy,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(Icons.event_outlined,
                  size: 16, color: Color(0xFF8A6F78)),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  next == null
                      ? '记录更多数据后可估算下次日期'
                      : '下次预计 ${CycleDates.formatMonthDay(next)} · 估算',
                  style:
                      const TextStyle(fontSize: 13, color: Color(0xFF76505E)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _phaseLabel(CyclePhase phase) => switch (phase) {
        CyclePhase.menstrual => '月经期',
        CyclePhase.follicular => '卵泡期',
        CyclePhase.ovulation => '排卵期',
        CyclePhase.luteal => '黄体期',
        CyclePhase.unknown => '当前阶段待记录',
      };
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppTheme.cycleTextNavy,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            subtitle,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11, color: Color(0xFF9A968F)),
          ),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.unit,
    required this.sample,
  });

  final String label;
  final String? value;
  final String unit;
  final String sample;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 120),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEDEAE4)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x08000000), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: Color(0xFF8A857D)),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  value ?? '--',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 27,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.cycleTextNavy,
                  ),
                ),
              ),
              if (value != null && unit.isNotEmpty) ...[
                const SizedBox(width: 3),
                Text(
                  unit,
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xFF8A857D)),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Text(
            sample,
            style: const TextStyle(
                fontSize: 11, height: 1.35, color: Color(0xFFAAA59D)),
          ),
        ],
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F6FF),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFFE0E7F7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: AppTheme.cycleAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                  fontSize: 12, height: 1.5, color: Color(0xFF54627F)),
            ),
          ),
        ],
      ),
    );
  }
}

class _CycleTrendCard extends StatelessWidget {
  const _CycleTrendCard({required this.cycles});

  final List<RobustCycle> cycles;

  @override
  Widget build(BuildContext context) {
    if (cycles.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFEDEAE4)),
        ),
        child: const Text(
          '还没有足够的有效周期，暂时无法绘制趋势。',
          style: TextStyle(fontSize: 12, color: Color(0xFF8A857D)),
        ),
      );
    }
    final lengths = cycles.map((e) => e.days).toList(growable: false);
    final maxLen = lengths.reduce((a, b) => a > b ? a : b);
    final minLen = lengths.reduce((a, b) => a < b ? a : b);
    final span = (maxLen - minLen).clamp(1, 60);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEDEAE4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '平均 ${(lengths.fold<int>(0, (a, b) => a + b) / lengths.length).round()} 天',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.cycleTextNavy,
                ),
              ),
              const Spacer(),
              Text(
                '$minLen–$maxLen 天',
                style: const TextStyle(fontSize: 11, color: Color(0xFF8A857D)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 150,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < cycles.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            '${cycles[i].days}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.cycleTextNavy,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            height: 76 *
                                (cycles[i].days - minLen + span * 0.35) /
                                (span * 1.35),
                            constraints: const BoxConstraints(minHeight: 18),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Color(0xFFFFA0B2), AppTheme.cycleRose],
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                              ),
                              borderRadius: BorderRadius.vertical(
                                  top: Radius.circular(7)),
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            CycleDates.formatMonth(cycles[i].endStart),
                            style: const TextStyle(
                                fontSize: 10, color: Color(0xFF9A968F)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DistributionCard extends StatelessWidget {
  const _DistributionCard(
      {required this.flowCounts, required this.crampCounts});

  final Map<FlowLevel, int> flowCounts;
  final Map<CrampLevel, int> crampCounts;

  @override
  Widget build(BuildContext context) {
    if (flowCounts.isEmpty && crampCounts.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFEDEAE4)),
        ),
        child: const Text(
          '还没有经量或痛经记录，点日历里的日期即可补充。',
          style: TextStyle(fontSize: 12, color: Color(0xFF8A857D)),
        ),
      );
    }
    final flowTotal = flowCounts.values.fold<int>(0, (a, b) => a + b);
    final crampTotal = crampCounts.values.fold<int>(0, (a, b) => a + b);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEDEAE4)),
      ),
      child: Column(
        children: [
          _DistributionRow(
            title: '经量',
            total: flowTotal,
            segments: [
              (
                label: '少',
                count: flowCounts[FlowLevel.light] ?? 0,
                color: const Color(0xFFF4B6C1)
              ),
              (
                label: '中',
                count: flowCounts[FlowLevel.medium] ?? 0,
                color: const Color(0xFFEC8398)
              ),
              (
                label: '多',
                count: flowCounts[FlowLevel.heavy] ?? 0,
                color: AppTheme.cycleRose
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1),
          ),
          _DistributionRow(
            title: '痛经',
            total: crampTotal,
            segments: [
              (
                label: '轻微',
                count: crampCounts[CrampLevel.mild] ?? 0,
                color: const Color(0xFFCDB6F2)
              ),
              (
                label: '中等',
                count: crampCounts[CrampLevel.moderate] ?? 0,
                color: const Color(0xFF9C6ADE)
              ),
              (
                label: '严重',
                count: crampCounts[CrampLevel.severe] ?? 0,
                color: const Color(0xFF6E45A8)
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DistributionRow extends StatelessWidget {
  const _DistributionRow(
      {required this.title, required this.total, required this.segments});

  final String title;
  final int total;
  final List<({String label, int count, Color color})> segments;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              title,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.cycleTextNavy),
            ),
            const Spacer(),
            Text(
              total == 0 ? '暂无记录' : '$total 天有记录',
              style: const TextStyle(fontSize: 11, color: Color(0xFF8A857D)),
            ),
          ],
        ),
        const SizedBox(height: 9),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: Row(
            children: [
              for (final segment in segments)
                if (segment.count > 0)
                  Expanded(
                    flex: segment.count,
                    child: Container(height: 10, color: segment.color),
                  ),
              if (total == 0) const Expanded(child: SizedBox(height: 10)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 5,
          children: [
            for (final segment in segments)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                        color: segment.color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${segment.label} ${segment.count}',
                    style:
                        const TextStyle(fontSize: 11, color: Color(0xFF77736D)),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
