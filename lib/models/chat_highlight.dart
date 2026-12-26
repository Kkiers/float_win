/// 对话里的一段荧光笔高亮。
///
/// [groupId] 把同一句话拆出的多个文本片段绑在一起，换色和删除时整组处理。
class ChatHighlight {
  const ChatHighlight({
    this.id,
    required this.groupId,
    required this.sessionId,
    required this.messageId,
    required this.startOffset,
    required this.endOffset,
    required this.quote,
    required this.colorIndex,
    required this.createdAt,
  });

  final int? id;
  final String groupId;
  final int sessionId;
  final int messageId;

  /// 消息可见纯文本里的起点（含）与终点（不含）。
  final int startOffset;
  final int endOffset;
  final String quote;
  final int colorIndex;
  final DateTime createdAt;

  int get length => endOffset - startOffset;

  ChatHighlight copyWith({
    int? id,
    String? groupId,
    int? sessionId,
    int? messageId,
    int? startOffset,
    int? endOffset,
    String? quote,
    int? colorIndex,
    DateTime? createdAt,
  }) {
    return ChatHighlight(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      sessionId: sessionId ?? this.sessionId,
      messageId: messageId ?? this.messageId,
      startOffset: startOffset ?? this.startOffset,
      endOffset: endOffset ?? this.endOffset,
      quote: quote ?? this.quote,
      colorIndex: colorIndex ?? this.colorIndex,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'group_id': groupId,
      'session_id': sessionId,
      'message_id': messageId,
      'start_offset': startOffset,
      'end_offset': endOffset,
      'quote': quote,
      'color_index': colorIndex,
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }

  factory ChatHighlight.fromMap(Map<String, Object?> map) {
    return ChatHighlight(
      id: map['id'] as int?,
      groupId: map['group_id'] as String,
      sessionId: map['session_id'] as int,
      messageId: map['message_id'] as int,
      startOffset: map['start_offset'] as int,
      endOffset: map['end_offset'] as int,
      quote: map['quote'] as String,
      colorIndex: map['color_index'] as int,
      createdAt: DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
    );
  }
}
