/// 单条用户消息编辑后的重发方式。
enum ChatResendMode { branch, overwrite }

/// 编辑面板返回的结果。
class ChatEditResendDraft {
  const ChatEditResendDraft({
    required this.text,
    required this.mode,
  });

  final String text;
  final ChatResendMode mode;
}

/// 写入分支会话时使用的无序消息快照，不依赖原会话 ID。
class ChatMessageDraft {
  const ChatMessageDraft({
    required this.role,
    required this.content,
  });

  final String role;
  final String content;
}
