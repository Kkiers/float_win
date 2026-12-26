/// 解码从网页、剪贴板或模型输出中混入的常见 HTML 实体。
///
/// 对话里出现大量 `&quot;` 时，问题通常不在 Markdown 渲染器，而是消息内容
/// 本身带了 HTML 实体。历史数据在读取时解码，新回复在入库前解码，避免
/// 实体继续被当作上下文传给模型。
String decodeHtmlEntities(String source) {
  if (!source.contains('&')) return source;

  const named = <String, String>{
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': ' ',
    'hellip': '…',
    'mdash': '—',
    'ndash': '–',
    'lsquo': '‘',
    'rsquo': '’',
    'ldquo': '“',
    'rdquo': '”',
    'middot': '·',
    'copy': '©',
    'reg': '®',
  };
  final pattern = RegExp(
    r'&(#(?:x[0-9a-fA-F]+|\d+)|[a-zA-Z][a-zA-Z0-9]+);',
  );

  var text = source;
  // 处理 &amp;quot;、&amp;amp;quot; 这类多层转义。模型或网页复制偶尔会连续
  // 编码，逐层解到稳定为止，避免历史消息和预览里残留字面实体。
  for (var pass = 0; pass < 6; pass++) {
    final decoded = text.replaceAllMapped(pattern, (match) {
      final body = match.group(1)!;
      if (body.startsWith('#x') || body.startsWith('#X')) {
        final value = int.tryParse(body.substring(2), radix: 16);
        return _character(value) ?? match.group(0)!;
      }
      if (body.startsWith('#')) {
        final value = int.tryParse(body.substring(1));
        return _character(value) ?? match.group(0)!;
      }
      return named[body.toLowerCase()] ?? match.group(0)!;
    });
    if (decoded == text) break;
    text = decoded;
  }
  return text;
}

String? _character(int? codePoint) {
  if (codePoint == null || codePoint <= 0 || codePoint > 0x10FFFF) return null;
  return String.fromCharCode(codePoint);
}
