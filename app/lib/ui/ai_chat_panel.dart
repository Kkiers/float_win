import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../models/capture_item.dart';
import '../models/chat_highlight.dart';
import '../models/chat_edit_resend.dart';
import '../models/chat_session.dart';
import '../models/thinker_persona.dart';
import '../services/ai_settings.dart';
import '../services/analytics_service.dart';
import '../services/capture_storage.dart';
import '../services/chat_highlight_text.dart';
import '../services/chat_storage.dart';
import '../services/deepseek_service.dart';
import '../services/dontbesilent_prompt_loader.dart';
import '../services/tagging_service.dart';
import '../services/text_entities.dart';
import '../theme/app_theme.dart';
import 'ai_settings_page.dart';
import 'capture_markdown.dart';
import 'chat_branch_sheet.dart';
import 'chat_edit_resend_sheet.dart';
import 'chat_markdown.dart';
import 'chat_scroll_rail.dart';

class _ChatMessage {
  const _ChatMessage({this.id, required this.role, required this.text});
  final int? id;
  final String role; // 'user' | 'assistant'
  final String text;

  _ChatMessage copyWith({int? id, String? text}) {
    return _ChatMessage(
      id: id ?? this.id,
      role: role,
      text: text ?? this.text,
    );
  }
}

/// 卡片流式追问面板：顶部一条背景卡片 + 交替的「模型 / 你」卡片 + 底部输入框。
/// [captureId] 非空时把对话持久化到 ChatStorage；[session] 用于恢复历史会话。
class AiChatPanel extends StatefulWidget {
  const AiChatPanel({
    super.key,
    required this.persona,
    required this.contextLabel,
    required this.initialContext,
    this.captureId,
    this.captureIds = const [],
    this.session,
    this.autoPrompt,
    this.onCreateEditBranch,
  });

  final ThinkerPersona persona;
  final String contextLabel;
  final String initialContext;
  final int? captureId;

  /// 多选追问的来源；单条追问继续使用 [captureId]。
  final List<int> captureIds;
  final ChatSession? session;

  /// 创建分支后自动重发的原问题。
  final String? autoPrompt;

  /// 从某条公开消息创建编辑分支；由页面负责导航和会话元数据。
  final Future<void> Function(
    String title,
    List<ChatMessageDraft> prefix,
    String editedText,
  )? onCreateEditBranch;

  @override
  State<AiChatPanel> createState() => AiChatPanelState();
}

class AiChatPanelState extends State<AiChatPanel> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _contentKey = GlobalKey();
  final Map<String, ChatMarkdownDocument> _documentCache = {};
  final List<GlobalKey> _messageBodyKeys = [];
  final List<_ChatMessage> _messages = [];
  List<ChatHighlight> _highlights = const [];
  List<ChatScrollMarker> _railMarkers = const [];
  int? _sessionId;
  bool _sending = false;
  bool _hasKey = false;
  bool _showBackToBottom = false;
  bool _railDirty = true;
  String? _error;
  String _selectedText = '';

  @override
  void initState() {
    super.initState();
    _sessionId = widget.session?.id;
    for (final m in widget.session?.messages ?? const <ChatMessage>[]) {
      _messages.add(_ChatMessage(id: m.id, role: m.role, text: m.content));
    }
    _syncMessageKeys();
    _bootstrap();
    unawaited(_loadHighlights());
  }

  Future<void> _bootstrap() async {
    await _checkKey();
    final autoPrompt = widget.autoPrompt?.trim();
    if (autoPrompt != null && autoPrompt.isNotEmpty && mounted && _hasKey) {
      await _send(autoPrompt);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _syncMessageKeys() {
    while (_messageBodyKeys.length < _messages.length) {
      _messageBodyKeys.add(GlobalKey());
    }
    if (_messageBodyKeys.length > _messages.length) {
      _messageBodyKeys.removeRange(_messages.length, _messageBodyKeys.length);
    }
  }

  GlobalKey _bodyKey(int index) {
    while (_messageBodyKeys.length <= index) {
      _messageBodyKeys.add(GlobalKey());
    }
    return _messageBodyKeys[index];
  }

  ChatMarkdownDocument _documentFor(_ChatMessage message, int index) {
    if (message.role == 'user') {
      return ChatMarkdownDocument.plainTextDocument(message.text);
    }
    final key = '${message.id ?? 'i$index'}:${message.text.length}:'
        '${message.text.hashCode}';
    return _documentCache.putIfAbsent(
      key,
      () => ChatMarkdownDocument.parse(message.text),
    );
  }

  Future<void> _loadHighlights() async {
    final sessionId = _sessionId;
    if (sessionId == null) return;
    final highlights =
        await ChatStorage.instance.getHighlightsForSession(sessionId);
    if (!mounted) return;
    setState(() {
      _highlights = highlights;
      _railDirty = true;
    });
  }

  Future<void> _checkKey() async {
    final has = await AiSettings.instance.hasKey();
    if (mounted) setState(() => _hasKey = has);
  }

  Future<void> _goSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AiSettingsPage()),
    );
    await _checkKey();
  }

  Future<String> _buildSystemPrompt() async {
    final personaPrompt = await DontbesilentPromptLoader.load(widget.persona);
    return '$personaPrompt\n\n'
        '下面是用户捕捉到的一段想法，请把它当作讨论背景，围绕它展开：\n'
        '"""${decodeHtmlEntities(widget.initialContext)}"""\n\n'
        '先给出你对这段想法的延展与洞察，再自然地和用户继续对话。'
        '用中文、口语化、有洞察地回答。';
  }

  Future<int?> _persist(String role, String content) async {
    if (_sessionId == null) {
      final captureId = widget.captureId;
      final ids = widget.captureIds.isNotEmpty
          ? widget.captureIds
          : (captureId == null ? const <int>[] : [captureId]);
      if (ids.isEmpty) return null;
      _sessionId = await ChatStorage.instance.createSession(
        captureId ?? 0,
        widget.persona.id,
        captureIds: ids,
        contextLabel: widget.contextLabel,
        contextText: widget.initialContext,
      );
    }
    return ChatStorage.instance.addMessage(_sessionId!, role, content);
  }

  /// 收集当前会话内容，并打开「重新发送为新分支」的模型/上下文选择面板。
  Future<ChatBranchSelection?> prepareBranch() async {
    if (_sending) {
      _showSnack('等这次回复结束再创建分支');
      return null;
    }
    final promptIndex = _messages.lastIndexWhere((m) => m.role == 'user');
    if (promptIndex < 0) {
      _showSnack('还没有可以重新发送的问题');
      return null;
    }
    final prompt = _messages[promptIndex].text.trim();
    if (prompt.isEmpty) {
      _showSnack('这个问题内容为空，无法重发');
      return null;
    }

    final sources = <ChatBranchSource>[];
    final ids = widget.captureIds.isNotEmpty
        ? widget.captureIds
        : [if (widget.captureId != null) widget.captureId!];
    for (var i = 0; i < ids.length; i++) {
      final item = await CaptureStorage.instance.getById(ids[i]);
      if (item == null) continue;
      sources.add(
        ChatBranchSource(
          id: item.id,
          label: ids.length == 1 ? widget.contextLabel : '灵感 ${i + 1}',
          text: item.content,
        ),
      );
    }
    if (sources.isEmpty && widget.initialContext.trim().isNotEmpty) {
      sources.add(
        ChatBranchSource(
          id: null,
          label: widget.contextLabel,
          text: widget.initialContext.trim(),
        ),
      );
    }
    if (!mounted) return null;
    return showChatBranchSheet(
      context,
      sources: sources,
      turns: [
        for (var i = 0; i < _messages.length; i++)
          ChatBranchTurn(
            role: _messages[i].role,
            content: _messages[i].text,
            defaultSelected: i <= promptIndex,
          ),
      ],
      prompt: prompt,
      initialPersona: widget.persona,
      loadAvailableSources: _loadCaptureSources,
    );
  }

  Future<List<ChatBranchSource>> _loadCaptureSources() async {
    final items = await CaptureStorage.instance.getAll();
    return [
      for (final item in items)
        if (item.id != null)
          ChatBranchSource(
            id: item.id,
            label: _captureLabel(item.content),
            text: item.content,
          ),
    ];
  }

  String _captureLabel(String raw) {
    final plain =
        markdownToPlainText(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (plain.isEmpty) return '未命名灵感';
    if (plain.length <= 28) return plain;
    return '${plain.substring(0, 28)}…';
  }

  String _plainPreview(String raw, {int limit = 28}) {
    final plain =
        markdownToPlainText(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (plain.length <= limit) return plain;
    return '${plain.substring(0, limit)}…';
  }

  String _contextSummary() {
    final preview = _plainPreview(widget.initialContext, limit: 52);
    return preview.isEmpty ? '没有额外的灵感背景' : '灵感背景：$preview';
  }

  String _baseSessionTitle() {
    final stored = widget.session?.title?.trim();
    if (stored != null && stored.isNotEmpty) return stored;
    final display = widget.session?.displayTitle.trim();
    if (display != null && display.isNotEmpty) return display;
    for (final message in _messages) {
      if (message.role != 'user') continue;
      final preview = _plainPreview(message.text, limit: 24);
      if (preview.isNotEmpty) return preview;
    }
    final context = _plainPreview(widget.initialContext, limit: 24);
    if (context.isNotEmpty) return context;
    return '对话';
  }

  String _editBranchTitle() {
    const suffix = ' · 编辑分支';
    var base = _baseSessionTitle().trim();
    if (base.endsWith(suffix)) {
      base = base.substring(0, base.length - suffix.length).trim();
    }
    return '${base.isEmpty ? '对话' : base}$suffix';
  }

  void _setMessageId(int index, int? id) {
    if (!mounted || id == null || index < 0 || index >= _messages.length) {
      return;
    }
    setState(() => _messages[index] = _messages[index].copyWith(id: id));
  }

  Future<void> _editMessage(int index) async {
    if (_sending) {
      _showSnack('等这次回复结束再编辑消息');
      return;
    }
    if (index < 0 || index >= _messages.length) return;
    final message = _messages[index];
    if (message.role != 'user') return;

    final draft = await showChatEditResendSheet(
      context,
      initialText: message.text,
      persona: widget.persona,
      prefixCount: index,
      subsequentCount: _messages.length - index - 1,
      contextSummary: _contextSummary(),
    );
    if (!mounted || draft == null) return;

    if (!_hasKey) {
      _controller.text = draft.text;
      _showSnack('修改内容已保留，先配置 API Key');
      await _goSettings();
      return;
    }

    if (draft.mode == ChatResendMode.branch) {
      final createBranch = widget.onCreateEditBranch;
      if (createBranch == null) {
        _showSnack('当前页面无法创建编辑分支');
        return;
      }
      try {
        await createBranch(
          _editBranchTitle(),
          [
            for (var i = 0; i < index; i++)
              ChatMessageDraft(
                role: _messages[i].role,
                content: _messages[i].text,
              ),
          ],
          draft.text,
        );
      } catch (e) {
        AnalyticsService.instance.warning(
          'AiChatPanel',
          '创建编辑分支失败',
          properties: {'error': e.toString(), 'index': index},
        );
        if (mounted) _showSnack('创建分支失败，请重试');
      }
      return;
    }

    await _resendOverwrite(index, message, draft.text);
  }

  Future<void> _resendOverwrite(
    int index,
    _ChatMessage message,
    String editedText,
  ) async {
    final sessionId = _sessionId;
    final messageId = message.id;
    if (sessionId == null || messageId == null) {
      _showSnack('这条消息还没有完成保存，暂时无法覆盖重发');
      return;
    }

    final original = List<_ChatMessage>.from(_messages);
    final edited = message.copyWith(text: editedText);
    final prefix = _messages.take(index).toList();
    setState(() {
      _messages
        ..clear()
        ..addAll(prefix)
        ..add(edited);
      _error = null;
      _sending = true;
      _showBackToBottom = false;
      _railDirty = true;
    });
    _syncMessageKeys();
    _controller.clear();
    _scrollToBottom();

    try {
      await ChatStorage.instance.replaceMessageAndDeleteAfter(
        sessionId: sessionId,
        messageId: messageId,
        content: editedText,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _messages
            ..clear()
            ..addAll(original);
          _sending = false;
          _error = e.toString();
        });
      }
      return;
    }
    await _loadHighlights();
    await _requestReply();
  }

  Future<void> _requestReply() async {
    String systemPrompt;
    try {
      systemPrompt = await _buildSystemPrompt();
    } catch (e) {
      AnalyticsService.instance.warning(
        'AiChatPanel',
        '思维模型提示词加载失败',
        properties: {'persona': widget.persona.id, 'error': e.toString()},
      );
      if (mounted) {
        setState(() {
          _error = '无法加载「${widget.persona.name}」的提示词，请重试：$e';
          _sending = false;
        });
      }
      return;
    }
    final apiMessages = <Map<String, String>>[
      {'role': 'system', 'content': systemPrompt},
      for (final m in _messages)
        {'role': m.role, 'content': decodeHtmlEntities(m.text)},
    ];
    try {
      final reply = await DeepSeekService.instance.chat(messages: apiMessages);
      final assistantIndex = _messages.length;
      if (mounted) {
        setState(
          () {
            _messages.add(_ChatMessage(role: 'assistant', text: reply));
            _syncMessageKeys();
            _railDirty = true;
          },
        );
      }
      final id = await _persist('assistant', reply);
      _setMessageId(assistantIndex, id);
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    } catch (e) {
      AnalyticsService.instance.warning('AiChatPanel', '追问失败', properties: {
        'error': e.toString(),
        'messages': _messages.length,
      });
      if (mounted) {
        setState(() {
          _error = e.toString();
          _sending = false;
        });
      }
    }
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _controller.text).trim();
    if (text.isEmpty || _sending) return;
    if (!_hasKey) {
      _goSettings();
      return;
    }

    final alreadyLatest = _messages.isNotEmpty &&
        _messages.last.role == 'user' &&
        _messages.last.text.trim() == text;
    setState(() {
      if (!alreadyLatest) _messages.add(_ChatMessage(role: 'user', text: text));
      _error = null;
      _sending = true;
      _showBackToBottom = false;
      _railDirty = true;
    });
    _syncMessageKeys();
    _controller.clear();
    _scrollToBottom();

    try {
      if (!alreadyLatest) {
        final userIndex = _messages.length - 1;
        final id = await _persist('user', text);
        _setMessageId(userIndex, id);
      }
      await _requestReply();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _sending = false;
        });
      }
    }
  }

  Future<void> _retryLast() async {
    if (_sending) return;
    if (!_hasKey) {
      await _goSettings();
      return;
    }
    if (_messages.isEmpty || _messages.last.role != 'user') {
      _showSnack('当前没有可重试的问题');
      return;
    }
    setState(() {
      _error = null;
      _sending = true;
    });
    _scrollToBottom();
    try {
      final last = _messages.last;
      if (last.id == null) {
        final userIndex = _messages.length - 1;
        final id = await _persist('user', last.text);
        _setMessageId(userIndex, id);
      }
      await _requestReply();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _sending = false;
        });
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
      }
    });
  }

  void _animateToBottom() {
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.animateTo(
        _scrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
    if (_showBackToBottom) setState(() => _showBackToBottom = false);
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is! ScrollUpdateNotification || !_scrollCtrl.hasClients) {
      return false;
    }
    final position = _scrollCtrl.position;
    final distance = position.maxScrollExtent - position.pixels;
    final delta = notification.scrollDelta ?? 0;
    final userMovedUp = notification.dragDetails != null && delta < -2;
    final shouldShow = userMovedUp && distance > 280;
    if (shouldShow != _showBackToBottom) {
      setState(() => _showBackToBottom = shouldShow);
    } else if (_showBackToBottom && distance <= 280) {
      setState(() => _showBackToBottom = false);
    }
    return false;
  }

  void _seekFraction(double fraction) {
    if (!_scrollCtrl.hasClients) return;
    final position = _scrollCtrl.position;
    final contentExtent = position.maxScrollExtent + position.viewportDimension;
    final target = fraction * contentExtent - position.viewportDimension * 0.5;
    _scrollCtrl.animateTo(
      target.clamp(0.0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _jumpToMarker(ChatScrollMarker marker) {
    final index = marker.messageIndex;
    if (index < 0 || index >= _messages.length) return;
    final bodyBox = _messageBodyKeys[index].currentContext?.findRenderObject()
        as RenderBox?;
    final contentBox =
        _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (bodyBox == null || contentBox == null || !_scrollCtrl.hasClients) {
      return;
    }
    final document = _documentFor(_messages[index], index);
    final top = bodyBox.localToGlobal(Offset.zero, ancestor: contentBox).dy;
    final fraction = document.plainText.isEmpty
        ? 0.0
        : marker.highlight.startOffset / document.plainText.length;
    final y = top + bodyBox.size.height * fraction;
    final target = y - _scrollCtrl.position.viewportDimension * 0.18;
    _scrollCtrl.animateTo(
      target.clamp(0.0, _scrollCtrl.position.maxScrollExtent),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  List<ChatScrollMarker> _computeRailMarkers() {
    final contentBox =
        _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (contentBox == null || contentBox.size.height <= 0) return const [];
    final markers = <ChatScrollMarker>[];
    for (var i = 0; i < _messages.length; i++) {
      final message = _messages[i];
      final messageId = message.id;
      if (messageId == null) continue;
      final messageHighlights =
          _highlights.where((h) => h.messageId == messageId).toList();
      if (messageHighlights.isEmpty) continue;
      final bodyBox =
          _messageBodyKeys[i].currentContext?.findRenderObject() as RenderBox?;
      if (bodyBox == null || bodyBox.size.height <= 0) continue;
      final document = _documentFor(message, i);
      final top = bodyBox.localToGlobal(Offset.zero, ancestor: contentBox).dy;
      final length = document.plainText.length;
      for (final highlight in messageHighlights) {
        final local = length == 0
            ? 0.0
            : (highlight.startOffset / length).clamp(0.0, 1.0);
        final y = top + bodyBox.size.height * local;
        markers.add(ChatScrollMarker(
          highlight: highlight,
          messageIndex: i,
          fraction: (y / contentBox.size.height).clamp(0.0, 1.0),
        ));
      }
    }
    return markers;
  }

  void _scheduleRailRefresh() {
    if (!_railDirty) return;
    _railDirty = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final markers = _computeRailMarkers();
      if (markers.length != _railMarkers.length) {
        setState(() => _railMarkers = markers);
        return;
      }
      for (var i = 0; i < markers.length; i++) {
        if ((markers[i].fraction - _railMarkers[i].fraction).abs() > 0.0005 ||
            markers[i].highlight.id != _railMarkers[i].highlight.id ||
            markers[i].highlight.colorIndex !=
                _railMarkers[i].highlight.colorIndex) {
          setState(() => _railMarkers = markers);
          return;
        }
      }
    });
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _saveSelection(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final markdown = _rawMarkdownForSelection(t);
    await CaptureStorage.instance.insert(CaptureItem(
      content: markdown ?? t,
      sourceHint: 'chat',
      capturedAt: DateTime.now(),
    ));
    unawaited(TaggingService.instance.tagPending());
    if (mounted) {
      _showSnack(markdown == null ? '已存为新想法' : '已存为新想法，格式已保留');
    }
  }

  Future<void> _appendSelection(String text) async {
    final captureId = widget.captureId;
    if (captureId == null) return;
    final t = text.trim();
    if (t.isEmpty) return;
    final markdown = _rawMarkdownForSelection(t);
    await CaptureStorage.instance.appendBlock(captureId, markdown ?? t);
    if (mounted) {
      _showSnack(markdown == null ? '已追加到原想法' : '已追加，格式已保留');
    }
  }

  Future<void> _copySelection(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final markdown = _rawMarkdownForSelection(t);
    await Clipboard.setData(ClipboardData(text: markdown ?? t));
    if (mounted) {
      _showSnack(markdown == null ? '已复制' : '已复制，Markdown 格式会保留');
    }
  }

  /// 选中整段 AI 回复时返回原始 Markdown，避免复制或存灵感后丢失标题、粗体和列表。
  String? _rawMarkdownForSelection(String text) {
    return markdownForSelection(
      text,
      [
        for (final message in _messages) message.text,
      ],
      chromeLabels: ['你', widget.persona.name],
    );
  }

  Rect? _messageBodyRect(int index) {
    if (index < 0 || index >= _messageBodyKeys.length) return null;
    final box = _messageBodyKeys[index].currentContext?.findRenderObject()
        as RenderBox?;
    if (box == null) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  int? _messageIndexAt(Offset point) {
    for (var i = 0; i < _messages.length; i++) {
      final rect = _messageBodyRect(i);
      if (rect != null && rect.contains(point)) return i;
    }
    return null;
  }

  List<String> _selectionVariants(String selection) {
    final variants = <String>[selection];
    for (final label in ['你', widget.persona.name]) {
      if (selection.startsWith(label)) {
        variants.add(selection.substring(label.length).trimLeft());
      }
    }
    return variants.where((value) => value.trim().isNotEmpty).toList();
  }

  _SelectionLocation? _locateSelection(SelectableRegionState state) {
    final selected = _selectedText.trim();
    if (selected.isEmpty) return null;
    final anchors = state.contextMenuAnchors;
    final primary = anchors.primaryAnchor;
    final secondary = anchors.secondaryAnchor;
    final startMessage = _messageIndexAt(primary);
    final endMessage = secondary == null ? null : _messageIndexAt(secondary);
    if (startMessage != null &&
        endMessage != null &&
        startMessage != endMessage) {
      return null;
    }

    final candidates = <_SelectionLocation>[];
    for (var i = 0; i < _messages.length; i++) {
      final message = _messages[i];
      final messageId = message.id;
      if (messageId == null) continue;
      final document = _documentFor(message, i);
      final rect = _messageBodyRect(i);
      final anchorInside = rect != null && rect.contains(primary);
      final anchorFraction = anchorInside && rect.size.height > 0
          ? ((primary.dy - rect.top) / rect.height).clamp(0.0, 1.0)
          : null;
      TextRange? range;
      for (final variant in _selectionVariants(selected)) {
        final found = document.locate(
          variant,
          anchorFraction: anchorFraction,
        );
        if (found != null && document.isHighlightable(found)) {
          range = found;
          break;
        }
      }
      if (range == null) continue;
      final groups = <String>{
        for (final highlight in _highlights)
          if (highlight.messageId == messageId &&
              textRangesOverlap(
                TextRange(
                  start: highlight.startOffset,
                  end: highlight.endOffset,
                ),
                range,
              ))
            highlight.groupId,
      };
      candidates.add(_SelectionLocation(
        messageIndex: i,
        messageId: messageId,
        range: range,
        document: document,
        anchor: primary,
        anchorInside: anchorInside,
        existingGroupIds: groups,
      ));
    }
    if (candidates.isEmpty) return null;
    if (candidates.length > 1 && !candidates.any((c) => c.anchorInside)) {
      return null;
    }
    candidates.sort((a, b) {
      if (a.anchorInside != b.anchorInside) return a.anchorInside ? -1 : 1;
      return a.messageIndex.compareTo(b.messageIndex);
    });
    return candidates.first;
  }

  Future<void> _openHighlightPalette(_SelectionLocation location) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final anchor = overlay.globalToLocal(location.anchor);
    final hasClear = location.existingGroupIds.isNotEmpty;
    final width = hasClear ? 236.0 : 164.0;
    const height = 54.0;
    const edge = 8.0;
    const gap = 12.0;
    final left = (anchor.dx - width / 2)
        .clamp(edge, overlay.size.width - width - edge)
        .toDouble();
    final above = anchor.dy - height - gap;
    final preferredTop = above >= edge ? above : anchor.dy + gap;
    final top = preferredTop
        .clamp(edge, overlay.size.height - height - edge)
        .toDouble();

    final action = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭荧光笔色板',
      barrierColor: Colors.black.withValues(alpha: 0.015),
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (ctx, animation, secondary) => Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            width: width,
            height: height,
            child: _highlightPalette(location, ctx),
          ),
        ],
      ),
      transitionBuilder: (ctx, animation, secondary, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
          ),
          child: child,
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'clear') {
      await _clearHighlight(location);
    } else {
      await _applyHighlight(location, int.parse(action));
    }
  }

  Widget _highlightPalette(_SelectionLocation location, BuildContext ctx) {
    final selectedColor = location.existingGroupIds.length == 1
        ? _highlights
            .where(
              (highlight) =>
                  highlight.groupId == location.existingGroupIds.single,
            )
            .map((highlight) => highlight.colorIndex)
            .firstOrNull
        : null;
    return Material(
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            for (var i = 0; i < chatHighlightColors.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              _paletteColorButton(
                ctx,
                index: i,
                selected: selectedColor == i,
              ),
            ],
            if (location.existingGroupIds.isNotEmpty) ...[
              const SizedBox(width: 8),
              Container(
                width: 1,
                height: 22,
                color: const Color(0xFFE7E4DE),
              ),
              TextButton(
                key: const ValueKey('highlight-clear'),
                onPressed: () => Navigator.of(ctx).pop('clear'),
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: const Color(0xFF8A4A3D),
                ),
                child: const Text(
                  '清除',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _paletteColorButton(
    BuildContext ctx, {
    required int index,
    required bool selected,
  }) {
    return Tooltip(
      message: chatHighlightNames[index],
      child: InkWell(
        key: ValueKey('highlight-color-$index'),
        customBorder: const CircleBorder(),
        onTap: () => Navigator.of(ctx).pop('$index'),
        child: Container(
          width: 30,
          height: 30,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? AppTheme.cycleAccent : const Color(0xFFDDD8CE),
              width: selected ? 2 : 1,
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: chatHighlightColors[index],
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _applyHighlight(
    _SelectionLocation location,
    int colorIndex,
  ) async {
    final sessionId = _sessionId;
    if (sessionId == null || !mounted) return;
    if (location.existingGroupIds.length == 1) {
      await ChatStorage.instance.updateHighlightColor(
        location.existingGroupIds.single,
        colorIndex,
      );
      await _loadHighlights();
      return;
    }

    final segments = location.document.splitRange(location.range);
    if (segments.isEmpty) {
      _showSnack('这段文字里没有可高亮的内容');
      return;
    }
    final now = DateTime.now();
    final groupId = 'hl_${now.microsecondsSinceEpoch}';
    final messageHighlights = _highlights
        .where((highlight) => highlight.messageId == location.messageId)
        .toList();
    final rebuilt = <ChatHighlight>[];
    for (final existing in messageHighlights) {
      final pieces = subtractTextRanges(
        TextRange(start: existing.startOffset, end: existing.endOffset),
        segments,
      );
      for (final piece in pieces) {
        rebuilt.add(existing.copyWith(
          startOffset: piece.start,
          endOffset: piece.end,
          quote: location.document.textFor(piece),
        ));
      }
    }
    for (final segment in segments) {
      rebuilt.add(ChatHighlight(
        groupId: groupId,
        sessionId: sessionId,
        messageId: location.messageId,
        startOffset: segment.start,
        endOffset: segment.end,
        quote: location.document.textFor(segment),
        colorIndex: colorIndex,
        createdAt: now,
      ));
    }
    await ChatStorage.instance.replaceHighlightsForMessage(
      sessionId: sessionId,
      messageId: location.messageId,
      highlights: rebuilt,
    );
    await _loadHighlights();
  }

  Future<void> _clearHighlight(_SelectionLocation location) async {
    if (location.existingGroupIds.isEmpty) return;
    for (final groupId in location.existingGroupIds) {
      await ChatStorage.instance.deleteHighlightsByGroup(groupId);
    }
    await _loadHighlights();
  }

  Future<void> _showMarkerActions(ChatScrollMarker marker) async {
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
                  '这段荧光笔',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.cycleTextNavy,
                  ),
                ),
              ),
            ),
            for (var i = 0; i < chatHighlightColors.length; i++)
              ListTile(
                key: ValueKey('marker-color-$i'),
                leading: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: chatHighlightColors[i],
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: const Color(0xFFDDD8CE)),
                  ),
                ),
                title: Text('换成${chatHighlightNames[i]}'),
                onTap: () => Navigator.of(ctx).pop('color:$i'),
              ),
            ListTile(
              key: const ValueKey('marker-delete'),
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: Color(0xFFB54A3A),
              ),
              title: const Text(
                '删除这组高亮',
                style: TextStyle(color: Color(0xFFB54A3A)),
              ),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'delete') {
      await ChatStorage.instance.deleteHighlightsByGroup(
        marker.highlight.groupId,
      );
    } else if (action.startsWith('color:')) {
      await ChatStorage.instance.updateHighlightColor(
        marker.highlight.groupId,
        int.parse(action.substring('color:'.length)),
      );
    }
    await _loadHighlights();
  }

  /// 选中文字后的菜单：复制 / 存为新想法 / 追加到原想法 / 荧光笔。
  Widget _buildContextMenu(BuildContext context, SelectableRegionState state) {
    final preservesFormat = _rawMarkdownForSelection(_selectedText) != null;
    final highlightLocation = _locateSelection(state);
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: [
        ContextMenuButtonItem(
          label: preservesFormat ? '复制（保留格式）' : '复制',
          onPressed: () {
            ContextMenuController.removeAny();
            _copySelection(_selectedText);
          },
        ),
        ContextMenuButtonItem(
          label: preservesFormat ? '存为新想法（保留格式）' : '存为新想法',
          onPressed: () {
            ContextMenuController.removeAny();
            _saveSelection(_selectedText);
          },
        ),
        if (widget.captureId != null)
          ContextMenuButtonItem(
            label: '追加到原想法',
            onPressed: () {
              ContextMenuController.removeAny();
              _appendSelection(_selectedText);
            },
          ),
        if (highlightLocation != null)
          ContextMenuButtonItem(
            label: '荧光笔',
            onPressed: () {
              ContextMenuController.removeAny();
              _openHighlightPalette(highlightLocation);
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    _scheduleRailRefresh();
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScrollNotification,
                  child: SelectionArea(
                    onSelectionChanged: (content) =>
                        _selectedText = content?.plainText ?? '',
                    contextMenuBuilder: _buildContextMenu,
                    child: SingleChildScrollView(
                      controller: _scrollCtrl,
                      child: Padding(
                        key: _contentKey,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _contextCard(theme),
                            if (_messages.isEmpty) _hintCard(theme),
                            for (var i = 0; i < _messages.length; i++)
                              _messageCard(_messages[i], theme, i),
                            if (_sending) const _LoadingCard(),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                bottom: 0,
                right: 0,
                child: ChatScrollRail(
                  controller: _scrollCtrl,
                  markers: _railMarkers,
                  onSeekFraction: _seekFraction,
                  onMarkerTap: _jumpToMarker,
                  onMarkerLongPress: _showMarkerActions,
                ),
              ),
              Positioned(
                right: 28,
                bottom: 14,
                child: IgnorePointer(
                  ignoring: !_showBackToBottom,
                  child: AnimatedOpacity(
                    key: const ValueKey('chat-back-to-bottom-fade'),
                    opacity: _showBackToBottom ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: AnimatedScale(
                      scale: _showBackToBottom ? 1 : 0.92,
                      duration: const Duration(milliseconds: 180),
                      child: Material(
                        key: const ValueKey('chat-back-to-bottom'),
                        color: Colors.white,
                        elevation: 3,
                        shadowColor: Colors.black.withValues(alpha: 0.15),
                        shape: const StadiumBorder(
                          side: BorderSide(color: Color(0xFFE7E4DE)),
                        ),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: _animateToBottom,
                          child: const Padding(
                            padding: EdgeInsets.fromLTRB(12, 8, 14, 8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.arrow_downward_rounded,
                                  size: 16,
                                  color: AppTheme.cycleAccent,
                                ),
                                SizedBox(width: 5),
                                Text(
                                  '回到底部',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.cycleTextNavy,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_error != null) _errorBar(theme),
        _inputBar(theme),
      ],
    );
  }

  Widget _contextCard(ThemeData theme) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7E6),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.orbCore.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.push_pin_outlined,
                  size: 14, color: AppTheme.orbCore),
              const SizedBox(width: 5),
              Text(
                widget.contextLabel,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.orbCore,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.initialContext,
            style: const TextStyle(
              fontSize: 14,
              height: 1.5,
              color: AppTheme.cycleTextNavy,
            ),
          ),
        ],
      ),
    );
  }

  Widget _hintCard(ThemeData theme) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '用「${widget.persona.name}」拓展这条想法',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppTheme.cycleTextNavy,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '也可以直接输入你的问题',
            style: TextStyle(fontSize: 12, color: theme.colorScheme.outline),
          ),
          const SizedBox(height: 10),
          if (_hasKey)
            FilledButton.icon(
              onPressed: () => _send('请用你的思维模型，帮我扩展、深化上面这段想法，并给出你的洞察。'),
              style:
                  FilledButton.styleFrom(backgroundColor: AppTheme.cycleAccent),
              icon: const Icon(Icons.lightbulb_outline, size: 16),
              label: const Text('帮我拓展'),
            )
          else
            FilledButton(
              onPressed: _goSettings,
              style:
                  FilledButton.styleFrom(backgroundColor: AppTheme.cycleAccent),
              child: const Text('去配置 Key'),
            ),
        ],
      ),
    );
  }

  Widget _messageCard(_ChatMessage m, ThemeData theme, int index) {
    final isUser = m.role == 'user';
    final labelColor = isUser ? AppTheme.cycleAccent : AppTheme.orbCore;
    final messageHighlights = m.id == null
        ? const <ChatHighlight>[]
        : _highlights
            .where((highlight) => highlight.messageId == m.id)
            .toList(growable: false);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isUser ? const Color(0xFFF2F4FF) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isUser
              ? AppTheme.cycleAccent.withValues(alpha: 0.22)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isUser ? Icons.person_outline : widget.persona.icon,
                size: 13,
                color: labelColor,
              ),
              const SizedBox(width: 5),
              Text(
                isUser ? '你' : widget.persona.name,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: labelColor,
                ),
              ),
              const Spacer(),
              PopupMenuButton<String>(
                tooltip: isUser ? '消息操作' : '保留格式操作',
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  size: 18,
                  color: Color(0xFF9A968F),
                ),
                onSelected: (value) {
                  if (isUser) {
                    if (value == 'edit') {
                      _editMessage(index);
                    } else {
                      _copySelection(m.text);
                    }
                    return;
                  }
                  switch (value) {
                    case 'copy':
                      _copySelection(m.text);
                      break;
                    case 'save':
                      _saveSelection(m.text);
                      break;
                    case 'append':
                      _appendSelection(m.text);
                      break;
                  }
                },
                itemBuilder: (_) => isUser
                    ? const [
                        PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 19),
                              SizedBox(width: 10),
                              Text('编辑并重新发送'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'copy',
                          child: Text('复制整条消息'),
                        ),
                      ]
                    : [
                        const PopupMenuItem(
                          value: 'copy',
                          child: Text('复制 Markdown'),
                        ),
                        const PopupMenuItem(
                          value: 'save',
                          child: Text('存为新想法（保留格式）'),
                        ),
                        if (widget.captureId != null)
                          const PopupMenuItem(
                            value: 'append',
                            child: Text('追加到原想法（保留格式）'),
                          ),
                      ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          KeyedSubtree(
            key: _bodyKey(index),
            child: messageHighlights.isEmpty
                ? (isUser
                    ? Text(
                        m.text,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.55,
                          color: AppTheme.cycleTextNavy,
                        ),
                      )
                    : MarkdownBody(
                        data: m.text,
                        selectable: false,
                        softLineBreak: true,
                        styleSheet: _mdStyle(theme),
                      ))
                : (isUser
                    ? ChatUserText(
                        text: m.text,
                        highlights: messageHighlights,
                      )
                    : ChatMarkdownBody(
                        data: m.text,
                        highlights: messageHighlights,
                      )),
          ),
        ],
      ),
    );
  }

  MarkdownStyleSheet _mdStyle(ThemeData theme) {
    final base = MarkdownStyleSheet.fromTheme(theme);
    return base.copyWith(
      p: const TextStyle(
          fontSize: 14, height: 1.55, color: AppTheme.cycleTextNavy),
      a: const TextStyle(
        color: AppTheme.cycleAccent,
        decoration: TextDecoration.underline,
      ),
      code: const TextStyle(
        fontSize: 13,
        fontFamily: 'monospace',
        color: Color(0xFF4A4458),
        backgroundColor: Color(0xFFF1EFF5),
      ),
      codeblockDecoration: BoxDecoration(
        color: const Color(0xFFF6F5F1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE7E4DE)),
      ),
      blockquote: const TextStyle(
        fontSize: 14,
        height: 1.5,
        color: Color(0xFF6B675F),
      ),
      blockquoteDecoration: BoxDecoration(
        color: const Color(0xFFF6F6F3),
        border: const Border(
            left: BorderSide(color: AppTheme.cycleAccent, width: 3)),
        borderRadius: BorderRadius.circular(6),
      ),
      h1: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: AppTheme.cycleTextNavy,
      ),
      h2: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: AppTheme.cycleTextNavy,
      ),
      h3: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: AppTheme.cycleTextNavy,
      ),
      listBullet: const TextStyle(fontSize: 14, color: AppTheme.cycleTextNavy),
      tableBorder: TableBorder.all(color: const Color(0xFFE7E4DE), width: 0.5),
      tableHead: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: AppTheme.cycleTextNavy,
      ),
      tableBody: const TextStyle(fontSize: 13, color: AppTheme.cycleTextNavy),
      tableCellsPadding:
          const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      tableCellsDecoration: const BoxDecoration(color: Colors.white),
    );
  }

  Widget _errorBar(ThemeData theme) {
    return Container(
      width: double.infinity,
      color: theme.colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 16, color: theme.colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _error!,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
            ),
          ),
          TextButton(
            onPressed: _retryLast,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _inputBar(ThemeData theme) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: _hasKey ? '继续追问…' : '先去配置 API Key',
                isDense: true,
                filled: true,
                fillColor: theme.colorScheme.surface,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            onPressed: _sending ? null : () => _send(),
            style: IconButton.styleFrom(backgroundColor: AppTheme.cycleAccent),
            icon: Icon(
              _sending ? Icons.hourglass_top : Icons.arrow_upward,
              size: 20,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectionLocation {
  const _SelectionLocation({
    required this.messageIndex,
    required this.messageId,
    required this.range,
    required this.document,
    required this.anchor,
    required this.anchorInside,
    required this.existingGroupIds,
  });

  final int messageIndex;
  final int messageId;
  final TextRange range;
  final ChatMarkdownDocument document;
  final Offset anchor;
  final bool anchorInside;
  final Set<String> existingGroupIds;
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: const Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 12),
          Text('正在思考…',
              style: TextStyle(fontSize: 13, color: Color(0xFF9A968F))),
        ],
      ),
    );
  }
}
