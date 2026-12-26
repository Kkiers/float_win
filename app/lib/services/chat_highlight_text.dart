import 'dart:ui' show TextRange;

import 'package:markdown/markdown.dart' as md;

/// 一段可见文字在 Markdown 内联节点中的位置与样式。
class ChatInlineSpanData {
  const ChatInlineSpanData({
    required this.start,
    required this.end,
    required this.style,
    required this.highlightable,
  });

  final int start;
  final int end;
  final ChatInlineStyle style;
  final bool highlightable;
}

class ChatInlineStyle {
  const ChatInlineStyle({
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.link = false,
    this.strike = false,
    this.muted = false,
  });

  final bool bold;
  final bool italic;
  final bool code;
  final bool link;
  final bool strike;
  final bool muted;

  static const normal = ChatInlineStyle();

  ChatInlineStyle copyWith({
    bool? bold,
    bool? italic,
    bool? code,
    bool? link,
    bool? strike,
    bool? muted,
  }) {
    return ChatInlineStyle(
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      code: code ?? this.code,
      link: link ?? this.link,
      strike: strike ?? this.strike,
      muted: muted ?? this.muted,
    );
  }
}

sealed class ChatMarkdownBlock {
  const ChatMarkdownBlock({required this.start, required this.end});

  final int start;
  final int end;
}

class ChatTextBlock extends ChatMarkdownBlock {
  const ChatTextBlock({
    required super.start,
    required super.end,
    required this.spans,
    this.headingLevel = 0,
    this.quote = false,
  });

  final List<ChatInlineSpanData> spans;
  final int headingLevel;
  final bool quote;
}

class ChatListBlock extends ChatMarkdownBlock {
  const ChatListBlock({
    required super.start,
    required super.end,
    required this.spans,
    required this.depth,
  });

  final List<ChatInlineSpanData> spans;
  final int depth;
}

class ChatCodeBlock extends ChatMarkdownBlock {
  const ChatCodeBlock({
    required super.start,
    required super.end,
    required this.code,
  });

  final String code;
}

class ChatTableBlock extends ChatMarkdownBlock {
  const ChatTableBlock({
    required super.start,
    required super.end,
    required this.rows,
  });

  final List<List<List<ChatInlineSpanData>>> rows;
}

class ChatRuleBlock extends ChatMarkdownBlock {
  const ChatRuleBlock({required super.start, required super.end});
}

/// 一条消息的可见文本地图：保存全部文本、Markdown 块和不可高亮区域。
class ChatMarkdownDocument {
  ChatMarkdownDocument._({
    required this.plainText,
    required this.blocks,
    required this.nonHighlightableRanges,
  });

  final String plainText;
  final List<ChatMarkdownBlock> blocks;
  final List<TextRange> nonHighlightableRanges;

  static ChatMarkdownDocument parse(String source) {
    return _ChatMarkdownBuilder().build(source);
  }

  /// 用户消息按纯文本显示，不需要解析 Markdown。
  static ChatMarkdownDocument plainTextDocument(String source) {
    return ChatMarkdownDocument._(
      plainText: source,
      blocks: [
        ChatTextBlock(
          start: 0,
          end: source.length,
          spans: [
            ChatInlineSpanData(
              start: 0,
              end: source.length,
              style: ChatInlineStyle.normal,
              highlightable: true,
            ),
          ],
        ),
      ],
      nonHighlightableRanges: const [],
    );
  }

  bool isHighlightable(TextRange range) {
    if (range.start < 0 || range.end > plainText.length || range.isCollapsed) {
      return false;
    }
    for (final forbidden in nonHighlightableRanges) {
      if (range.start < forbidden.end && range.end > forbidden.start) {
        return false;
      }
    }
    return true;
  }

  String textFor(TextRange range) =>
      plainText.substring(range.start, range.end);

  /// 把渲染后的选区定位回可见文本偏移；[anchorFraction] 用于重复短语消歧。
  TextRange? locate(String selection, {double? anchorFraction}) {
    final needle = _normalize(selection);
    if (needle.isEmpty) return null;

    final normalized = StringBuffer();
    final backMap = <int>[];
    for (var i = 0; i < plainText.length; i++) {
      final char = plainText[i];
      if (_isWhitespace(char)) continue;
      normalized.write(char);
      backMap.add(i);
    }
    final haystack = normalized.toString();
    if (haystack.isEmpty || needle.length > haystack.length) return null;

    final matches = <int>[];
    var from = 0;
    while (from <= haystack.length - needle.length) {
      final index = haystack.indexOf(needle, from);
      if (index < 0) break;
      matches.add(index);
      from = index + 1;
    }
    if (matches.isEmpty) return null;

    var chosen = matches.first;
    if (matches.length > 1 && anchorFraction != null) {
      final target = anchorFraction.clamp(0.0, 1.0) * haystack.length;
      var bestDistance = double.infinity;
      for (final match in matches) {
        final distance = (match - target).abs().toDouble();
        if (distance < bestDistance) {
          bestDistance = distance;
          chosen = match;
        }
      }
    }

    var start = backMap[chosen];
    var end = backMap[chosen + needle.length - 1] + 1;
    while (start < end && _isWhitespace(plainText[start])) {
      start++;
    }
    while (end > start && _isWhitespace(plainText[end - 1])) {
      end--;
    }
    if (start >= end) return null;
    return TextRange(start: start, end: end);
  }

  /// 把跨段、跨行或跨代码区域的选区拆成多个可独立渲染的同组片段。
  List<TextRange> splitRange(TextRange range) {
    final result = <TextRange>[];
    var segmentStart = -1;

    void flush(int endExclusive) {
      if (segmentStart < 0) return;
      var start = segmentStart;
      var end = endExclusive;
      while (start < end && _isWhitespace(plainText[start])) {
        start++;
      }
      while (end > start && _isWhitespace(plainText[end - 1])) {
        end--;
      }
      if (start < end && isHighlightable(TextRange(start: start, end: end))) {
        result.add(TextRange(start: start, end: end));
      }
      segmentStart = -1;
    }

    for (var i = range.start; i < range.end; i++) {
      final char = plainText[i];
      final blocked = char == '\n' || char == '\r' || _isForbiddenAt(i);
      if (blocked) {
        flush(i);
      } else if (segmentStart < 0) {
        segmentStart = i;
      }
    }
    flush(range.end);
    return result;
  }

  bool _isForbiddenAt(int index) {
    for (final forbidden in nonHighlightableRanges) {
      if (index >= forbidden.start && index < forbidden.end) return true;
    }
    return false;
  }

  static bool _isWhitespace(String char) =>
      char.trim().isEmpty || char == '\n' || char == '\r' || char == '\t';

  static String _normalize(String value) {
    final buffer = StringBuffer();
    for (var i = 0; i < value.length; i++) {
      final char = value[i];
      if (!_isWhitespace(char)) buffer.write(char);
    }
    return buffer.toString();
  }
}

class _ChatMarkdownBuilder {
  final StringBuffer _text = StringBuffer();
  final List<ChatMarkdownBlock> _blocks = [];
  final List<TextRange> _forbidden = [];

  int get _position => _text.length;

  ChatMarkdownDocument build(String source) {
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parse(source);
    for (final node in nodes) {
      _block(node);
    }
    return ChatMarkdownDocument._(
      plainText: _text.toString(),
      blocks: _blocks,
      nonHighlightableRanges: _forbidden,
    );
  }

  void _block(md.Node node) {
    if (node is md.Text) {
      if (node.text.isEmpty) return;
      _paragraph([node]);
      return;
    }
    if (node is! md.Element) return;

    switch (node.tag) {
      case 'p':
        _paragraph(node.children ?? const []);
        break;
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        _paragraph(
          node.children ?? const [],
          headingLevel: int.parse(node.tag.substring(1)),
        );
        break;
      case 'ul':
      case 'ol':
        _list(node, depth: 0);
        break;
      case 'blockquote':
        for (final child in node.children ?? const <md.Node>[]) {
          if (child is md.Element && child.tag == 'p') {
            _paragraph(child.children ?? const [], quote: true);
          } else if (child is md.Element &&
              (child.tag == 'ul' || child.tag == 'ol')) {
            _list(child, depth: 0, quote: true);
          } else {
            _block(child);
          }
        }
        break;
      case 'pre':
        _code(node.textContent);
        break;
      case 'table':
        _table(node);
        break;
      case 'hr':
        final start = _position;
        _blocks.add(ChatRuleBlock(start: start, end: start));
        break;
      default:
        _paragraph([node]);
    }
  }

  void _paragraph(
    List<md.Node> nodes, {
    int headingLevel = 0,
    bool quote = false,
  }) {
    final start = _position;
    final spans = <ChatInlineSpanData>[];
    for (final node in nodes) {
      _inlineNode(node, ChatInlineStyle.normal, true, spans);
    }
    final end = _position;
    if (end > start) {
      _blocks.add(ChatTextBlock(
        start: start,
        end: end,
        spans: spans,
        headingLevel: headingLevel,
        quote: quote,
      ));
    }
    _lineBreak();
  }

  void _list(md.Element list, {required int depth, bool quote = false}) {
    var index = 1;
    for (final child in list.children ?? const <md.Node>[]) {
      if (child is! md.Element || child.tag != 'li') continue;
      final start = _position;
      final spans = <ChatInlineSpanData>[];
      final bullet = list.tag == 'ol' ? '${index++}. ' : '• ';
      _append(
        bullet,
        const ChatInlineStyle(muted: true),
        false,
        spans,
      );
      final nested = <md.Element>[];
      for (final item in child.children ?? const <md.Node>[]) {
        if (item is md.Element && (item.tag == 'ul' || item.tag == 'ol')) {
          nested.add(item);
        } else {
          _inlineNode(item, ChatInlineStyle.normal, true, spans);
        }
      }
      final end = _position;
      if (end > start) {
        _blocks.add(ChatListBlock(
          start: start,
          end: end,
          spans: spans,
          depth: depth,
        ));
      }
      _lineBreak();
      for (final listNode in nested) {
        _list(listNode, depth: depth + 1);
      }
    }
  }

  void _code(String code) {
    final start = _position;
    final spans = <ChatInlineSpanData>[];
    _append(code, const ChatInlineStyle(code: true), false, spans);
    final end = _position;
    _forbidden.add(TextRange(start: start, end: end));
    _blocks.add(ChatCodeBlock(start: start, end: end, code: code));
    _lineBreak();
  }

  void _table(md.Element table) {
    final start = _position;
    final rows = <List<List<ChatInlineSpanData>>>[];
    for (final rowNode in table.children ?? const <md.Node>[]) {
      if (rowNode is! md.Element || rowNode.tag != 'tr') continue;
      final row = <List<ChatInlineSpanData>>[];
      var cellIndex = 0;
      for (final cellNode in rowNode.children ?? const <md.Node>[]) {
        if (cellNode is! md.Element) continue;
        if (cellIndex++ > 0) _text.write('\t');
        final spans = <ChatInlineSpanData>[];
        for (final node in cellNode.children ?? const <md.Node>[]) {
          _inlineNode(node, ChatInlineStyle.normal, true, spans);
        }
        row.add(spans);
      }
      rows.add(row);
      _lineBreak();
    }
    final end = _position;
    _blocks.add(ChatTableBlock(start: start, end: end, rows: rows));
    if (_position == start) _lineBreak();
  }

  void _inlineNode(
    md.Node node,
    ChatInlineStyle style,
    bool highlightable,
    List<ChatInlineSpanData> spans,
  ) {
    if (node is md.Text) {
      _append(node.text, style, highlightable, spans);
      return;
    }
    if (node is! md.Element) return;
    switch (node.tag) {
      case 'strong':
        _children(node, style.copyWith(bold: true), highlightable, spans);
        break;
      case 'em':
        _children(node, style.copyWith(italic: true), highlightable, spans);
        break;
      case 'del':
        _children(node, style.copyWith(strike: true), highlightable, spans);
        break;
      case 'a':
        _children(node, style.copyWith(link: true), highlightable, spans);
        break;
      case 'code':
        final start = _position;
        _append(
          node.textContent,
          style.copyWith(code: true),
          false,
          spans,
        );
        _forbidden.add(TextRange(start: start, end: _position));
        break;
      case 'br':
        _append('\n', style, false, spans);
        break;
      case 'img':
        break;
      default:
        _children(node, style, highlightable, spans);
    }
  }

  void _children(
    md.Element element,
    ChatInlineStyle style,
    bool highlightable,
    List<ChatInlineSpanData> spans,
  ) {
    for (final child in element.children ?? const <md.Node>[]) {
      _inlineNode(child, style, highlightable, spans);
    }
  }

  void _append(
    String value,
    ChatInlineStyle style,
    bool highlightable,
    List<ChatInlineSpanData> spans,
  ) {
    if (value.isEmpty) return;
    final start = _position;
    _text.write(value);
    spans.add(ChatInlineSpanData(
      start: start,
      end: _position,
      style: style,
      highlightable: highlightable,
    ));
  }

  void _lineBreak() {
    if (_text.isEmpty) return;
    final value = _text.toString();
    if (value.endsWith('\n')) return;
    _text.write('\n');
  }
}

/// 从 [base] 中减去若干区间，返回剩余片段（用于新颜色覆盖旧高亮）。
List<TextRange> subtractTextRanges(
  TextRange base,
  Iterable<TextRange> cuts,
) {
  var pieces = <TextRange>[base];
  for (final cut in cuts) {
    if (cut.isCollapsed) continue;
    final next = <TextRange>[];
    for (final piece in pieces) {
      if (cut.end <= piece.start || cut.start >= piece.end) {
        next.add(piece);
        continue;
      }
      if (cut.start > piece.start) {
        next.add(TextRange(start: piece.start, end: cut.start));
      }
      if (cut.end < piece.end) {
        next.add(TextRange(start: cut.end, end: piece.end));
      }
    }
    pieces = next;
  }
  return pieces.where((range) => !range.isCollapsed).toList(growable: false);
}

bool textRangesOverlap(TextRange a, TextRange b) =>
    a.start < b.end && a.end > b.start;
