import 'package:flutter/material.dart';

import '../models/chat_highlight.dart';
import '../services/chat_highlight_text.dart';
import '../theme/app_theme.dart';

const chatHighlightColors = <Color>[
  Color(0xFFFFE58A),
  Color(0xFFB9E9C1),
  Color(0xFFFFC7DD),
  Color(0xFFBFD8FF),
];

const chatHighlightNames = <String>['黄色', '绿色', '粉色', '蓝色'];

Color chatHighlightColor(int index) =>
    chatHighlightColors[index.clamp(0, chatHighlightColors.length - 1)];

/// 对话消息的 Markdown 渲染器：保留常见 Markdown 格式，并在文字节点内部叠加荧光笔背景。
class ChatMarkdownBody extends StatefulWidget {
  const ChatMarkdownBody({
    super.key,
    required this.data,
    required this.highlights,
  });

  final String data;
  final List<ChatHighlight> highlights;

  @override
  State<ChatMarkdownBody> createState() => _ChatMarkdownBodyState();
}

class _ChatMarkdownBodyState extends State<ChatMarkdownBody> {
  ChatMarkdownDocument? _document;
  ChatMarkdownDocument get _doc =>
      _document ??= ChatMarkdownDocument.parse(widget.data);

  @override
  void didUpdateWidget(covariant ChatMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) _document = null;
  }

  @override
  Widget build(BuildContext context) {
    final blocks = _doc.blocks;
    if (blocks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < blocks.length; i++)
          Padding(
            padding: EdgeInsets.only(
              bottom: i == blocks.length - 1 ? 0 : _bottomSpacing(blocks[i]),
            ),
            child: _block(blocks[i]),
          ),
      ],
    );
  }

  double _bottomSpacing(ChatMarkdownBlock block) {
    if (block is ChatTextBlock && block.headingLevel > 0) return 5;
    if (block is ChatListBlock) return 2;
    return 7;
  }

  Widget _block(ChatMarkdownBlock block) {
    if (block is ChatRuleBlock) {
      return const Divider(height: 18, color: Color(0xFFE7E4DE));
    }
    if (block is ChatCodeBlock) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: const Color(0xFFF6F5F1),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE7E4DE)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            block.code,
            softWrap: false,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.5,
              fontFamily: 'monospace',
              color: Color(0xFF4A4458),
            ),
          ),
        ),
      );
    }
    if (block is ChatTableBlock) return _table(block);
    if (block is ChatListBlock) {
      return Padding(
        padding: EdgeInsets.only(left: block.depth * 14.0),
        child: Text.rich(
          TextSpan(
            style: _baseStyle,
            children: _spans(block.spans, _baseStyle),
          ),
        ),
      );
    }
    if (block is ChatTextBlock) {
      final base = _styleForTextBlock(block);
      final content = Text.rich(
        TextSpan(
          style: base,
          children: _spans(block.spans, base),
        ),
      );
      if (block.quote) {
        return Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 9, 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF6F6F3),
            border: const Border(
              left: BorderSide(color: AppTheme.cycleAccent, width: 3),
            ),
            borderRadius: BorderRadius.circular(7),
          ),
          child: content,
        );
      }
      if (block.headingLevel > 0) {
        return Padding(
          padding: EdgeInsets.only(top: block.headingLevel <= 2 ? 4 : 2),
          child: content,
        );
      }
      return content;
    }
    return const SizedBox.shrink();
  }

  Widget _table(ChatTableBlock block) {
    if (block.rows.isEmpty) return const SizedBox.shrink();
    return Table(
      border: TableBorder.all(color: const Color(0xFFE7E4DE), width: 0.6),
      defaultVerticalAlignment: TableCellVerticalAlignment.top,
      children: [
        for (final row in block.rows)
          TableRow(
            children: [
              for (final cell in row)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Text.rich(
                    TextSpan(
                      style: _baseStyle.copyWith(fontSize: 12.5),
                      children: _spans(
                        cell,
                        _baseStyle.copyWith(fontSize: 12.5),
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  TextStyle get _baseStyle => const TextStyle(
        fontSize: 14,
        height: 1.55,
        color: AppTheme.cycleTextNavy,
      );

  TextStyle _styleForTextBlock(ChatTextBlock block) {
    if (block.headingLevel == 1) {
      return _baseStyle.copyWith(fontSize: 18, fontWeight: FontWeight.w700);
    }
    if (block.headingLevel == 2) {
      return _baseStyle.copyWith(fontSize: 16.5, fontWeight: FontWeight.w700);
    }
    if (block.headingLevel >= 3) {
      return _baseStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w700);
    }
    if (block.quote) {
      return _baseStyle.copyWith(color: const Color(0xFF6B675F));
    }
    return _baseStyle;
  }

  List<InlineSpan> _spans(
    List<ChatInlineSpanData> spans,
    TextStyle base,
  ) {
    final out = <InlineSpan>[];
    for (final span in spans) {
      var cursor = span.start;
      for (final highlight in _sortedHighlights) {
        if (highlight.endOffset <= cursor ||
            highlight.startOffset >= span.end) {
          continue;
        }
        final highlightStart = highlight.startOffset.clamp(cursor, span.end);
        final highlightEnd = highlight.endOffset.clamp(cursor, span.end);
        if (highlightStart > cursor) {
          out.add(TextSpan(
            text: _doc.plainText.substring(cursor, highlightStart),
            style: _inlineStyle(span.style, base),
          ));
        }
        if (highlightEnd > highlightStart) {
          out.add(TextSpan(
            text: _doc.plainText.substring(highlightStart, highlightEnd),
            style: _inlineStyle(span.style, base).copyWith(
              backgroundColor: chatHighlightColor(highlight.colorIndex)
                  .withValues(alpha: 0.62),
            ),
          ));
        }
        cursor = highlightEnd;
      }
      if (cursor < span.end) {
        out.add(TextSpan(
          text: _doc.plainText.substring(cursor, span.end),
          style: _inlineStyle(span.style, base),
        ));
      }
    }
    return out;
  }

  List<ChatHighlight> get _sortedHighlights {
    final list = [...widget.highlights]
      ..sort((a, b) => a.startOffset.compareTo(b.startOffset));
    return list;
  }

  TextStyle _inlineStyle(ChatInlineStyle style, TextStyle base) {
    var result = base;
    if (style.bold) result = result.copyWith(fontWeight: FontWeight.w700);
    if (style.italic) result = result.copyWith(fontStyle: FontStyle.italic);
    if (style.strike) {
      result = result.copyWith(decoration: TextDecoration.lineThrough);
    }
    if (style.muted) {
      result = result.copyWith(color: const Color(0xFF9A968F));
    }
    if (style.link) {
      result = result.copyWith(
        color: AppTheme.cycleAccent,
        decoration: TextDecoration.underline,
      );
    }
    if (style.code) {
      result = result.copyWith(
        fontFamily: 'monospace',
        fontSize: (result.fontSize ?? 14) - 0.5,
        color: const Color(0xFF4A4458),
        backgroundColor: const Color(0xFFF1EFF5),
      );
    }
    return result;
  }
}

/// 用户消息的纯文本渲染，同样支持局部高亮。
class ChatUserText extends StatelessWidget {
  const ChatUserText({
    super.key,
    required this.text,
    required this.highlights,
  });

  final String text;
  final List<ChatHighlight> highlights;

  @override
  Widget build(BuildContext context) {
    const base = TextStyle(
      fontSize: 14,
      height: 1.55,
      color: AppTheme.cycleTextNavy,
    );
    final sorted = [...highlights]
      ..sort((a, b) => a.startOffset.compareTo(b.startOffset));
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final highlight in sorted) {
      final start = highlight.startOffset.clamp(cursor, text.length);
      final end = highlight.endOffset.clamp(cursor, text.length);
      if (start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, start), style: base));
      }
      if (end > start) {
        spans.add(TextSpan(
          text: text.substring(start, end),
          style: base.copyWith(
            backgroundColor: chatHighlightColor(highlight.colorIndex)
                .withValues(alpha: 0.62),
          ),
        ));
      }
      cursor = end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), style: base));
    }
    return Text.rich(TextSpan(style: base, children: spans));
  }
}
