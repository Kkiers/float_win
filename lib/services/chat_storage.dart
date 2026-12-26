import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../models/chat_highlight.dart';
import '../models/chat_edit_resend.dart';
import '../models/chat_session.dart';
import 'capture_storage.dart';
import 'sync_service.dart';
import 'text_entities.dart';

/// 追问历史存储：读写与 CaptureStorage 同一数据库里的 chat_sessions / chat_messages。
class ChatStorage {
  ChatStorage._();
  static final ChatStorage instance = ChatStorage._();

  Future<Database> get _db => CaptureStorage.instance.database;

  Future<int> createSession(
    int captureId,
    String personaId, {
    List<int> captureIds = const [],
    String? contextLabel,
    String? contextText,
    String? title,
    String? titleSource,
  }) async {
    final db = await _db;
    final ids = captureIds.isEmpty
        ? (captureId > 0 ? [captureId] : const <int>[])
        : captureIds;
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await db.insert('chat_sessions', {
      'capture_id': captureId,
      'capture_ids': ids.isEmpty ? null : jsonEncode(ids),
      'context_label': _decodeNullable(contextLabel),
      'context_text': _decodeNullable(contextText),
      'title': _decodeNullable(title),
      'title_source': titleSource,
      'persona_id': personaId,
      'created_at': now,
      'updated_at': now,
    });
    SyncService.instance.markLocalDirty();
    return id;
  }

  Future<int> addMessage(
    int sessionId,
    String role,
    String content, {
    DateTime? createdAt,
  }) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final messageAt = createdAt?.millisecondsSinceEpoch ?? now;
    final id = await db.insert('chat_messages', {
      'session_id': sessionId,
      'role': role,
      'content': decodeHtmlEntities(content),
      'created_at': messageAt,
    });
    await db.update(
      'chat_sessions',
      {'updated_at': now < messageAt ? messageAt : now},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    SyncService.instance.markLocalDirty();
    return id;
  }

  /// 某条想法下所有追问会话（新→旧），每个会话带各自消息。
  Future<List<ChatSession>> getSessions(int captureId) async {
    final db = await _db;
    final sessionRows = await db.query(
      'chat_sessions',
      where: 'capture_id = ?',
      whereArgs: [captureId],
      orderBy: 'created_at DESC',
    );
    final sessions = sessionRows.map(ChatSession.fromMap).toList();
    for (final s in sessions) {
      s.messages = await _messagesFor(s.id!);
    }
    return sessions;
  }

  /// 跨灵感的历史入口：包括单选与多选会话，按最近一次发言倒序。
  Future<List<ChatSession>> getAllSessions({int limit = 200}) async {
    final db = await _db;
    final rows = await db.query(
      'chat_sessions',
      orderBy: 'COALESCE(updated_at, created_at) DESC, created_at DESC',
      limit: limit,
    );
    final sessions = rows.map(ChatSession.fromMap).toList();
    for (final session in sessions) {
      session.messages = await _messagesFor(session.id!);
    }
    return sessions;
  }

  Future<ChatSession?> getSession(int sessionId) async {
    final db = await _db;
    final rows = await db.query(
      'chat_sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final session = ChatSession.fromMap(rows.first);
    session.messages = await _messagesFor(sessionId);
    return session;
  }

  Future<void> updateTitle(
    int sessionId,
    String title, {
    String source = 'manual',
  }) async {
    final normalized = decodeHtmlEntities(title).trim();
    if (normalized.isEmpty) return;
    final db = await _db;
    await db.update(
      'chat_sessions',
      {
        'title': normalized,
        'title_source': source,
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    SyncService.instance.markLocalDirty();
  }

  /// 复制编辑点之前的消息，并在新会话末尾写入编辑后的用户消息。
  ///
  /// 原会话不会被修改。新会话不预写助手回复，后续由聊天面板正常请求。
  Future<int> createEditBranch({
    required int captureId,
    required List<int> captureIds,
    required String personaId,
    required String? contextLabel,
    required String? contextText,
    required String title,
    required List<ChatMessageDraft> prefix,
    required String editedText,
  }) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final newBranchId = await db.transaction((txn) async {
      final branchId = await txn.insert('chat_sessions', {
        'capture_id': captureId,
        'capture_ids': captureIds.isEmpty ? null : jsonEncode(captureIds),
        'context_label': _decodeNullable(contextLabel),
        'context_text': _decodeNullable(contextText),
        'title': _decodeNullable(title),
        'title_source': 'manual',
        'persona_id': personaId,
        'created_at': now,
        'updated_at': now,
      });
      for (final message in prefix) {
        await txn.insert('chat_messages', {
          'session_id': branchId,
          'role': message.role,
          'content': decodeHtmlEntities(message.content),
          'created_at': now,
        });
      }
      await txn.insert('chat_messages', {
        'session_id': branchId,
        'role': 'user',
        'content': decodeHtmlEntities(editedText),
        'created_at': now,
      });
      return branchId;
    });
    SyncService.instance.markLocalDirty();
    return newBranchId;
  }

  /// 用编辑后的内容替换一条用户消息，并删除它之后的消息。
  Future<void> replaceMessageAndDeleteAfter({
    required int sessionId,
    required int messageId,
    required String content,
  }) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final changed = await txn.update(
        'chat_messages',
        {'content': decodeHtmlEntities(content)},
        where: 'id = ? AND session_id = ? AND role = ?',
        whereArgs: [messageId, sessionId, 'user'],
      );
      if (changed == 0) {
        throw StateError('要编辑的消息不存在或不是用户消息');
      }
      await txn.delete(
        'chat_messages',
        where: 'session_id = ? AND id > ?',
        whereArgs: [sessionId, messageId],
      );
      await txn.delete(
        'chat_highlights',
        where: 'session_id = ? AND message_id >= ?',
        whereArgs: [sessionId, messageId],
      );
      await txn.update(
        'chat_sessions',
        {'updated_at': now},
        where: 'id = ?',
        whereArgs: [sessionId],
      );
    });
    SyncService.instance.markLocalDirty();
  }

  Future<List<ChatMessage>> _messagesFor(int sessionId) async {
    final db = await _db;
    final rows = await db.query(
      'chat_messages',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(ChatMessage.fromMap).toList();
  }

  // ── 荧光笔高亮 ───────────────────────────────────────────────────────

  Future<List<ChatHighlight>> getHighlightsForSession(int sessionId) async {
    final db = await _db;
    final rows = await db.query(
      'chat_highlights',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'message_id ASC, start_offset ASC, id ASC',
    );
    return rows.map(ChatHighlight.fromMap).toList(growable: false);
  }

  Future<List<int>> addHighlights(List<ChatHighlight> highlights) async {
    if (highlights.isEmpty) return const [];
    final db = await _db;
    final newIds = await db.transaction((txn) async {
      final ids = <int>[];
      for (final highlight in highlights) {
        final values = highlight.toMap()..remove('id');
        ids.add(await txn.insert('chat_highlights', values));
      }
      return ids;
    });
    SyncService.instance.markLocalDirty();
    return newIds;
  }

  /// 用一组新的高亮完整替换某条消息的高亮，供重叠覆盖时重建使用。
  Future<void> replaceHighlightsForMessage({
    required int sessionId,
    required int messageId,
    required List<ChatHighlight> highlights,
  }) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete(
        'chat_highlights',
        where: 'session_id = ? AND message_id = ?',
        whereArgs: [sessionId, messageId],
      );
      for (final highlight in highlights) {
        final values = highlight.toMap()..remove('id');
        await txn.insert('chat_highlights', values);
      }
    });
    SyncService.instance.markLocalDirty();
  }

  Future<void> updateHighlightColor(String groupId, int colorIndex) async {
    final db = await _db;
    await db.update(
      'chat_highlights',
      {'color_index': colorIndex},
      where: 'group_id = ?',
      whereArgs: [groupId],
    );
    SyncService.instance.markLocalDirty();
  }

  Future<void> deleteHighlightsByGroup(String groupId) async {
    final db = await _db;
    await db.delete(
      'chat_highlights',
      where: 'group_id = ?',
      whereArgs: [groupId],
    );
    SyncService.instance.markLocalDirty();
  }

  Future<void> deleteHighlightsForMessage(int messageId) async {
    final db = await _db;
    await db.delete(
      'chat_highlights',
      where: 'message_id = ?',
      whereArgs: [messageId],
    );
    SyncService.instance.markLocalDirty();
  }

  Future<void> deleteHighlightsForSession(int sessionId) async {
    final db = await _db;
    await db.delete(
      'chat_highlights',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    SyncService.instance.markLocalDirty();
  }

  /// 删除被编辑消息及之后消息的高亮。
  Future<void> deleteHighlightsFromMessage(
    int sessionId,
    int messageId,
  ) async {
    final db = await _db;
    await db.delete(
      'chat_highlights',
      where: 'session_id = ? AND message_id >= ?',
      whereArgs: [sessionId, messageId],
    );
    SyncService.instance.markLocalDirty();
  }

  /// 删除一段对话及其消息、荧光笔高亮，不删除原始灵感。
  Future<void> deleteSession(int sessionId) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete(
        'chat_highlights',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'chat_messages',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'chat_sessions',
        where: 'id = ?',
        whereArgs: [sessionId],
      );
    });
    SyncService.instance.markLocalDirty();
  }

  /// 删除某条想法时，级联删除它的全部会话与消息。
  Future<void> deleteForCapture(int captureId) async {
    final db = await _db;
    final rows = await db.query(
      'chat_sessions',
      columns: ['id'],
      where: 'capture_id = ?',
      whereArgs: [captureId],
    );
    for (final r in rows) {
      final sessionId = r['id'] as int;
      await db.delete('chat_messages',
          where: 'session_id = ?', whereArgs: [sessionId]);
      await db.delete('chat_highlights',
          where: 'session_id = ?', whereArgs: [sessionId]);
    }
    await db.delete('chat_sessions',
        where: 'capture_id = ?', whereArgs: [captureId]);
    SyncService.instance.markLocalDirty();
  }
}

String? _decodeNullable(String? value) =>
    value == null ? null : decodeHtmlEntities(value);
