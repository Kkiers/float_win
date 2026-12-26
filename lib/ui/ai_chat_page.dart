import 'package:flutter/material.dart';

import '../models/chat_edit_resend.dart';
import '../models/chat_session.dart';
import '../models/thinker_persona.dart';
import '../services/chat_storage.dart';
import 'ai_chat_panel.dart';

/// 全屏卡片流对话页：先选好思维模型，再进入全屏追问。
class AiChatPage extends StatefulWidget {
  const AiChatPage({
    super.key,
    required this.persona,
    required this.contextLabel,
    required this.initialContext,
    this.captureId,
    this.captureIds = const [],
    this.session,
    this.autoPrompt,
    this.openBranchOnStart = false,
  });

  final ThinkerPersona persona;
  final String contextLabel;
  final String initialContext;
  final int? captureId;
  final List<int> captureIds;
  final ChatSession? session;

  /// 新分支创建后自动重发的原问题。
  final String? autoPrompt;

  /// 从历史长按「重新发送」进入时，直接打开分支选择面板。
  final bool openBranchOnStart;

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends State<AiChatPage> {
  final GlobalKey<AiChatPanelState> _panelKey = GlobalKey<AiChatPanelState>();

  @override
  void initState() {
    super.initState();
    if (widget.openBranchOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openBranch();
      });
    }
  }

  Future<void> _openBranch() async {
    final selection = await _panelKey.currentState?.prepareBranch();
    if (selection == null || !mounted) return;

    final now = DateTime.now();
    final captureId =
        selection.sourceIds.length == 1 ? selection.sourceIds.single : 0;
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      selection.persona.id,
      captureIds: selection.sourceIds,
      contextLabel: selection.contextLabel,
      contextText: selection.contextText,
    );
    final seeded = <ChatMessage>[];
    for (var i = 0; i < selection.turns.length; i++) {
      final turn = selection.turns[i];
      final createdAt = now.add(Duration(microseconds: i + 1));
      await ChatStorage.instance.addMessage(
        sessionId,
        turn.role,
        turn.content,
        createdAt: createdAt,
      );
      seeded.add(
        ChatMessage(
          sessionId: sessionId,
          role: turn.role,
          content: turn.content,
          createdAt: createdAt,
        ),
      );
    }
    if (!mounted) return;
    final branch = ChatSession(
      id: sessionId,
      captureId: captureId,
      captureIds: selection.sourceIds,
      contextLabel: selection.contextLabel,
      contextText: selection.contextText,
      personaId: selection.persona.id,
      createdAt: now,
      updatedAt: now,
      messages: seeded,
    );
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiChatPage(
          persona: selection.persona,
          contextLabel: selection.contextLabel,
          initialContext: selection.contextText,
          captureId: captureId == 0 ? null : captureId,
          captureIds: selection.sourceIds,
          session: branch,
          autoPrompt: selection.prompt,
        ),
      ),
    );
  }

  Future<void> _createEditBranch(
    String title,
    List<ChatMessageDraft> prefix,
    String editedText,
  ) async {
    final ids = widget.captureIds.isNotEmpty
        ? widget.captureIds
        : [if (widget.captureId != null) widget.captureId!];
    final primaryCaptureId = ids.length == 1 ? ids.single : 0;
    final branchId = await ChatStorage.instance.createEditBranch(
      captureId: primaryCaptureId,
      captureIds: ids,
      personaId: widget.persona.id,
      contextLabel: widget.contextLabel,
      contextText: widget.initialContext,
      title: title,
      prefix: prefix,
      editedText: editedText,
    );
    final branch = await ChatStorage.instance.getSession(branchId);
    if (!mounted || branch == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiChatPage(
          persona: widget.persona,
          contextLabel: widget.contextLabel,
          initialContext: widget.initialContext,
          captureId: primaryCaptureId == 0 ? null : primaryCaptureId,
          captureIds: ids,
          session: branch,
          autoPrompt: editedText,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F6F3),
      appBar: AppBar(
        backgroundColor: Colors.white,
        title: Text(widget.session?.displayTitle ?? widget.persona.name),
        actions: [
          PopupMenuButton<String>(
            tooltip: '对话选项',
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (value) {
              if (value == 'branch') _openBranch();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'branch',
                child: Row(
                  children: [
                    Icon(Icons.call_split_rounded, size: 20),
                    SizedBox(width: 10),
                    Text('重新发送为新分支'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: AiChatPanel(
        key: _panelKey,
        persona: widget.persona,
        contextLabel: widget.contextLabel,
        initialContext: widget.initialContext,
        captureId: widget.captureId,
        captureIds: widget.captureIds,
        session: widget.session,
        autoPrompt: widget.autoPrompt,
        onCreateEditBranch: _createEditBranch,
      ),
    );
  }
}
