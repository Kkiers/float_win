import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;

import '../services/text_entities.dart';
import '../theme/app_theme.dart';

/// 捕捉内容可能是从 AI 回复、网页或剪贴板复制来的 Markdown。
/// 详情页完整渲染，卡片预览保留粗体、标题、列表等轻量格式。
String markdownToPlainText(String source) {
  source = decodeHtmlEntities(source);
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parse(source);
  final buffer = StringBuffer();

  void writeNodes(List<md.Node> children) {
    for (final child in children) {
      if (child is md.Text) {
        buffer.write(child.text);
        continue;
      }
      if (child is! md.Element) continue;
      switch (child.tag) {
        case 'br':
          buffer.write('\n');
          break;
        case 'li':
          buffer.write('• ');
          writeNodes(child.children ?? const []);
          buffer.write('\n');
          break;
        case 'p':
        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
        case 'h5':
        case 'h6':
        case 'blockquote':
        case 'pre':
        case 'table':
          writeNodes(child.children ?? const []);
          buffer.write('\n\n');
          break;
        case 'tr':
          writeNodes(child.children ?? const []);
          buffer.write('\n');
          break;
        case 'td':
        case 'th':
          writeNodes(child.children ?? const []);
          buffer.write('  ');
          break;
        default:
          writeNodes(child.children ?? const []);
          break;
      }
    }
  }

  writeNodes(nodes);
  return buffer
      .toString()
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

/// 用于比较选择内容与某条消息是否等价；忽略 Markdown 标点和空白。
String comparableMarkdownText(String source) {
  return markdownToPlainText(source)
      .replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');
}

/// 把用户选中的可见文字映射回原始 Markdown。
///
/// 选区来自渲染后的文字，可能缺少 `**`、`##` 等标记，也可能把卡片标题一起选中。
/// 先匹配整段消息，再降级匹配段落/列表块，确保复制和「存为新想法」不会把格式洗掉。
String? markdownForSelection(
  String selection,
  Iterable<String> candidates, {
  Iterable<String> chromeLabels = const [],
}) {
  final selections = <String>[
    comparableMarkdownText(selection),
  ];
  final stripped = _stripLeadingChrome(selection, chromeLabels);
  if (stripped != selection) {
    final normalized = comparableMarkdownText(stripped);
    if (normalized.isNotEmpty && !selections.contains(normalized)) {
      selections.add(normalized);
    }
  }
  selections.removeWhere((value) => value.length < 3);
  if (selections.isEmpty) return null;

  final seen = <String>{};
  final rawCandidates = <String>[];
  for (final candidate in candidates) {
    final raw = candidate.trim();
    if (raw.isEmpty || !seen.add(raw)) continue;
    rawCandidates.add(raw);
  }
  if (rawCandidates.isEmpty) return null;

  for (final selected in selections) {
    for (final raw in rawCandidates.reversed) {
      if (selected == comparableMarkdownText(raw)) return raw;
    }

    // 跨多个段落/列表项选择时，必须返回覆盖整个选区的连续原文，
    // 不能因为选区“包含”其中某一段就只返回那一段。
    for (final raw in rawCandidates.reversed) {
      final paragraphMatch = _matchContiguousBlocks(
        selected,
        _markdownSlices(raw, byLine: false),
        raw,
      );
      if (paragraphMatch != null) return paragraphMatch;
      final lineMatch = _matchContiguousBlocks(
        selected,
        _markdownSlices(raw, byLine: true),
        raw,
      );
      if (lineMatch != null) return lineMatch;
    }
  }

  for (final selected in selections) {
    for (final raw in rawCandidates.reversed) {
      final plain = comparableMarkdownText(raw);
      if (plain.isEmpty) continue;
      if (plain.contains(selected) && selected.length >= plain.length * 0.92) {
        return raw;
      }
    }

    for (final raw in rawCandidates.reversed) {
      for (final block in [
        ..._markdownSlices(raw, byLine: false),
        ..._markdownSlices(raw, byLine: true),
      ]) {
        final plain = block.plain;
        if (plain.isEmpty || plain.length < 3) continue;
        if (plain.contains(selected) &&
            selected.length >= plain.length * 0.92) {
          return block.raw;
        }
      }
    }
  }

  // 整条消息被连同一行卡片标题一起选中时，允许忽略标题。
  for (final selected in selections) {
    for (final raw in rawCandidates.reversed) {
      final plain = comparableMarkdownText(raw);
      if (plain.isEmpty || !selected.contains(plain)) continue;
      final remainder = selected.replaceFirst(plain, '');
      // 重复的两条相同消息也会出现 remainder 非空；不要把它当成标题截掉。
      if (remainder.isEmpty) return raw;
      if (remainder == plain) continue;
      if (rawCandidates.length == 1) return raw;
      if (!_remainderHasOtherContent(remainder, rawCandidates, raw)) {
        return raw;
      }
    }
  }
  return null;
}

/// 去掉选区最前面、与卡片标题完全一致的整行文字。
String _stripLeadingChrome(
  String selection,
  Iterable<String> chromeLabels,
) {
  final trimmedSelection = selection.trimLeft();
  for (final label in chromeLabels) {
    final trimmedLabel = label.trim();
    if (trimmedLabel.isEmpty) continue;
    final pattern = RegExp(
      '^${RegExp.escape(trimmedLabel)}[ \\t]*(?:\\r?\\n)+',
    );
    if (pattern.hasMatch(trimmedSelection)) {
      return trimmedSelection.replaceFirst(pattern, '');
    }
  }
  return selection;
}

class _MarkdownSlice {
  const _MarkdownSlice({
    required this.raw,
    required this.plain,
    required this.start,
    required this.end,
  });

  final String raw;
  final String plain;
  final int start;
  final int end;
}

/// 按原始 Markdown 的段落或行切块，并保留每块在原文中的位置。
List<_MarkdownSlice> _markdownSlices(String raw, {required bool byLine}) {
  final slices = <_MarkdownSlice>[];

  void add(int start, int end) {
    if (end <= start) return;
    final piece = raw.substring(start, end);
    final trimmed = piece.trim();
    if (trimmed.isEmpty) return;
    final plain = comparableMarkdownText(trimmed);
    if (plain.isEmpty) return;
    final leading = piece.length - piece.trimLeft().length;
    final contentStart = start + leading;
    slices.add(_MarkdownSlice(
      raw: trimmed,
      plain: plain,
      start: contentStart,
      end: contentStart + trimmed.length,
    ));
  }

  if (byLine) {
    var start = 0;
    for (var i = 0; i < raw.length; i++) {
      if (raw[i] == '\n') {
        add(start, i);
        start = i + 1;
      }
    }
    add(start, raw.length);
    return slices;
  }

  final separator = RegExp(r'\r?\n[ \t]*\r?\n');
  var start = 0;
  for (final match in separator.allMatches(raw)) {
    add(start, match.start);
    start = match.end;
  }
  add(start, raw.length);
  return slices;
}

/// 寻找连续的若干块，其可见文字恰好等于整个选区，返回对应原始 Markdown。
String? _matchContiguousBlocks(
  String selected,
  List<_MarkdownSlice> blocks,
  String raw,
) {
  for (var i = 0; i < blocks.length; i++) {
    var combined = '';
    for (var j = i; j < blocks.length; j++) {
      combined += blocks[j].plain;
      if (combined.length > selected.length) break;
      if (combined == selected) {
        return raw.substring(blocks[i].start, blocks[j].end).trim();
      }
      if (!selected.startsWith(combined)) break;
    }
  }
  return null;
}

/// 判断余下文字是否还包含另一条消息的内容，避免跨消息选择时只返回其中一条。
bool _remainderHasOtherContent(
  String remainder,
  List<String> candidates,
  String matchedRaw,
) {
  if (remainder.isEmpty) return false;
  for (final candidate in candidates) {
    if (candidate == matchedRaw) continue;
    final plain = comparableMarkdownText(candidate);
    if (plain.isEmpty) continue;
    final minLength = plain.length < 2 ? plain.length : 2;
    if (_longestCommonSubstringLength(remainder, plain) >= minLength) {
      return true;
    }
  }
  return false;
}

int _longestCommonSubstringLength(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  var previous = List<int>.filled(b.length + 1, 0);
  var best = 0;
  for (var i = 1; i <= a.length; i++) {
    final current = List<int>.filled(b.length + 1, 0);
    for (var j = 1; j <= b.length; j++) {
      if (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1)) {
        current[j] = previous[j - 1] + 1;
        if (current[j] > best) best = current[j];
      }
    }
    previous = current;
  }
  return best;
}

class CaptureMarkdown extends StatelessWidget {
  const CaptureMarkdown(this.data, {super.key, this.fontSize = 15});

  final String data;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MarkdownBody(
      data: data,
      selectable: false,
      softLineBreak: true,
      styleSheet: captureMarkdownStyle(theme, fontSize: fontSize),
    );
  }
}

MarkdownStyleSheet captureMarkdownStyle(
  ThemeData theme, {
  double fontSize = 15,
}) {
  final base = MarkdownStyleSheet.fromTheme(theme);
  return base.copyWith(
    p: TextStyle(
      fontSize: fontSize,
      height: 1.58,
      color: AppTheme.cycleTextNavy,
    ),
    a: const TextStyle(
      color: AppTheme.cycleAccent,
      decoration: TextDecoration.underline,
    ),
    strong: const TextStyle(fontWeight: FontWeight.w700),
    em: const TextStyle(fontStyle: FontStyle.italic),
    code: const TextStyle(
      fontSize: 13.5,
      fontFamily: 'monospace',
      color: Color(0xFF4A4458),
      backgroundColor: Color(0xFFF1EFF5),
    ),
    codeblockDecoration: BoxDecoration(
      color: const Color(0xFFF6F5F1),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFFE7E4DE)),
    ),
    blockquote: TextStyle(
      fontSize: fontSize,
      height: 1.52,
      color: const Color(0xFF6B675F),
    ),
    blockquoteDecoration: BoxDecoration(
      color: const Color(0xFFF6F6F3),
      border:
          const Border(left: BorderSide(color: AppTheme.cycleAccent, width: 3)),
      borderRadius: BorderRadius.circular(6),
    ),
    h1: TextStyle(
      fontSize: fontSize + 6,
      height: 1.35,
      fontWeight: FontWeight.w700,
      color: AppTheme.cycleTextNavy,
    ),
    h2: TextStyle(
      fontSize: fontSize + 3,
      height: 1.4,
      fontWeight: FontWeight.w700,
      color: AppTheme.cycleTextNavy,
    ),
    h3: TextStyle(
      fontSize: fontSize + 1,
      height: 1.45,
      fontWeight: FontWeight.w700,
      color: AppTheme.cycleTextNavy,
    ),
    listBullet: TextStyle(fontSize: fontSize, color: AppTheme.cycleTextNavy),
    tableBorder: TableBorder.all(color: const Color(0xFFE7E4DE), width: 0.5),
    tableHead: const TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: AppTheme.cycleTextNavy,
    ),
    tableBody: const TextStyle(fontSize: 13, color: AppTheme.cycleTextNavy),
  );
}

class CaptureMarkdownPreview extends StatelessWidget {
  const CaptureMarkdownPreview(
    this.data, {
    super.key,
    required this.style,
    this.maxLines = 3,
  });

  final String data;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final plain = markdownToPlainText(data);
    return Semantics(
      label: plain,
      child: Text.rich(
        _previewSpan(data, style),
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
  }
}

TextSpan _previewSpan(String source, TextStyle base) {
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parse(source);
  final builder = _PreviewSpanBuilder(base);
  builder.writeBlocks(nodes);
  return TextSpan(style: base, children: builder.spans);
}

class _PreviewSpanBuilder {
  _PreviewSpanBuilder(this.base);

  final TextStyle base;
  final List<InlineSpan> spans = [];
  int _remaining = 420;

  void writeBlocks(List<md.Node> nodes) {
    for (final node in nodes) {
      if (_remaining <= 0) return;
      if (node is md.Text) {
        _text(node.text, base);
      } else if (node is md.Element) {
        switch (node.tag) {
          case 'p':
            _children(node.children ?? const [], base);
            _newline();
            break;
          case 'h1':
          case 'h2':
          case 'h3':
          case 'h4':
          case 'h5':
          case 'h6':
            final size = switch (node.tag) {
              'h1' => 19.0,
              'h2' => 17.0,
              'h3' => 15.5,
              _ => 14.5,
            };
            _children(
              node.children ?? const [],
              base.copyWith(fontSize: size, fontWeight: FontWeight.w700),
            );
            _newline();
            break;
          case 'ul':
          case 'ol':
            _children(node.children ?? const [], base);
            break;
          case 'li':
            _text('• ', base.copyWith(color: AppTheme.cycleAccent));
            _children(node.children ?? const [], base);
            _newline();
            break;
          case 'blockquote':
            _text('▍ ', base.copyWith(color: AppTheme.cycleAccent));
            _children(
              node.children ?? const [],
              base.copyWith(color: const Color(0xFF6B675F)),
            );
            _newline();
            break;
          case 'pre':
            _text(
              node.textContent,
              base.copyWith(fontFamily: 'monospace', fontSize: 12.5),
            );
            _newline();
            break;
          case 'table':
            _children(node.children ?? const [], base);
            break;
          case 'tr':
            _children(node.children ?? const [], base);
            _newline();
            break;
          case 'td':
          case 'th':
            _children(
              node.children ?? const [],
              node.tag == 'th'
                  ? base.copyWith(fontWeight: FontWeight.w700)
                  : base,
            );
            _text('  ', base);
            break;
          case 'br':
            _newline();
            break;
          default:
            _children(node.children ?? const [], base);
            break;
        }
      }
    }
  }

  void _children(List<md.Node> nodes, TextStyle style) {
    for (final node in nodes) {
      if (_remaining <= 0) return;
      if (node is md.Text) {
        _text(node.text, style);
        continue;
      }
      if (node is! md.Element) continue;
      switch (node.tag) {
        case 'strong':
          _children(
            node.children ?? const [],
            style.copyWith(fontWeight: FontWeight.w700),
          );
          break;
        case 'em':
          _children(
            node.children ?? const [],
            style.copyWith(fontStyle: FontStyle.italic),
          );
          break;
        case 'del':
          _children(
            node.children ?? const [],
            style.copyWith(decoration: TextDecoration.lineThrough),
          );
          break;
        case 'code':
          _text(
            node.textContent,
            style.copyWith(
              fontFamily: 'monospace',
              fontSize: (style.fontSize ?? 14) - 0.5,
              color: const Color(0xFF4A4458),
              backgroundColor: const Color(0xFFF1EFF5),
            ),
          );
          break;
        case 'a':
          _children(
            node.children ?? const [],
            style.copyWith(
              color: AppTheme.cycleAccent,
              decoration: TextDecoration.underline,
            ),
          );
          break;
        case 'img':
          final alt = node.attributes['alt']?.trim();
          if (alt != null && alt.isNotEmpty) _text('[图片] $alt', style);
          break;
        case 'br':
          _newline();
          break;
        default:
          _children(node.children ?? const [], style);
          break;
      }
    }
  }

  void _text(String text, TextStyle style) {
    if (text.isEmpty || _remaining <= 0) return;
    final clipped =
        text.length <= _remaining ? text : text.substring(0, _remaining);
    _remaining -= clipped.length;
    spans.add(TextSpan(text: clipped, style: style));
  }

  void _newline() {
    if (_remaining <= 0) return;
    _remaining--;
    spans.add(TextSpan(text: '\n', style: base));
  }
}
