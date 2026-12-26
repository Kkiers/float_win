import 'dart:async';
import 'dart:convert';

import '../models/capture_item.dart';
import '../models/capture_tag.dart';
import 'ai_settings.dart';
import 'capture_storage.dart';
import 'deepseek_service.dart';

/// 为灵感生成标签建议。
///
/// AI 只收到灵感正文与标签名，不接触周期或健康数据。无 Key、网络或解析失败时，
/// 使用本地规则兜底；用户手动选择的标签由存储层保护，永远不会被覆盖。
class TaggingService {
  TaggingService._();
  static final TaggingService instance = TaggingService._();

  static const batchSize = 20;
  bool _running = false;

  Future<void> tagPending() async {
    if (_running) return;
    _running = true;
    try {
      final tags = await CaptureStorage.instance.getAllTags();
      if (tags.isEmpty) return;
      var pending =
          await CaptureStorage.instance.getPendingTagging(limit: batchSize);
      while (pending.isNotEmpty) {
        final hasKey = await AiSettings.instance.hasKey();
        if (hasKey) {
          try {
            final prompt = buildPrompt(pending, tags);
            final response = await DeepSeekService.instance.chat(messages: [
              {
                'role': 'system',
                'content': '你是灵感分类助手。只输出严格 JSON，不要解释。',
              },
              {'role': 'user', 'content': prompt},
            ]);
            final parsed = parseAiResponse(
              response,
              allowedTags: tags,
              captureIds: pending.map((e) => e.id).whereType<int>().toSet(),
            );
            for (final item in pending) {
              final id = item.id;
              if (id == null) continue;
              final ids = parsed[id] ?? localClassify(item.content, tags);
              await CaptureStorage.instance.saveTaggingResult(
                id,
                ids,
                status: parsed.containsKey(id) ? 'ai' : 'local',
              );
            }
          } catch (_) {
            await _applyLocal(pending, tags);
          }
        } else {
          await _applyLocal(pending, tags);
        }
        pending =
            await CaptureStorage.instance.getPendingTagging(limit: batchSize);
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _applyLocal(
      List<CaptureItem> items, List<CaptureTag> tags) async {
    for (final item in items) {
      final id = item.id;
      if (id == null) continue;
      await CaptureStorage.instance.saveTaggingResult(
        id,
        localClassify(item.content, tags),
        status: 'local',
      );
    }
  }

  static String buildPrompt(List<CaptureItem> items, List<CaptureTag> tags) {
    final names = tags.map((e) => e.name).join('、');
    final lines = items
        .map((e) => '{id:${e.id},content:${jsonEncode(e.content)}}')
        .join('\n');
    return '从以下标签中选择：$names。每条灵感最多 3 个标签，只能使用给定名称。\n'
        '返回严格 JSON（标签名必须加双引号）：'
        '{"results":[{"id":1,"tags":["工作"]}]}。\n灵感：\n$lines';
  }

  static Map<int, List<int>> parseAiResponse(
    String raw, {
    required List<CaptureTag> allowedTags,
    required Set<int> captureIds,
  }) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) return const {};
    try {
      final decoded = jsonDecode(raw.substring(start, end + 1));
      if (decoded is! Map) return const {};
      final results = decoded['results'] ?? decoded['items'];
      if (results is! List) return const {};
      final byName = {for (final tag in allowedTags) tag.name: tag};
      final output = <int, List<int>>{};
      for (final entry in results) {
        if (entry is! Map) continue;
        final rawId = entry['id'];
        final id = rawId is int ? rawId : int.tryParse('$rawId');
        if (id == null || !captureIds.contains(id)) continue;
        final rawTags = entry['tags'];
        if (rawTags is! List) continue;
        final ids = <int>[];
        for (final name in rawTags) {
          final tag = byName[name.toString().trim()];
          final tagId = tag?.id;
          if (tagId != null && !ids.contains(tagId)) ids.add(tagId);
          if (ids.length == 3) break;
        }
        output[id] = ids;
      }
      return output;
    } catch (_) {
      return const {};
    }
  }

  static List<int> localClassify(String content, List<CaptureTag> tags) {
    final scores = <int, int>{};
    bool hit(CaptureTag tag, List<String> words) {
      final id = tag.id;
      if (id == null) return false;
      var matched = false;
      for (final word in words) {
        if (content.contains(word)) {
          scores[id] = (scores[id] ?? 0) + 1;
          matched = true;
        }
      }
      return matched;
    }

    CaptureTag? find(String key) {
      for (final tag in tags) {
        if (tag.key == key) return tag;
      }
      return null;
    }

    final work = find('work');
    final business = find('business');
    final longTerm = find('long_term');
    final other = find('other');
    if (work != null) {
      hit(work, const [
        '工作',
        '项目',
        '会议',
        '老板',
        '同事',
        '汇报',
        '加班',
        '简历',
        '面试',
        '公司',
        '产品',
        '需求',
        '职场'
      ]);
    }
    if (business != null) {
      hit(business, const [
        '生意',
        '订单',
        '营收',
        '客单',
        '定价',
        '利润',
        '供应',
        '电商',
        '品牌',
        '渠道',
        '销售',
        '店铺',
        '商业',
        '成本'
      ]);
    }
    if (longTerm != null) {
      hit(longTerm, const [
        '长期',
        '规划',
        '三年',
        '五年',
        '未来',
        '目标',
        '愿景',
        '学习',
        '成长',
        '习惯',
        '健康',
        '投资',
        '存款',
        '买房',
        '旅行',
        '计划'
      ]);
    }
    for (final tag in tags.where((e) => !e.isBuiltin)) {
      hit(tag, [tag.name]);
    }
    final sorted = scores.entries.toList()
      ..sort((a, b) {
        final byScore = b.value.compareTo(a.value);
        if (byScore != 0) return byScore;
        return a.key.compareTo(b.key);
      });
    final ids = sorted.take(3).map((e) => e.key).toList();
    if (ids.isEmpty && other?.id != null) return [other!.id!];
    return ids;
  }
}
