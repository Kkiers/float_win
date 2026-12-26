import '../models/chat_session.dart';
import 'bridge.dart';

/// 追问历史存储：读写与 CaptureStorage 同一数据库里的 chat_sessions / chat_messages。
class ChatStorage {
  ChatStorage._();
  static final ChatStorage instance = ChatStorage._();

  Future<int> createSession(int captureId, String personaId) async {
    final r = await Bridge.dbRun(
      'INSERT INTO chat_sessions (capture_id, persona_id, created_at) '
      'VALUES (?, ?, ?)',
      [captureId, personaId, DateTime.now().millisecondsSinceEpoch],
    );
    return (r['lastId'] as num?)?.toInt() ?? 0;
  }

  Future<int> addMessage(int sessionId, String role, String content) async {
    final r = await Bridge.dbRun(
      'INSERT INTO chat_messages (session_id, role, content, created_at) '
      'VALUES (?, ?, ?, ?)',
      [sessionId, role, content, DateTime.now().millisecondsSinceEpoch],
    );
    return (r['lastId'] as num?)?.toInt() ?? 0;
  }

  /// 某条想法下所有追问会话（新→旧），每个会话带各自消息。
  Future<List<ChatSession>> getSessions(int captureId) async {
    final sessionRows = await Bridge.dbQuery(
      'SELECT * FROM chat_sessions WHERE capture_id = ? ORDER BY created_at DESC',
      [captureId],
    );
    final sessions = sessionRows.map(ChatSession.fromMap).toList();
    for (final s in sessions) {
      final msgRows = await Bridge.dbQuery(
        'SELECT * FROM chat_messages WHERE session_id = ? ORDER BY created_at ASC',
        [s.id],
      );
      s.messages = msgRows.map(ChatMessage.fromMap).toList();
    }
    return sessions;
  }

  /// 删除某条想法时，级联删除它的全部会话与消息。
  Future<void> deleteForCapture(int captureId) async {
    final rows = await Bridge.dbQuery(
      'SELECT id FROM chat_sessions WHERE capture_id = ?',
      [captureId],
    );
    for (final r in rows) {
      final sessionId = (r['id'] as num).toInt();
      await Bridge.dbRun(
        'DELETE FROM chat_messages WHERE session_id = ?',
        [sessionId],
      );
    }
    await Bridge.dbRun(
      'DELETE FROM chat_sessions WHERE capture_id = ?',
      [captureId],
    );
  }
}
