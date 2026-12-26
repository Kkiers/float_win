import 'package:flutter/material.dart';

import '../models/capture_item.dart';
import '../models/favorite_graph.dart';

/// 取消收藏前展示将一并删除的星图关系，避免用户误删长期整理的连接。
Future<bool> confirmFavoriteRemoval({
  required BuildContext context,
  required CaptureItem item,
  required List<FavoriteLink> links,
  required List<CaptureItem> allItems,
}) async {
  final byId = <int, CaptureItem>{
    for (final capture in allItems)
      if (capture.id != null) capture.id!: capture,
  };
  String summary(int? id) {
    final content = byId[id]?.content.trim() ?? '已不可用的灵感';
    final singleLine = content.replaceAll(RegExp(r'\s+'), ' ');
    return singleLine.length <= 20
        ? singleLine
        : '${singleLine.substring(0, 20)}…';
  }

  final visible = links.take(4).toList(growable: false);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('取消收藏？'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('这条灵感连着 ${links.length} 条星图关系，会一并移除：'),
          const SizedBox(height: 10),
          for (final link in visible)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.subdirectory_arrow_right_rounded,
                    size: 15,
                    color: Color(0xFF8A857D),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      link.fromCaptureId == item.id
                          ? '→ ${summary(link.toCaptureId)}'
                          : '${summary(link.fromCaptureId)} → 这条',
                      style: const TextStyle(fontSize: 13, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          if (links.length > visible.length)
            Text(
              '还有 ${links.length - visible.length} 条未展开',
              style: const TextStyle(fontSize: 12, color: Color(0xFF8A857D)),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('保留'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('取消收藏'),
        ),
      ],
    ),
  );
  return ok == true;
}
