import 'dart:convert';

import '../services/text_entities.dart';

/// 一条追问消息：user 或 assistant 的一次发言。
class ChatMessage {
  const ChatMessage({
    this.id,
    required this.sessionId,
    required this.role,
    required this.content,
    required this.createdAt,
  });

  final int? id;
  final int sessionId;
  final String role; // 'user' | 'assistant'
  final String content;
  final DateTime createdAt;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'session_id': sessionId,
      'role': role,
      'content': content,
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }

  factory ChatMessage.fromMap(Map<String, Object?> map) {
    return ChatMessage(
      id: map['id'] as int?,
      sessionId: map['session_id'] as int,
      role: map['role'] as String,
      content: decodeHtmlEntities(map['content'] as String),
      createdAt: DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
    );
  }
}

/// 一次追问会话：某条想法 + 某个思维模型 + 一组消息。
class ChatSession {
  ChatSession({
    this.id,
    required this.captureId,
    this.captureIds = const [],
    this.contextLabel,
    this.contextText,
    this.title,
    this.titleSource,
    this.updatedAt,
    required this.personaId,
    required this.createdAt,
    this.messages = const [],
  });

  final int? id;

  /// 兼容旧数据：多选会话用 0 作为占位，实际来源见 [captureIds]。
  final int captureId;
  final List<int> captureIds;
  final String? contextLabel;
  final String? contextText;

  /// 对话标题。为空时由首条用户提问或背景自动生成。
  final String? title;

  /// `ai` / `manual` / `fallback`。手动标题不会被自动命名覆盖。
  final String? titleSource;
  final String personaId;
  final DateTime createdAt;
  final DateTime? updatedAt;
  List<ChatMessage> messages;

  bool get isMulti => captureIds.length > 1;

  bool get hasManualTitle => titleSource == 'manual';

  bool get needsAiTitle {
    final value = title?.trim();
    return value == null || value.isEmpty || titleSource == 'fallback';
  }

  String get displayTitle {
    final value = title?.trim();
    if (value != null && value.isNotEmpty) return value;
    for (final message in messages) {
      if (message.role != 'user') continue;
      final preview = _plainPreview(message.content);
      if (preview.isNotEmpty) return preview;
    }
    final context = _plainPreview(contextText ?? '');
    if (context.isNotEmpty) return context;
    return subject;
  }

  String get subject {
    final label = contextLabel?.trim();
    if (label != null && label.isNotEmpty) return label;
    if (isMulti) return '${captureIds.length} 条灵感';
    return '一次追问';
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'capture_id': captureId,
      'capture_ids': captureIds.isEmpty ? null : jsonEncode(captureIds),
      'context_label': contextLabel,
      'context_text': contextText,
      'title': title,
      'title_source': titleSource,
      'persona_id': personaId,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt?.millisecondsSinceEpoch,
    };
  }

  factory ChatSession.fromMap(Map<String, Object?> map) {
    final captureId = (map['capture_id'] as num?)?.toInt() ?? 0;
    var captureIds = <int>[];
    final rawIds = map['capture_ids'] as String?;
    if (rawIds != null && rawIds.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawIds);
        if (decoded is List) {
          captureIds = decoded.whereType<num>().map((e) => e.toInt()).toList();
        }
      } on FormatException {
        captureIds = const [];
      }
    }
    if (captureIds.isEmpty && captureId > 0) captureIds = [captureId];

    final createdAt =
        DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int);
    return ChatSession(
      id: map['id'] as int?,
      captureId: captureId,
      captureIds: List.unmodifiable(captureIds),
      contextLabel: _decodeNullable(map['context_label'] as String?),
      contextText: _decodeNullable(map['context_text'] as String?),
      title: _decodeNullable(map['title'] as String?),
      titleSource: map['title_source'] as String?,
      personaId: map['persona_id'] as String,
      createdAt: createdAt,
      updatedAt: map['updated_at'] == null
          ? createdAt
          : DateTime.fromMillisecondsSinceEpoch(map['updated_at'] as int),
    );
  }

  ChatSession copyWith({
    String? title,
    String? titleSource,
    List<ChatMessage>? messages,
    DateTime? updatedAt,
  }) {
    return ChatSession(
      id: id,
      captureId: captureId,
      captureIds: captureIds,
      contextLabel: contextLabel,
      contextText: contextText,
      title: title ?? this.title,
      titleSource: titleSource ?? this.titleSource,
      personaId: personaId,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      messages: messages ?? this.messages,
    );
  }
}

String _plainPreview(String raw) {
  var text = decodeHtmlEntities(raw)
      .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ' ')
      .replaceAllMapped(
        RegExp(r'\[([^\]]+)\]\([^)]*\)'),
        (match) => match.group(1) ?? '',
      )
      .replaceAll(RegExp(r'[*_#>`~]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (text.length > 24) text = '${text.substring(0, 24)}…';
  return text;
}

String? _decodeNullable(String? value) =>
    value == null ? null : decodeHtmlEntities(value);
