import 'package:flutter/material.dart';

import '../models/thinker_persona.dart';
import '../theme/app_theme.dart';

/// 全高「选思维模型」面板：一级入口展开下拉，每个条目显示名称、出处和一句用途。
Future<ThinkerPersona?> showModelPicker(
  BuildContext context, {
  ThinkerPersona? initialPersona,
}) {
  return showModalBottomSheet<ThinkerPersona>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => FractionallySizedBox(
      heightFactor: 0.92,
      child: _ModelPickerSheet(initialPersona: initialPersona),
    ),
  );
}

class _ModelPickerSheet extends StatefulWidget {
  const _ModelPickerSheet({this.initialPersona});

  final ThinkerPersona? initialPersona;

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  static const _dbsCategories = ['商业判断', '内容表达', '行动学习', '多角色讨论'];

  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String? _expandedGroupId;

  @override
  void initState() {
    super.initState();
    _expandedGroupId =
        widget.initialPersona?.groupId ?? ThinkerPersonas.groups.first.id;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFFF7F6F2),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 9),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFD5D1C9),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 3),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '选一个思维模型',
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
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '点开一组，选择具体方法；它会用这套框架帮你拓展想法',
                  style: TextStyle(fontSize: 12, color: Color(0xFF8A857D)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                key: const ValueKey('model-picker-search'),
                controller: _searchCtrl,
                onChanged: (value) => setState(() => _query = value.trim()),
                decoration: InputDecoration(
                  hintText: '搜索名称、用途或分类',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFE8E4DC)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFE8E4DC)),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _query.isEmpty ? _buildGroups() : _buildSearchResults(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroups() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 24),
      children: [
        for (final group in ThinkerPersonas.groups) _groupCard(group),
      ],
    );
  }

  Widget _groupCard(ThinkerPersonaGroup group) {
    final expanded = _expandedGroupId == group.id;
    final personas = ThinkerPersonas.forGroup(group.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: expanded ? const Color(0xFFE2D8C8) : const Color(0xFFECE9E3),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            key: ValueKey('model-group-${group.id}'),
            onTap: () => setState(
              () => _expandedGroupId = expanded ? null : group.id,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppTheme.cycleAccent.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child:
                        Icon(group.icon, size: 21, color: AppTheme.cycleAccent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                group.name,
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.cycleTextNavy,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${personas.length} 项',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF9A968F),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          group.subtitle,
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: Color(0xFF7A756D),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 22,
                      color: Color(0xFF9A968F),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFFF0EDE7))),
              ),
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Column(children: _personaEntries(group.id, personas)),
            ),
        ],
      ),
    );
  }

  List<Widget> _personaEntries(
    String groupId,
    List<ThinkerPersona> personas,
  ) {
    if (groupId != ThinkerPersonas.dontbesilentGroupId) {
      return [for (final persona in personas) _personaTile(persona)];
    }
    final children = <Widget>[];
    final seen = <String>{};
    for (final category in _dbsCategories) {
      final items = personas.where((p) => p.category == category).toList();
      if (items.isEmpty) continue;
      seen.add(category);
      children.add(_categoryLabel(category));
      children.addAll(items.map(_personaTile));
    }
    final rest = personas.where((p) => !seen.contains(p.category)).toList();
    if (rest.isNotEmpty) {
      children.add(_categoryLabel('其他'));
      children.addAll(rest.map(_personaTile));
    }
    return children;
  }

  Widget _categoryLabel(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
            color: Color(0xFF9A968F),
          ),
        ),
      ),
    );
  }

  Widget _personaTile(ThinkerPersona persona) {
    final selected = widget.initialPersona?.id == persona.id;
    return InkWell(
      key: ValueKey('model-persona-${persona.id}'),
      onTap: () => Navigator.of(context).pop(persona),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: const Color(0xFFF7F4ED),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(persona.icon, size: 18, color: AppTheme.cycleAccent),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          persona.name,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.cycleTextNavy,
                          ),
                        ),
                      ),
                      if (persona.tagline.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            persona.tagline,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF9A968F),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    persona.blurb,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: Color(0xFF6B675F),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Icon(
                selected ? Icons.check_circle_rounded : Icons.chevron_right,
                size: 19,
                color:
                    selected ? AppTheme.cycleAccent : const Color(0xFFC7C3BC),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchResults() {
    final query = _query.toLowerCase();
    final results = ThinkerPersonas.all
        .where((p) => p.searchText.toLowerCase().contains(query))
        .toList();
    if (results.isEmpty) {
      return const Center(
        child: Text(
          '没有匹配的模型',
          style: TextStyle(fontSize: 13, color: Color(0xFF8A857D)),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
          child: Text(
            '找到 ${results.length} 个结果',
            style: const TextStyle(fontSize: 12, color: Color(0xFF8A857D)),
          ),
        ),
        for (final persona in results)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFECE9E3)),
            ),
            child: _personaTile(persona),
          ),
      ],
    );
  }
}
