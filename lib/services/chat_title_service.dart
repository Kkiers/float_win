import 'dart:convert';

import '../models/chat_session.dart';
import 'deepseek_service.dart';

/// 为 AI 对话生成可在列表中快速辨认的短标题。
class ChatTitleService {
  ChatTitleService._();
  static final ChatTitleService instance = ChatTitleService._();

  static const _batchSize = 8;
  static const _maxTitleLength = 24;

  Future<Map<int, String>> suggestTitles(List<ChatSession> sessions) async {
    final targets = sessions
        .where((session) => session.id != null && session.messages.isNotEmpty)
        .toList();
    if (targets.isEmpty) return const {};

    final result = <int, String>{};
    for (var start = 0; start < targets.length; start += _batchSize) {
      final batch = targets.skip(start).take(_batchSize).toList();
      final reply = await DeepSeekService.instance.chat(
        model: 'deepseek-chat',
        messages: [
          {
            'role': 'system',
            'content': '你是中文对话编辑。为每段对话起一个具体、可辨认的短标题，'
                '优先概括用户真正想解决的问题或主题，避免“一次追问”“交流”“对话”等空泛词。'
                '每条 6 到 18 个汉字，不加序号、引号或解释。'
                '只返回 JSON 数组，格式为 '
                '[{"id": 原始id, "title": "标题"}]。',
          },
          {'role': 'user', 'content': _buildPayload(batch)},
        ],
      );
      result.addAll(
        parseTitleResponse(reply, batch.map((session) => session.id!).toSet()),
      );
    }
    return result;
  }

  String fallbackTitle(ChatSession session) {
    for (final message in session.messages) {
      if (message.role != 'user') continue;
      final text = _plainText(message.content);
      if (text.isNotEmpty && !text.startsWith('请用你的思维模型')) {
        return _shorten(text);
      }
    }
    final context = _plainText(session.contextText ?? '');
    if (context.isNotEmpty) return _shorten(context);
    final label = session.contextLabel?.trim();
    if (label != null && label.isNotEmpty) return _shorten(label);
    return '一次追问';
  }

  /// 解析模型返回的 JSON；非法 id、空标题和重复项会被忽略。
  static Map<int, String> parseTitleResponse(
    String raw,
    Set<int> allowedIds,
  ) {
    var text = raw.trim();
    if (text.isEmpty) return const {};
    text = text.replaceFirst(
        RegExp(r'^```(?:json)?\s*', caseSensitive: false), '');
    text = text.replaceFirst(RegExp(r'\s*```$'), '');
    final start = text.indexOf('[');
    final end = text.lastIndexOf(']');
    if (start < 0 || end <= start) return const {};

    dynamic decoded;
    try {
      decoded = jsonDecode(text.substring(start, end + 1));
    } on FormatException {
      return const {};
    }
    if (decoded is! List) return const {};

    final result = <int, String>{};
    for (final item in decoded) {
      if (item is! Map) continue;
      final rawId = item['id'];
      final id = rawId is num ? rawId.toInt() : int.tryParse('$rawId');
      if (id == null || !allowedIds.contains(id)) continue;
      final title = sanitizeTitle('${item['title'] ?? ''}');
      if (title.isEmpty) continue;
      result.putIfAbsent(id, () => title);
    }
    return result;
  }

  static String sanitizeTitle(String raw) {
    var title = raw
        .split(RegExp(r'[\r\n]+'))
        .first
        .replaceFirst(RegExp(r'^(?:对话)?标题\s*[:：]\s*'), '')
        .replaceAll('**', '')
        .trim();
    const wrappers = {'"', "'", '`', '“', '”', '‘', '’'};
    while (title.isNotEmpty && wrappers.contains(title[0])) {
      title = title.substring(1).trimLeft();
    }
    while (title.isNotEmpty && wrappers.contains(title[title.length - 1])) {
      title = title.substring(0, title.length - 1).trimRight();
    }
    title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (title.length > _maxTitleLength) {
      title = '${title.substring(0, _maxTitleLength)}…';
    }
    return title;
  }

  static String _buildPayload(List<ChatSession> sessions) {
    final entries = <Map<String, Object?>>[];
    for (final session in sessions) {
      final pieces = <String>[];
      final context = _excerpt(session.contextText ?? '', 260);
      if (context.isNotEmpty) pieces.add('背景：$context');
      final users = session.messages
          .where((message) => message.role == 'user')
          .map((message) => _excerpt(message.content, 240))
          .where((text) => text.isNotEmpty)
          .toList();
      final assistants = session.messages
          .where((message) => message.role == 'assistant')
          .map((message) => _excerpt(message.content, 260))
          .where((text) => text.isNotEmpty)
          .toList();
      if (users.isNotEmpty) {
        pieces.add('用户：${users.take(2).join(' / ')}');
      }
      if (assistants.isNotEmpty) {
        pieces.add('AI：${assistants.last}');
      }
      entries.add({'id': session.id, 'content': pieces.join('\n')});
    }
    return jsonEncode(entries);
  }

  static String _excerpt(String raw, int maxChars) {
    final text = _plainText(raw);
    if (text.length <= maxChars) return text;
    return '${text.substring(0, maxChars)}…';
  }

  static String _plainText(String raw) {
    return raw
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
        .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ' ')
        .replaceAllMapped(
          RegExp(r'\[([^\]]+)\]\([^)]*\)'),
          (match) => match.group(1) ?? '',
        )
        .replaceAll(RegExp(r'[*_#>`~]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _shorten(String text) {
    if (text.length <= _maxTitleLength) return text;
    return '${text.substring(0, _maxTitleLength)}…';
  }
}
