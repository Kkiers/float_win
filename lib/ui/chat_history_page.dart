import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/chat_session.dart';
import '../models/thinker_persona.dart';
import '../services/ai_settings.dart';
import '../services/capture_storage.dart';
import '../services/chat_storage.dart';
import '../services/chat_title_service.dart';
import '../services/sync_service.dart';
import '../theme/app_theme.dart';
import 'ai_chat_page.dart';
import 'capture_markdown.dart';

/// 跨灵感的 AI 对话历史。多选追问与单条追问都会出现在这里。
class ChatHistoryPage extends StatefulWidget {
  const ChatHistoryPage({super.key});

  @override
  State<ChatHistoryPage> createState() => _ChatHistoryPageState();
}

class _ChatHistoryPageState extends State<ChatHistoryPage> {
  List<ChatSession> _sessions = const [];
  bool _loading = true;
  bool _naming = false;
  int _namedCount = 0;
  int _nameTotal = 0;

  @override
  void initState() {
    super.initState();
    SyncService.instance.dataVersion.addListener(_onSyncedDataChanged);
    _load();
  }

  @override
  void dispose() {
    SyncService.instance.dataVersion.removeListener(_onSyncedDataChanged);
    super.dispose();
  }

  void _onSyncedDataChanged() {
    _load();
  }

  Future<void> _load() async {
    final sessions = await ChatStorage.instance.getAllSessions();
    if (!mounted) return;
    setState(() {
      _sessions = sessions;
      _loading = false;
    });
    unawaited(_ensureTitles());
  }

  Future<void> _ensureTitles() async {
    if (_naming) return;

    final untitled = _sessions
        .where((session) =>
            session.id != null && (session.title?.trim().isEmpty ?? true))
        .toList();
    for (final session in untitled) {
      final fallback = ChatTitleService.instance.fallbackTitle(session);
      await ChatStorage.instance.updateTitle(
        session.id!,
        fallback,
        source: 'fallback',
      );
      _replaceSession(
        session.id!,
        session.copyWith(title: fallback, titleSource: 'fallback'),
      );
    }

    final targets = _sessions
        .where((session) =>
            session.id != null &&
            session.messages.isNotEmpty &&
            session.needsAiTitle)
        .toList();
    if (targets.isEmpty || !await AiSettings.instance.hasKey()) return;
    if (!mounted) return;

    setState(() {
      _naming = true;
      _namedCount = 0;
      _nameTotal = targets.length;
    });
    try {
      for (var start = 0; start < targets.length; start += 8) {
        final batch = targets.skip(start).take(8).toList();
        Map<int, String> generated;
        try {
          generated = await ChatTitleService.instance.suggestTitles(batch);
        } catch (_) {
          break;
        }
        for (final entry in generated.entries) {
          await ChatStorage.instance.updateTitle(
            entry.key,
            entry.value,
            source: 'ai',
          );
          final index =
              _sessions.indexWhere((candidate) => candidate.id == entry.key);
          if (index >= 0) {
            _replaceSession(
              entry.key,
              _sessions[index].copyWith(title: entry.value, titleSource: 'ai'),
            );
          }
        }
        if (!mounted) return;
        setState(() => _namedCount = start + batch.length);
      }
    } finally {
      if (mounted) setState(() => _naming = false);
    }
  }

  void _replaceSession(int id, ChatSession updated) {
    final index = _sessions.indexWhere((session) => session.id == id);
    if (index < 0 || !mounted) return;
    setState(() => _sessions[index] = updated);
  }

  Future<void> _resume(ChatSession session, {bool openBranch = false}) async {
    var contextText = session.contextText?.trim() ?? '';
    if (contextText.isEmpty) {
      final parts = <String>[];
      for (final id in session.captureIds) {
        final item = await CaptureStorage.instance.getById(id);
        if (item != null) parts.add(item.content);
      }
      contextText = parts.join('\n\n');
    }
    if (contextText.isEmpty) contextText = '（原始灵感已删除，可继续追问这个主题）';

    final singleId =
        session.captureIds.length == 1 ? session.captureIds.first : null;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiChatPage(
          persona: ThinkerPersonas.byId(session.personaId),
          contextLabel: session.contextLabel ?? '一次追问',
          initialContext: contextText,
          captureId: singleId,
          captureIds: session.captureIds,
          session: session,
          openBranchOnStart: openBranch,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _rename(ChatSession session) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initialTitle: session.displayTitle),
    );
    final title = result?.trim();
    if (title == null || title.isEmpty || session.id == null || !mounted) {
      return;
    }
    await ChatStorage.instance.updateTitle(
      session.id!,
      title,
      source: 'manual',
    );
    _replaceSession(
      session.id!,
      session.copyWith(title: title, titleSource: 'manual'),
    );
  }

  Future<void> _renameWithAi(ChatSession session) async {
    if (session.id == null) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('正在用 AI 重命名…')),
    );
    try {
      final titles = await ChatTitleService.instance.suggestTitles([session]);
      final title = titles[session.id];
      if (title == null || title.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text('暂时没有生成标题，请稍后再试')),
        );
        return;
      }
      await ChatStorage.instance.updateTitle(
        session.id!,
        title,
        source: 'ai',
      );
      if (!mounted) return;
      _replaceSession(
        session.id!,
        session.copyWith(title: title, titleSource: 'ai'),
      );
      messenger.showSnackBar(
        SnackBar(content: Text('已命名为「$title」')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('AI 命名失败：$error')),
      );
    }
  }

  Future<void> _delete(ChatSession session) async {
    final sessionId = session.id;
    if (sessionId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这段对话？'),
        content: Text(
          '将删除「${session.displayTitle}」及其全部消息和荧光笔高亮，无法恢复。'
          '原始灵感不会被删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFE5484D),
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ChatStorage.instance.deleteSession(sessionId);
      if (!mounted) return;
      setState(() => _sessions.removeWhere((item) => item.id == sessionId));
      messenger.showSnackBar(const SnackBar(content: Text('已删除对话')));
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('删除失败：$error')),
      );
    }
  }

  Future<void> _showSessionActions(ChatSession session) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '这次对话',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.cycleTextNavy,
                  ),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.forum_outlined),
              title: const Text('继续对话'),
              onTap: () => Navigator.of(ctx).pop('resume'),
            ),
            ListTile(
              leading: const Icon(Icons.call_split_rounded),
              title: const Text('重新发送为新分支'),
              subtitle: const Text('选择思维模型和要保留的上下文'),
              onTap: () => Navigator.of(ctx).pop('branch'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('重命名'),
              onTap: () => Navigator.of(ctx).pop('rename'),
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded),
              title: const Text('用 AI 重新命名'),
              onTap: () => Navigator.of(ctx).pop('ai-rename'),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: Color(0xFFE5484D),
              ),
              title: const Text(
                '删除对话',
                style: TextStyle(color: Color(0xFFE5484D)),
              ),
              subtitle: const Text('不会删除原始灵感'),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'rename':
        await _rename(session);
        break;
      case 'ai-rename':
        await _renameWithAi(session);
        break;
      case 'delete':
        await _delete(session);
        break;
      default:
        await _resume(session, openBranch: action == 'branch');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F6F3),
      appBar: AppBar(
        backgroundColor: Colors.white,
        title: const Text('AI 对话历史'),
        actions: [
          if (_naming)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Center(
                child: Text(
                  '$_namedCount/$_nameTotal',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF8A857D),
                  ),
                ),
              ),
            ),
        ],
        bottom: _naming
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _sessions.isEmpty
              ? _empty()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                    itemCount: _sessions.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) =>
                        _sessionTile(_sessions[index]),
                  ),
                ),
    );
  }

  Widget _sessionTile(ChatSession session) {
    final persona = ThinkerPersonas.byId(session.personaId);
    final snippet = _snippet(session);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _resume(session),
        onLongPress: () => _showSessionActions(session),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE8E4DD)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppTheme.cycleAccent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(13),
                ),
                child:
                    Icon(persona.icon, size: 21, color: AppTheme.cycleAccent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            session.displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.cycleTextNavy,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _formatTime(session.updatedAt ?? session.createdAt),
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFF9A968F)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              persona.icon,
                              size: 12,
                              color: AppTheme.cycleAccent,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              persona.name,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF706B64),
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: session.isMulti
                                ? const Color(0xFFEAF0FF)
                                : const Color(0xFFF2F0EB),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            session.isMulti
                                ? '${session.captureIds.length} 条灵感'
                                : '单条追问',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: session.isMulti
                                  ? AppTheme.cycleAccent
                                  : const Color(0xFF706B64),
                            ),
                          ),
                        ),
                        Text(
                          '${session.messages.length} 条消息',
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFF9A968F)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Text(
                      snippet,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: Color(0xFF5F5A53),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '对话选项',
                onPressed: () => _showSessionActions(session),
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  size: 20,
                  color: Color(0xFF9A968F),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _snippet(ChatSession session) {
    String clean(String raw) {
      final text =
          markdownToPlainText(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.length <= 110) return text;
      return '${text.substring(0, 110)}…';
    }

    for (final message in session.messages.reversed) {
      if (message.role == 'assistant' && message.content.trim().isNotEmpty) {
        return clean(message.content);
      }
    }
    for (final message in session.messages) {
      if (message.content.trim().isNotEmpty) return clean(message.content);
    }
    return session.contextText?.trim().isNotEmpty == true
        ? clean(session.contextText!)
        : '点开继续这段对话';
  }

  String _formatTime(DateTime value) {
    final now = DateTime.now();
    if (value.year == now.year &&
        value.month == now.month &&
        value.day == now.day) {
      return '今天 ${DateFormat('HH:mm').format(value)}';
    }
    return DateFormat('M月d日 HH:mm').format(value);
  }

  Widget _empty() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(30, 100, 30, 30),
      children: [
        Icon(Icons.forum_outlined,
            size: 58, color: AppTheme.cycleAccent.withValues(alpha: 0.55)),
        const SizedBox(height: 16),
        const Center(
          child: Text(
            '还没有 AI 对话',
            style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTheme.cycleTextNavy),
          ),
        ),
        const SizedBox(height: 7),
        const Center(
          child: Text(
            '选中一条或多条灵感后点「问 AI」。\n对话会自动保存在这里，随时可以继续。',
            textAlign: TextAlign.center,
            style:
                TextStyle(fontSize: 13, height: 1.6, color: Color(0xFF8A857D)),
          ),
        ),
      ],
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialTitle);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名这段对话'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 30,
        textInputAction: TextInputAction.done,
        onSubmitted: (value) => Navigator.of(context).pop(value),
        decoration: const InputDecoration(
          hintText: '例如：如何让内容更有记忆点',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
