import 'package:flutter/material.dart';

import '../models/thinker_persona.dart';
import '../theme/app_theme.dart';
import 'model_picker_sheet.dart';

/// 一次对话分支可带上的灵感背景。
class ChatBranchSource {
  const ChatBranchSource({
    required this.id,
    required this.label,
    required this.text,
  });

  final int? id;
  final String label;
  final String text;
}

/// 分支中可勾选的历史消息。
class ChatBranchTurn {
  const ChatBranchTurn({
    required this.role,
    required this.content,
    this.defaultSelected = true,
  });

  final String role;
  final String content;
  final bool defaultSelected;
}

class ChatBranchSelection {
  const ChatBranchSelection({
    required this.persona,
    required this.sourceIds,
    required this.contextLabel,
    required this.contextText,
    required this.turns,
    required this.prompt,
  });

  final ThinkerPersona persona;
  final List<int> sourceIds;
  final String contextLabel;
  final String contextText;
  final List<ChatBranchTurn> turns;
  final String prompt;
}

/// 重新发送前选择思维模型与上下文。原会话保持不变，确认后创建独立分支。
Future<ChatBranchSelection?> showChatBranchSheet(
  BuildContext context, {
  required List<ChatBranchSource> sources,
  required List<ChatBranchTurn> turns,
  required String prompt,
  required ThinkerPersona initialPersona,
  Future<List<ChatBranchSource>> Function()? loadAvailableSources,
}) {
  return showModalBottomSheet<ChatBranchSelection>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ChatBranchSheet(
      sources: sources,
      turns: turns,
      prompt: prompt,
      initialPersona: initialPersona,
      loadAvailableSources: loadAvailableSources,
    ),
  );
}

class _ChatBranchSheet extends StatefulWidget {
  const _ChatBranchSheet({
    required this.sources,
    required this.turns,
    required this.prompt,
    required this.initialPersona,
    this.loadAvailableSources,
  });

  final List<ChatBranchSource> sources;
  final List<ChatBranchTurn> turns;
  final String prompt;
  final ThinkerPersona initialPersona;
  final Future<List<ChatBranchSource>> Function()? loadAvailableSources;

  @override
  State<_ChatBranchSheet> createState() => _ChatBranchSheetState();
}

class _ChatBranchSheetState extends State<_ChatBranchSheet> {
  final ScrollController _scrollCtrl = ScrollController();
  late final TextEditingController _promptCtrl;
  late ThinkerPersona _persona = widget.initialPersona;
  late final List<ChatBranchSource> _sources = [...widget.sources];
  late final Set<int> _sourceIndexes = {
    for (var i = 0; i < widget.sources.length; i++) i,
  };
  late final Set<int> _turnIndexes = {
    for (var i = 0; i < widget.turns.length; i++)
      if (widget.turns[i].defaultSelected) i,
  };

  @override
  void initState() {
    super.initState();
    _promptCtrl = TextEditingController(text: widget.prompt)
      ..addListener(_onPromptChanged);
  }

  void _onPromptChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _promptCtrl
      ..removeListener(_onPromptChanged)
      ..dispose();
    super.dispose();
  }

  void _submit() {
    final prompt = _promptCtrl.text.trim();
    if (prompt.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('先写下要重新发送的问题')),
      );
      return;
    }
    final sources = [
      for (var i = 0; i < _sources.length; i++)
        if (_sourceIndexes.contains(i)) _sources[i],
    ];
    final turns = [
      for (var i = 0; i < widget.turns.length; i++)
        if (_turnIndexes.contains(i)) widget.turns[i],
    ];
    final text = sources.length == 1
        ? sources.single.text.trim()
        : [
            for (var i = 0; i < sources.length; i++)
              '${i + 1}. ${sources[i].text.trim()}',
          ].join('\n\n');
    final label = sources.isEmpty
        ? '重新发送 · 无灵感背景'
        : sources.length == 1
            ? '${sources.single.label} · 重新发送'
            : '${sources.length} 条灵感 · 重新发送';
    Navigator.of(context).pop(
      ChatBranchSelection(
        persona: _persona,
        sourceIds: [
          for (final source in sources)
            if (source.id != null) source.id!,
        ],
        contextLabel: label,
        contextText: text,
        turns: turns,
        prompt: prompt,
      ),
    );
  }

  Future<void> _pickSources() async {
    final loader = widget.loadAvailableSources;
    if (loader == null) return;
    final all = await loader();
    if (!mounted) return;
    final existingIds = _sources.map((source) => source.id).toSet();
    final candidates = all
        .where(
            (source) => source.id != null && !existingIds.contains(source.id))
        .toList();
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没有更多可加入的灵感')),
      );
      return;
    }

    final picked = await showModalBottomSheet<List<ChatBranchSource>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SourcePickerSheet(sources: candidates),
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    setState(() {
      final knownIds = _sources.map((source) => source.id).toSet();
      for (final source in picked) {
        if (source.id == null || !knownIds.add(source.id)) continue;
        _sourceIndexes.add(_sources.length);
        _sources.add(source);
      }
    });
  }

  Future<void> _changePersona() async {
    final selected = await showModelPicker(
      context,
      initialPersona: _persona,
    );
    if (!mounted || selected == null) return;
    setState(() => _persona = selected);
  }

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFE2DED7),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 10, 0),
                child: Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '重新发送为新分支',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.cycleTextNavy,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            '原对话不会被改写。选择模型和要带上的上下文。',
                            style: TextStyle(
                              fontSize: 12,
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
              ),
              Expanded(
                child: ListView(
                  controller: _scrollCtrl,
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                  children: [
                    _sectionTitle('思维模型'),
                    const SizedBox(height: 9),
                    Container(
                      key: const ValueKey('branch-current-persona'),
                      padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8F7F4),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFECE8E0)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color:
                                  AppTheme.cycleAccent.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(
                              _persona.icon,
                              size: 19,
                              color: AppTheme.cycleAccent,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _persona.name,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.cycleTextNavy,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  _persona.blurb,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.4,
                                    color: Color(0xFF7A756D),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            key: const ValueKey('branch-change-model'),
                            onPressed: _changePersona,
                            child: const Text('更换'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    _sectionTitle('灵感背景'),
                    const SizedBox(height: 3),
                    const Text(
                      '只把你勾选的灵感加入这次分支',
                      style: TextStyle(fontSize: 12, color: Color(0xFF9A968F)),
                    ),
                    const SizedBox(height: 8),
                    if (_sources.isEmpty)
                      const _EmptyChoice(text: '这次对话没有关联的灵感背景')
                    else
                      for (var i = 0; i < _sources.length; i++)
                        _sourceTile(i, _sources[i]),
                    if (widget.loadAvailableSources != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey('branch-add-source'),
                          onPressed: _pickSources,
                          icon: const Icon(Icons.add_link_rounded, size: 18),
                          label: const Text('从现有灵感中选择'),
                        ),
                      ),
                    const SizedBox(height: 18),
                    _sectionTitle('对话上下文'),
                    const SizedBox(height: 3),
                    const Text(
                      '每一轮都可以勾选；最后一次提问会作为重发内容，只出现一次',
                      style: TextStyle(fontSize: 12, color: Color(0xFF9A968F)),
                    ),
                    const SizedBox(height: 8),
                    if (widget.turns.isEmpty)
                      const _EmptyChoice(text: '这是第一条问题，没有更早的上下文')
                    else
                      for (var i = 0; i < widget.turns.length; i++)
                        _turnTile(i, widget.turns[i]),
                    const SizedBox(height: 18),
                    _sectionTitle('将重新发送'),
                    const SizedBox(height: 8),
                    TextField(
                      key: const ValueKey('branch-prompt'),
                      controller: _promptCtrl,
                      minLines: 1,
                      maxLines: 5,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFFF2F4FF),
                        hintText: '写下要重新发送的问题',
                        contentPadding: const EdgeInsets.all(13),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: AppTheme.cycleAccent.withValues(alpha: 0.2),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: AppTheme.cycleAccent.withValues(alpha: 0.2),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFF0EDE7))),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('branch-start'),
                    onPressed: _promptCtrl.text.trim().isEmpty ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.cycleAccent,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: const Icon(Icons.call_split_rounded, size: 18),
                    label: const Text('用这个模型重新发送'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: AppTheme.cycleTextNavy,
      ),
    );
  }

  Widget _sourceTile(int index, ChatBranchSource source) {
    final selected = _sourceIndexes.contains(index);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        key: ValueKey('branch-source-$index'),
        onTap: () => setState(() {
          if (!_sourceIndexes.remove(index)) _sourceIndexes.add(index);
        }),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFFFF7E6) : const Color(0xFFF8F7F4),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? AppTheme.orbCore.withValues(alpha: 0.35)
                  : const Color(0xFFECE9E3),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: selected,
                visualDensity: VisualDensity.compact,
                onChanged: (_) => setState(() {
                  if (!_sourceIndexes.remove(index)) _sourceIndexes.add(index);
                }),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.label,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.orbCore,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      source.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: AppTheme.cycleTextNavy,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _turnTile(int index, ChatBranchTurn turn) {
    final selected = _turnIndexes.contains(index);
    final isUser = turn.role == 'user';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        key: ValueKey('branch-turn-$index'),
        onTap: () => setState(() {
          if (!_turnIndexes.remove(index)) _turnIndexes.add(index);
        }),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
          decoration: BoxDecoration(
            color: selected
                ? (isUser ? const Color(0xFFF2F4FF) : Colors.white)
                : const Color(0xFFF8F7F4),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? AppTheme.cycleAccent.withValues(alpha: 0.22)
                  : const Color(0xFFECE9E3),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: selected,
                visualDensity: VisualDensity.compact,
                onChanged: (_) => setState(() {
                  if (!_turnIndexes.remove(index)) _turnIndexes.add(index);
                }),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isUser ? '你' : 'AI',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isUser ? AppTheme.cycleAccent : AppTheme.orbCore,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      turn.content,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: AppTheme.cycleTextNavy,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourcePickerSheet extends StatefulWidget {
  const _SourcePickerSheet({required this.sources});

  final List<ChatBranchSource> sources;

  @override
  State<_SourcePickerSheet> createState() => _SourcePickerSheetState();
}

class _SourcePickerSheetState extends State<_SourcePickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<int> _selectedIds = {};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final visible = widget.sources.where((source) {
      if (query.isEmpty) return true;
      return source.label.toLowerCase().contains(query) ||
          source.text.toLowerCase().contains(query);
    }).toList();

    return FractionallySizedBox(
      heightFactor: 0.84,
      child: Material(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFE2DED7),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '加入现有灵感',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.cycleTextNavy,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 21),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: '搜索灵感内容',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF7F6F3),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: visible.isEmpty
                    ? const Center(
                        child: Text(
                          '没有匹配的灵感',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF8A857D),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final source = visible[index];
                          final id = source.id!;
                          final selected = _selectedIds.contains(id);
                          return CheckboxListTile(
                            value: selected,
                            onChanged: (_) => setState(() {
                              if (!_selectedIds.remove(id)) {
                                _selectedIds.add(id);
                              }
                            }),
                            controlAffinity: ListTileControlAffinity.leading,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            title: Text(
                              source.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.cycleTextNavy,
                              ),
                            ),
                            subtitle: Text(
                              source.text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                height: 1.4,
                                color: Color(0xFF7A756D),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFF0EDE7))),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('branch-add-source-confirm'),
                    onPressed: _selectedIds.isEmpty
                        ? null
                        : () {
                            Navigator.of(context).pop([
                              for (final source in widget.sources)
                                if (_selectedIds.contains(source.id)) source,
                            ]);
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.cycleAccent,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: Text(
                      _selectedIds.isEmpty
                          ? '选择灵感'
                          : '加入 ${_selectedIds.length} 条灵感',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyChoice extends StatelessWidget {
  const _EmptyChoice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F7F4),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12.5, color: Color(0xFF8A857D)),
      ),
    );
  }
}
