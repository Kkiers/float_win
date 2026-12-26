import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/chat_highlight.dart';
import 'chat_markdown.dart';

class ChatScrollMarker {
  const ChatScrollMarker({
    required this.highlight,
    required this.messageIndex,
    required this.fraction,
  });

  final ChatHighlight highlight;
  final int messageIndex;

  /// 该高亮在整段对话内容中的纵向比例（0~1）。
  final double fraction;
}

/// 右侧超细全文滚动条：视觉轨道/滑块 2px，高亮色块 3×8px，触摸热区约 20px。
class ChatScrollRail extends StatelessWidget {
  const ChatScrollRail({
    super.key,
    required this.controller,
    required this.markers,
    required this.onSeekFraction,
    required this.onMarkerTap,
    required this.onMarkerLongPress,
  });

  final ScrollController controller;
  final List<ChatScrollMarker> markers;
  final ValueChanged<double> onSeekFraction;
  final ValueChanged<ChatScrollMarker> onMarkerTap;
  final ValueChanged<ChatScrollMarker> onMarkerLongPress;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        if (!controller.hasClients) return const SizedBox(width: 20);
        final position = controller.position;
        if (!position.hasContentDimensions || !position.hasViewportDimension) {
          return const SizedBox(width: 20);
        }
        final contentExtent =
            position.maxScrollExtent + position.viewportDimension;
        if (contentExtent <= position.viewportDimension + 4) {
          return const SizedBox(width: 20);
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final height = constraints.maxHeight;
            if (height <= 0) return const SizedBox(width: 20);
            final thumbHeight = math.max(
              18.0,
              height * position.viewportDimension / contentExtent,
            );
            final thumbTop = (height - thumbHeight) *
                (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0);
            return SizedBox(
              key: const ValueKey('chat-scroll-rail'),
              width: 20,
              height: height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  if (_markerAt(details.localPosition.dy, height) != null) {
                    return;
                  }
                  onSeekFraction(
                      (details.localPosition.dy / height).clamp(0.0, 1.0));
                },
                onVerticalDragStart: (details) => onSeekFraction(
                  (details.localPosition.dy / height).clamp(0.0, 1.0),
                ),
                onVerticalDragUpdate: (details) => onSeekFraction(
                  (details.localPosition.dy / height).clamp(0.0, 1.0),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 9,
                      top: 0,
                      bottom: 0,
                      width: 2,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFF5A5448).withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 9,
                      top: thumbTop,
                      width: 2,
                      height: thumbHeight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFF5A5448).withValues(alpha: 0.30),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    for (final marker in markers) _marker(marker, height),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _marker(ChatScrollMarker marker, double railHeight) {
    final top = (marker.fraction.clamp(0.0, 1.0) * railHeight - 7)
        .clamp(0.0, math.max(0.0, railHeight - 14))
        .toDouble();
    return Positioned(
      left: 0,
      top: top,
      width: 20,
      height: 14,
      child: GestureDetector(
        key: ValueKey(
          'chat-highlight-marker-${marker.highlight.id ?? marker.highlight.groupId}',
        ),
        behavior: HitTestBehavior.opaque,
        onTap: () => onMarkerTap(marker),
        onLongPress: () => onMarkerLongPress(marker),
        child: Center(
          child: Container(
            width: 3,
            height: 8,
            decoration: BoxDecoration(
              color: chatHighlightColor(marker.highlight.colorIndex),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: Colors.black.withValues(alpha: 0.08),
                width: 0.4,
              ),
            ),
          ),
        ),
      ),
    );
  }

  ChatScrollMarker? _markerAt(double dy, double railHeight) {
    for (final marker in markers) {
      final top = marker.fraction.clamp(0.0, 1.0) * railHeight;
      if ((dy - top).abs() <= 10) return marker;
    }
    return null;
  }
}
