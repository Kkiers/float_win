import 'package:flutter/material.dart';

import '../models/chat_edit_resend.dart';
import '../models/thinker_persona.dart';
import '../theme/app_theme.dart';

/// 编辑一条用户消息，同时选择保留原对话或覆盖当前对话。
Future<ChatEditResendDraft?> showChatEditResendSheet(
  BuildContext context, {
  required String initialText,
  required ThinkerPersona persona,
  required int prefixCount,
  required int subsequentCount,
  required String contextSummary,
}) {
  return showModalBottomSheet<ChatEditResendDraft>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ChatEditResendSheet(
      initialText: initialText,
      persona: persona,
      prefixCount: prefixCount,
      subsequentCount: subsequentCount,
      contextSummary: contextSummary,
    ),
  );
}

class _ChatEditResendSheet extends StatefulWidget {
  const _ChatEditResendSheet({
    required this.initialText,
    required this.persona,
    required this.prefixCount,
    required this.subsequentCount,
    required this.contextSummary,
  });

  final String initialText;
  final ThinkerPersona persona;
  final int prefixCount;
  final int subsequentCount;
  final String contextSummary;

  @override
  State<_ChatEditResendSheet> createState() => _ChatEditResendSheetState();
}

class _ChatEditResendSheetState extends State<_ChatEditResendSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  )..selection = TextSelection.collapsed(offset: widget.initialText.length);
  ChatResendMode _mode = ChatResendMode.branch;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop(
      ChatEditResendDraft(text: text, mode: _mode),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE2DED7),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '编辑并重新发送',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.cycleTextNavy,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            '只改这一条；新回答会从编辑点重新生成。',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: Color(0xFF8A857D),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 21),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const ValueKey('edit-resend-text'),
                  controller: _controller,
                  autofocus: true,
                  minLines: 5,
                  maxLines: 12,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: const Color(0xFFF7F6F3),
                    hintText: '写下要重新发送的内容',
                    contentPadding: const EdgeInsets.all(15),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: Color(0xFFE8E4DD)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(
                        color: AppTheme.cycleAccent,
                        width: 1.4,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F7FF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E7FA)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            widget.persona.icon,
                            size: 17,
                            color: AppTheme.cycleAccent,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              '沿用 ${widget.persona.name}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.cycleTextNavy,
                              ),
                            ),
                          ),
                          Text(
                            '此前 ${widget.prefixCount} 条上下文',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF6F7EA8),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        widget.contextSummary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.45,
                          color: Color(0xFF7A756D),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  '重发方式',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.cycleTextNavy,
                  ),
                ),
                const SizedBox(height: 9),
                _ModeCard(
                  key: const ValueKey('edit-mode-branch'),
                  selected: _mode == ChatResendMode.branch,
                  icon: Icons.call_split_rounded,
                  title: '保留原对话，创建分支',
                  description: '原回答完整保留；新会话只带编辑点之前的上下文。',
                  accent: AppTheme.cycleAccent,
                  onTap: () => setState(() => _mode = ChatResendMode.branch),
                ),
                const SizedBox(height: 9),
                _ModeCard(
                  key: const ValueKey('edit-mode-overwrite'),
                  selected: _mode == ChatResendMode.overwrite,
                  icon: Icons.restart_alt_rounded,
                  title: '覆盖当前对话',
                  description: widget.subsequentCount > 0
                      ? '将永久删除此消息之后的 ${widget.subsequentCount} 条内容。'
                      : '此消息之后暂无其他内容。',
                  accent: const Color(0xFFC95845),
                  onTap: () => setState(() => _mode = ChatResendMode.overwrite),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const ValueKey('edit-resend-submit'),
                    onPressed: _controller.text.trim().isEmpty ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: _mode == ChatResendMode.overwrite
                          ? const Color(0xFFC95845)
                          : AppTheme.cycleAccent,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    icon: Icon(
                      _mode == ChatResendMode.branch
                          ? Icons.call_split_rounded
                          : Icons.restart_alt_rounded,
                      size: 19,
                    ),
                    label: Text(
                      _mode == ChatResendMode.branch ? '创建分支并重发' : '覆盖并重发',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    super.key,
    required this.selected,
    required this.icon,
    required this.title,
    required this.description,
    required this.accent,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String description;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color:
          selected ? accent.withValues(alpha: 0.07) : const Color(0xFFFAF9F6),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.7)
                  : const Color(0xFFE6E1DA),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 19, color: accent),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.cycleTextNavy,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: Color(0xFF7A756D),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 20,
                  color: selected ? accent : const Color(0xFFB5AEA5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
