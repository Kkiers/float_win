import '../models/capture_item.dart';
import '../models/capture_tag.dart';

class CaptureTagGroup {
  CaptureTagGroup(this.tag);

  final CaptureTag? tag;
  final List<CaptureItem> items = [];

  String get label => tag?.name ?? '未分类';
}

/// 灵感筛选的纯逻辑：默认日期倒序，多标签命中任一，分组时每条只出现一次。
class CaptureFilter {
  CaptureFilter._();

  static List<CaptureItem> filter(
    List<CaptureItem> items, {
    required Set<int> tagIds,
    required bool includeUnclassified,
  }) {
    if (tagIds.isEmpty && !includeUnclassified) return items;
    return items.where((item) {
      if (item.tags.isEmpty && includeUnclassified) return true;
      return item.tags.any((tag) => tag.id != null && tagIds.contains(tag.id));
    }).toList(growable: false);
  }

  static List<CaptureTagGroup> groupByTag(
    List<CaptureItem> items, {
    required List<CaptureTag> allTags,
    required Set<int> tagIds,
    required bool includeUnclassified,
  }) {
    final selected = allTags
        .where((tag) => tag.id != null && tagIds.contains(tag.id))
        .toList(growable: false);
    final groups = <CaptureTagGroup>[
      for (final tag in selected) CaptureTagGroup(tag),
      if (includeUnclassified) CaptureTagGroup(null),
    ];
    if (groups.isEmpty) return const [];
    for (final item in items) {
      CaptureTagGroup? target;
      for (final tag in selected) {
        if (item.tags.any((e) => e.id == tag.id)) {
          target = groups.firstWhere((group) => group.tag?.id == tag.id);
          break;
        }
      }
      target ??= includeUnclassified && item.tags.isEmpty
          ? groups.firstWhere((group) => group.tag == null)
          : null;
      target?.items.add(item);
    }
    return groups
        .where((group) => group.items.isNotEmpty)
        .toList(growable: false);
  }
}
