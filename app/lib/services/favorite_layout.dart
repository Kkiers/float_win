import 'dart:math';
import 'dart:ui';

import '../models/capture_item.dart';
import '../models/capture_tag.dart';
import '../models/favorite_graph.dart';

/// 收藏星图的初始布局：第一条居中，其余按标签形成环绕星团。
///
/// 布局只负责位置，不创建任何关系。组内越早收藏越靠内，时间成为可见脉络。
class FavoriteLayout {
  FavoriteLayout._();

  static const canvasSize = 2400.0;
  static const minimumNodeDistance = 240.0;
  static const minimumReadableScale = 0.62;
  static const layoutVersion = 2;
  static const _columnSpacing = 252.0;
  static const _rowSpacing = 248.0;
  static const _canvasMargin = 104.0;

  /// 画布坐标到视口坐标的平移与缩放。
  static FavoriteViewport viewportFor(
    Iterable<FavoriteNode> nodes,
    Size viewport, {
    double padding = 28,
    Offset? focus,
  }) {
    if (viewport.isEmpty) {
      return const FavoriteViewport(scale: 1, translation: Offset.zero);
    }
    final positions = nodes.map((node) => node.position).toList();
    if (positions.isEmpty) {
      return FavoriteViewport(
        scale: 1,
        translation: Offset(
          viewport.width / 2 - canvasSize / 2,
          viewport.height / 2 - canvasSize / 2,
        ),
      );
    }

    final minX = positions.map((p) => p.dx).reduce(min);
    final maxX = positions.map((p) => p.dx).reduce(max);
    final minY = positions.map((p) => p.dy).reduce(min);
    final maxY = positions.map((p) => p.dy).reduce(max);
    final contentWidth = max(1.0, maxX - minX + 172);
    final contentHeight = max(1.0, maxY - minY + 196);
    final availableWidth = max(1.0, viewport.width - padding * 2);
    final availableHeight = max(1.0, viewport.height - padding * 2);
    final fitScale = min(
      1.0,
      min(availableWidth / contentWidth, availableHeight / contentHeight),
    );
    // 不再为了“一次看全”把卡片缩到无法阅读。优先保证最近收藏可读，
    // 其余节点通过平移和双指缩放查看。
    final scale = max(minimumReadableScale, fitScale).clamp(0.0, 1.0);
    final center = focus ?? Offset((minX + maxX) / 2, (minY + maxY) / 2);
    return FavoriteViewport(
      scale: scale,
      translation: Offset(
        viewport.width / 2 - center.dx * scale,
        viewport.height / 2 - center.dy * scale,
      ),
    );
  }

  static Map<int, Offset> arrange(
    List<CaptureItem> favorites,
    List<CaptureTag> allTags,
  ) {
    final valid = favorites.where((e) => e.id != null).toList()
      ..sort((a, b) => (a.favoriteAt ?? a.capturedAt)
          .compareTo(b.favoriteAt ?? b.capturedAt));
    if (valid.isEmpty) return {};
    const center = Offset(canvasSize / 2, canvasSize / 2);
    final output = <int, Offset>{};
    output[valid.first.id!] = center;
    final rest = valid.skip(1).toList();
    if (rest.isEmpty) return output;

    final tagOrder = <int, int>{
      for (final tag in allTags) tag.id!: tag.sortOrder
    };
    final groups = <String, List<CaptureItem>>{};
    for (final item in rest) {
      final tagId = item.tags.isEmpty ? null : item.tags.first.id;
      final place =
          tagId == null || tagId == 0 ? 999999 : tagOrder[tagId] ?? 999999;
      final key = tagId == null ? 'unclassified' : '$place:$tagId';
      (groups[key] ??= []).add(item);
    }
    final entries = groups.entries.toList()
      ..sort((a, b) {
        final aKey =
            a.key == 'unclassified' ? '999999' : a.key.split(':').first;
        final bKey =
            b.key == 'unclassified' ? '999999' : b.key.split(':').first;
        return int.parse(aKey).compareTo(int.parse(bKey));
      });

    for (var g = 0; g < entries.length; g++) {
      final items = entries[g].value;
      const columns = 2;
      final rows = (items.length + columns - 1) ~/ columns;
      final groupCenter = _groupOffset(
        g,
        entries.length,
        clusterHalfHeight: rows <= 1 ? 0 : (rows - 1) * _rowSpacing / 2,
      );
      for (var i = 0; i < items.length; i++) {
        final row = i ~/ columns;
        final column = i % columns;
        final inRow = min(columns, items.length - row * columns);
        final stagger = row.isOdd ? 18.0 : 0.0;
        final local = Offset(
          (column - (inRow - 1) / 2) * _columnSpacing + stagger,
          (row - (rows - 1) / 2) * _rowSpacing,
        );
        output[items[i].id!] = center + groupCenter + local;
      }
    }
    return _separateOverlaps(
      output.map((id, position) => MapEntry(id, _clamp(position))),
    );
  }

  /// 环形分组在边缘可能偶然靠得过近。做一次确定性的排斥整理，
  /// 保证任何两张卡之间都有可读、可连线的空间。
  static Map<int, Offset> _separateOverlaps(Map<int, Offset> positions) {
    final result = Map<int, Offset>.of(positions);
    final ids = result.keys.toList();
    if (ids.length < 2) return result;
    const targetGap = minimumNodeDistance + 8;

    for (var pass = 0; pass < 28; pass++) {
      var moved = false;
      for (var i = 0; i < ids.length; i++) {
        for (var j = i + 1; j < ids.length; j++) {
          final a = result[ids[i]]!;
          final b = result[ids[j]]!;
          final delta = b - a;
          final distance = delta.distance;
          if (distance >= targetGap) continue;
          final direction = distance < 0.001
              ? Offset(
                  cos((i * 31 + j * 17) * 0.37), sin((i * 31 + j * 17) * 0.37))
              : delta / distance;
          final shift = (targetGap - distance) / 2 + 0.5;
          result[ids[i]] = _clamp(a - direction * shift);
          result[ids[j]] = _clamp(b + direction * shift);
          moved = true;
        }
      }
      if (!moved) break;
    }
    return result;
  }

  /// Existing builds saved overlapping coordinates. Detect them so the page can
  /// perform a one-time reflow without discarding links or user-created tags.
  static bool hasCrampedNodes(Iterable<FavoriteNode> nodes) {
    final positions = nodes.map((node) => node.position).toList();
    for (var i = 0; i < positions.length; i++) {
      for (var j = i + 1; j < positions.length; j++) {
        if ((positions[i] - positions[j]).distance < minimumNodeDistance) {
          return true;
        }
      }
    }
    return false;
  }

  /// 旧版布局只迁移一次。版本写入后，即使以后用户故意把节点摆得很近，
  /// 重新进入页面也不会再被自动整理覆盖。
  static bool needsInitialReflow({
    required int savedVersion,
    required Iterable<FavoriteNode> nodes,
  }) {
    return savedVersion < layoutVersion && hasCrampedNodes(nodes);
  }

  static Offset _groupOffset(
    int index,
    int count, {
    required double clusterHalfHeight,
  }) {
    if (count == 1) return Offset(0, clusterHalfHeight + 260);
    if (count == 2) {
      return Offset(index == 0 ? 410 : -410, 0);
    }
    final angle = (count == 3 ? -pi / 2 : -3 * pi / 4) + 2 * pi * index / count;
    final radius =
        count <= 4 ? 470.0 : 470.0 + (count - 4) * 170.0 + clusterHalfHeight;
    return Offset(cos(angle), sin(angle)) * radius;
  }

  /// 保留用户已摆放的位置，只给还没有坐标的节点找到不重叠的位置。
  static Map<int, Offset> placeMissing(
    FavoriteGraph graph,
    List<CaptureItem> favorites,
    List<CaptureTag> allTags,
  ) {
    final wanted = arrange(favorites, allTags);
    final result = <int, Offset>{};
    final occupied = <Offset>[];
    for (final entry in graph.nodes.entries) {
      if (entry.value.position != Offset.zero) {
        result[entry.key] = entry.value.position;
        occupied.add(entry.value.position);
      }
    }
    for (final entry in wanted.entries) {
      if (result.containsKey(entry.key)) continue;
      var position = entry.value;
      var attempt = 0;
      while (
          occupied.any((p) => (p - position).distance < minimumNodeDistance) &&
              attempt < 20) {
        attempt++;
        final angle = attempt * 0.9;
        position = _clamp(
            entry.value + Offset(cos(angle), sin(angle)) * (52.0 * attempt));
      }
      result[entry.key] = position;
      occupied.add(position);
    }
    return result;
  }

  static Offset _clamp(Offset value) => Offset(
        value.dx.clamp(_canvasMargin, canvasSize - _canvasMargin),
        value.dy.clamp(_canvasMargin, canvasSize - _canvasMargin),
      );
}

class FavoriteViewport {
  const FavoriteViewport({required this.scale, required this.translation});

  final double scale;
  final Offset translation;

  Offset project(Offset canvasPoint) => canvasPoint * scale + translation;
}
