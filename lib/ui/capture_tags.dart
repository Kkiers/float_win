import 'package:flutter/material.dart';

import '../models/capture_tag.dart';
import '../theme/app_theme.dart';

Color tagColor(CaptureTag tag) => Color(tag.colorArgb);

/// 标签胶囊。未选中为中性灰，选中同时使用颜色、勾选和文字三重提示。
class CaptureTagChip extends StatelessWidget {
  const CaptureTagChip({
    super.key,
    required this.tag,
    this.selected = true,
    this.onTap,
    this.compact = false,
  });

  final CaptureTag tag;
  final bool selected;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = tagColor(tag);
    final foreground = selected ? color : const Color(0xFF77736D);
    final chip = Container(
      constraints: BoxConstraints(minHeight: compact ? 26 : 48),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 12,
        vertical: compact ? 3 : 11,
      ),
      decoration: BoxDecoration(
        color:
            selected ? color.withValues(alpha: 0.11) : const Color(0xFFF0EFEB),
        borderRadius: BorderRadius.circular(compact ? 8 : 14),
        border: Border.all(
          color: selected
              ? color.withValues(alpha: 0.45)
              : const Color(0xFFE1DFD9),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selected)
            Icon(Icons.check_rounded, size: compact ? 12 : 16, color: color)
          else
            Container(
              width: compact ? 5 : 7,
              height: compact ? 5 : 7,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFAAA59D),
              ),
            ),
          SizedBox(width: compact ? 4 : 6),
          Text(
            tag.name,
            style: TextStyle(
              fontSize: compact ? 10 : 13,
              height: 1.2,
              color: foreground,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return chip;
    return Semantics(
      button: true,
      selected: selected,
      label: '${tag.name}标签${selected ? '，已选择' : '，未选择'}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: chip,
      ),
    );
  }
}

/// 卡片上的紧凑标签行，最多展示三个，剩余用 +N 表示。
class CaptureTagBadges extends StatelessWidget {
  const CaptureTagBadges({super.key, required this.tags, this.max = 3});

  final List<CaptureTag> tags;
  final int max;

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty) return const SizedBox.shrink();
    final shown = tags.take(max).toList(growable: false);
    final extra = tags.length - shown.length;
    return Wrap(
      spacing: 5,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final tag in shown) CaptureTagChip(tag: tag, compact: true),
        if (extra > 0)
          Container(
            constraints: const BoxConstraints(minHeight: 26),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFFF0EFEB),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '+$extra',
              style: const TextStyle(
                fontSize: 10,
                color: Color(0xFF77736D),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}

class EmptyTagHint extends StatelessWidget {
  const EmptyTagHint({super.key, this.text = '未分类'});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.label_outline, size: 13, color: Color(0xFF9A968F)),
        const SizedBox(width: 4),
        Text(
          text,
          style: const TextStyle(fontSize: 11, color: Color(0xFF9A968F)),
        ),
      ],
    );
  }
}

/// 供筛选面板和标签管理复用的“新建标签”输入面板。
Future<String?> showNewTagDialog(BuildContext context) {
  var name = '';
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('新建标签'),
      content: TextField(
        autofocus: true,
        maxLength: 16,
        textInputAction: TextInputAction.done,
        onChanged: (value) => name = value,
        decoration: const InputDecoration(
          labelText: '标签名称',
          hintText: '例如：阅读、旅行、家人',
          helperText: '最多 16 个字符；重名会复用已有标签',
        ),
        onSubmitted: (value) {
          final text = value.trim();
          if (text.isNotEmpty) Navigator.of(ctx).pop(text);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppTheme.cycleAccent),
          onPressed: () {
            final text = name.trim();
            if (text.isNotEmpty) Navigator.of(ctx).pop(text);
          },
          child: const Text('创建'),
        ),
      ],
    ),
  );
}
