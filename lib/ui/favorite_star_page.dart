import 'dart:math';

import 'package:flutter/material.dart';

import '../models/capture_item.dart';
import '../models/capture_tag.dart';
import '../models/favorite_graph.dart';
import '../services/capture_storage.dart';
import '../services/favorite_layout.dart';
import '../services/favorite_sort.dart';
import '../theme/app_theme.dart';
import 'capture_card.dart';
import 'capture_markdown.dart';
import 'capture_tags.dart';

enum _FavoriteView { graph, list }

/// 收藏灵感的星图画布，并提供完整清单作为无障碍与可检索回退。
class FavoriteStarPage extends StatefulWidget {
  const FavoriteStarPage({
    super.key,
    required this.items,
    required this.tags,
    required this.onOpenCapture,
    required this.onToggleFavorite,
  });

  final List<CaptureItem> items;
  final List<CaptureTag> tags;
  final Future<void> Function(CaptureItem item) onOpenCapture;
  final Future<void> Function(CaptureItem item) onToggleFavorite;

  @override
  State<FavoriteStarPage> createState() => _FavoriteStarPageState();
}

class _FavoriteStarPageState extends State<FavoriteStarPage> {
  final TransformationController _transform = TransformationController();
  FavoriteGraph _graph = FavoriteGraph.empty;
  _FavoriteView _view = _FavoriteView.graph;
  bool _loading = true;
  bool _arrangeMode = false;
  bool _fitPending = true;
  FavoriteListSort _listSort = FavoriteListSort.favoritedAt;
  int? _linkFrom;
  Offset? _linkPoint;
  int? _hoverTarget;
  final Map<int, Offset> _dirtyPositions = {};

  List<CaptureItem> get _favorites =>
      widget.items.where((e) => e.isFavorite).toList(growable: false);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant FavoriteStarPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds =
        oldWidget.items.where((e) => e.isFavorite).map((e) => e.id).join(',');
    final newIds =
        widget.items.where((e) => e.isFavorite).map((e) => e.id).join(',');
    if (oldIds != newIds) _load();
  }

  Future<void> _load() async {
    if (_dirtyPositions.isNotEmpty) await _flushDirtyPositions();
    final graph = await CaptureStorage.instance.loadFavoriteGraph();
    final favorites = _favorites;
    if (favorites.isEmpty) {
      if (mounted) {
        setState(() {
          _graph = graph;
          _loading = false;
        });
      }
      return;
    }
    final savedLayoutVersion =
        int.tryParse(await CaptureStorage.instance.getMeta(
                  'favorite_layout_version',
                ) ??
                '') ??
            0;
    final needsReflow = FavoriteLayout.needsInitialReflow(
      savedVersion: savedLayoutVersion,
      nodes: graph.nodes.values,
    );
    final placed = needsReflow
        ? FavoriteLayout.arrange(favorites, widget.tags)
        : FavoriteLayout.placeMissing(graph, favorites, widget.tags);
    final nodes = <int, FavoriteNode>{
      for (final entry in placed.entries)
        entry.key: FavoriteNode(captureId: entry.key, position: entry.value),
    };
    final next = FavoriteGraph(nodes: nodes, links: graph.links);
    await CaptureStorage.instance.saveFavoritePositions(placed);
    if (savedLayoutVersion < FavoriteLayout.layoutVersion) {
      await CaptureStorage.instance.setMeta(
        'favorite_layout_version',
        '${FavoriteLayout.layoutVersion}',
      );
    }
    if (mounted) {
      setState(() {
        _graph = next;
        _loading = false;
        if (needsReflow) _fitPending = true;
      });
    }
  }

  Future<void> _autoArrange() async {
    final favorites = _favorites;
    if (favorites.isEmpty) return;
    final placed = FavoriteLayout.arrange(favorites, widget.tags);
    await CaptureStorage.instance.saveFavoritePositions(placed);
    _dirtyPositions.clear();
    await CaptureStorage.instance.setMeta(
      'favorite_layout_version',
      '${FavoriteLayout.layoutVersion}',
    );
    if (mounted) setState(() => _fitPending = true);
    await _load();
  }

  Future<void> _toggleArrangeMode() async {
    if (_arrangeMode) await _flushDirtyPositions();
    if (!mounted) return;
    setState(() {
      _arrangeMode = !_arrangeMode;
      _linkFrom = null;
      _linkPoint = null;
      _hoverTarget = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final favorites = _favorites;
    return Column(
      children: [
        _toolbar(favorites.length),
        if (_arrangeMode)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: AppTheme.cycleAccent.withValues(alpha: 0.08),
            child: const Text(
              '整理模式：拖动节点调整位置，点击连线中点可删除',
              style: TextStyle(fontSize: 12, color: Color(0xFF4D6194)),
            ),
          ),
        Expanded(
          child: favorites.isEmpty
              ? _empty()
              : _view == _FavoriteView.graph
                  ? _graphView(favorites)
                  : _listView(favorites),
        ),
      ],
    );
  }

  Widget _toolbar(int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 12, 6),
      child: Row(
        children: [
          Text(
            _view == _FavoriteView.graph ? '灵感星图' : '收藏清单',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppTheme.cycleTextNavy,
                ),
          ),
          const SizedBox(width: 6),
          Text('$count',
              style: const TextStyle(fontSize: 12, color: Color(0xFF8A857D))),
          const Spacer(),
          if (_view == _FavoriteView.graph)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '自动整理',
                  onPressed: count == 0 ? null : _autoArrange,
                  icon: const Icon(
                    Icons.auto_awesome_motion_rounded,
                    color: Color(0xFF706B64),
                  ),
                ),
                IconButton(
                  tooltip: _arrangeMode ? '退出整理' : '整理星图',
                  onPressed: count == 0 ? null : _toggleArrangeMode,
                  icon: Icon(
                    _arrangeMode
                        ? Icons.check_circle_rounded
                        : Icons.open_with_rounded,
                    color: _arrangeMode
                        ? AppTheme.cycleAccent
                        : const Color(0xFF706B64),
                  ),
                ),
              ],
            ),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                _viewButton('星图', Icons.hub_outlined, _FavoriteView.graph),
                _viewButton('清单', Icons.view_list_outlined, _FavoriteView.list),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _viewButton(String label, IconData icon, _FavoriteView value) {
    final active = _view == value;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () async {
        if (_arrangeMode) await _flushDirtyPositions();
        if (!mounted) return;
        setState(() {
          _view = value;
          _arrangeMode = false;
          _linkFrom = null;
          _linkPoint = null;
          _hoverTarget = null;
        });
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 58),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 15,
                color: active ? AppTheme.cycleAccent : const Color(0xFF8A857D)),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color:
                    active ? AppTheme.cycleTextNavy : const Color(0xFF8A857D),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _graphView(List<CaptureItem> favorites) {
    final byId = {
      for (final item in favorites)
        if (item.id != null) item.id!: item
    };
    final nodes = _graph.nodes.values
        .where((e) => byId.containsKey(e.captureId))
        .toList()
      ..sort((a, b) => a.captureId.compareTo(b.captureId));
    return LayoutBuilder(
      builder: (context, constraints) {
        _scheduleFit(constraints.biggest);
        return Stack(
          children: [
            InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              panEnabled: !_arrangeMode,
              scaleEnabled: !_arrangeMode,
              minScale: 0.35,
              maxScale: 2.4,
              boundaryMargin: const EdgeInsets.all(500),
              child: SizedBox(
                width: FavoriteLayout.canvasSize,
                height: FavoriteLayout.canvasSize,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _StarPainter(
                          nodes: _graph.nodes,
                          links: _graph.links,
                          dragFrom: _linkFrom,
                          dragPoint: _linkPoint,
                          hoverTarget: _hoverTarget,
                        ),
                      ),
                    ),
                    for (final node in nodes)
                      Positioned(
                        key: ValueKey('star-node-${node.captureId}'),
                        left: node.position.dx - 86,
                        top: node.position.dy - 52,
                        child: _node(byId[node.captureId]!, node),
                      ),
                    if (_arrangeMode)
                      for (final link in _graph.links)
                        if (_deletePosition(link) case final point?)
                          Positioned(
                            left: point.dx - 24,
                            top: point.dy - 24,
                            child: Tooltip(
                              message: '删除这条连线',
                              child: SizedBox(
                                width: 48,
                                height: 48,
                                child: IconButton(
                                  onPressed: () => _deleteLink(link),
                                  icon: Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: const Color(0xFFD8D5CF)),
                                      boxShadow: const [
                                        BoxShadow(
                                            color: Color(0x18000000),
                                            blurRadius: 6),
                                      ],
                                    ),
                                    child: const Icon(Icons.close,
                                        size: 14, color: Color(0xFF8A5A62)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 14,
              right: 14,
              bottom: 12,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.88),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: Colors.black.withValues(alpha: 0.06)),
                    ),
                    child: Text(
                      _arrangeMode
                          ? '拖动节点整理位置，关系会保留'
                          : '双指缩放 · 拖动空白平移 · 长按节点拖到另一节点连线',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF706B64)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _scheduleFit(Size viewport) {
    if (!_fitPending || viewport.isEmpty) return;
    _fitPending = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _graph.nodes.isEmpty) return;
      final fitted = FavoriteLayout.viewportFor(
        _graph.nodes.values,
        viewport,
        focus: _latestFavoritePosition(),
      );
      _transform.value = Matrix4.identity()
        ..setEntry(0, 0, fitted.scale)
        ..setEntry(1, 1, fitted.scale)
        ..setEntry(0, 3, fitted.translation.dx)
        ..setEntry(1, 3, fitted.translation.dy);
    });
  }

  Offset? _latestFavoritePosition() {
    CaptureItem? latest;
    for (final item in _favorites) {
      if (item.favoriteAt == null) continue;
      if (latest == null || item.favoriteAt!.isAfter(latest.favoriteAt!)) {
        latest = item;
      }
    }
    final id = latest?.id;
    return id == null ? null : _graph.nodes[id]?.position;
  }

  Widget _node(CaptureItem item, FavoriteNode node) {
    final accent =
        item.tags.isEmpty ? const Color(0xFFE85D75) : tagColor(item.tags.first);
    final hovered = _hoverTarget == node.captureId;
    final card = AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      width: 172,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: hovered
              ? accent
              : accent.withValues(alpha: _arrangeMode ? 0.48 : 0.24),
          width: hovered ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: hovered ? 0.30 : 0.16),
            blurRadius: hovered ? 28 : 18,
            spreadRadius: hovered ? 5 : 1,
          ),
          const BoxShadow(
              color: Color(0x12000000), blurRadius: 8, offset: Offset(0, 3)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration:
                    BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(
                relativeTime(item.favoriteAt ?? item.capturedAt),
                style: const TextStyle(fontSize: 10, color: Color(0xFF8A857D)),
              ),
              const Spacer(),
              const Icon(Icons.favorite_rounded,
                  size: 11, color: Color(0xFFE85D75)),
            ],
          ),
          const SizedBox(height: 6),
          CaptureMarkdownPreview(
            item.content,
            maxLines: 3,
            style: const TextStyle(
              fontSize: 13,
              height: 1.38,
              color: AppTheme.cycleTextNavy,
            ),
          ),
          if (item.favoriteNote case final note? when note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              note,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10, height: 1.35, color: Color(0xFF8A5A62)),
            ),
          ],
          if (item.tags.isNotEmpty) ...[
            const SizedBox(height: 7),
            CaptureTagBadges(tags: item.tags, max: 2),
          ],
        ],
      ),
    );

    if (_arrangeMode) {
      return Semantics(
        button: true,
        label: '${item.content}，灵感节点，拖动调整位置',
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerMove: (event) => _moveNode(node, event.localDelta),
          onPointerUp: (_) => _finishMove(node),
          onPointerCancel: (_) => _finishMove(node),
          child: card,
        ),
      );
    }

    return Semantics(
      button: true,
      label: '${item.content}，灵感节点',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onOpenCapture(item),
        onLongPressStart: (_) => setState(() {
          _linkFrom = node.captureId;
          _linkPoint = node.position;
        }),
        onLongPressMoveUpdate: (details) => _updateLinkDrag(node, details),
        onLongPressEnd: (_) => _finishLinkDrag(),
        onLongPressCancel: _cancelLinkDrag,
        child: card,
      ),
    );
  }

  void _updateLinkDrag(FavoriteNode from, LongPressMoveUpdateDetails details) {
    final point = from.position + details.localPosition - const Offset(86, 52);
    int? target;
    var best = double.infinity;
    for (final node in _graph.nodes.values) {
      if (node.captureId == from.captureId) continue;
      final distance = (node.position - point).distance;
      if (distance < 125 && distance < best) {
        best = distance;
        target = node.captureId;
      }
    }
    setState(() {
      _linkPoint = point;
      _hoverTarget = target;
    });
  }

  Future<void> _finishLinkDrag() async {
    final from = _linkFrom;
    final to = _hoverTarget;
    setState(() {
      _linkFrom = null;
      _linkPoint = null;
      _hoverTarget = null;
    });
    if (from == null || to == null) return;
    final error = _graph.validateNewLink(from, to);
    if (error != null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error)));
      }
      return;
    }
    await CaptureStorage.instance.addFavoriteLink(
      fromCaptureId: from,
      toCaptureId: to,
    );
    await _load();
  }

  void _cancelLinkDrag() {
    setState(() {
      _linkFrom = null;
      _linkPoint = null;
      _hoverTarget = null;
    });
  }

  void _moveNode(FavoriteNode node, Offset delta) {
    final current = _graph.nodes[node.captureId];
    if (current == null) return;
    final position = Offset(
      (current.position.dx + delta.dx)
          .clamp(86.0, FavoriteLayout.canvasSize - 86.0),
      (current.position.dy + delta.dy)
          .clamp(52.0, FavoriteLayout.canvasSize - 52.0),
    );
    setState(() {
      _graph = _graph.upsertNode(current.copyWith(position: position));
    });
    _dirtyPositions[node.captureId] = position;
  }

  Future<void> _finishMove(FavoriteNode node) async {
    final current = _graph.nodes[node.captureId];
    if (current == null) return;
    await CaptureStorage.instance
        .saveFavoritePosition(node.captureId, current.position);
    _dirtyPositions.remove(node.captureId);
  }

  Future<void> _flushDirtyPositions() async {
    if (_dirtyPositions.isEmpty) return;
    final snapshot = Map<int, Offset>.of(_dirtyPositions);
    await CaptureStorage.instance.saveFavoritePositions(snapshot);
    for (final entry in snapshot.entries) {
      if (_dirtyPositions[entry.key] == entry.value) {
        _dirtyPositions.remove(entry.key);
      }
    }
  }

  Future<void> _deleteLink(FavoriteLink link) async {
    await CaptureStorage.instance.deleteFavoriteLink(
      fromCaptureId: link.fromCaptureId,
      toCaptureId: link.toCaptureId,
    );
    await _load();
  }

  Offset? _deletePosition(FavoriteLink link) {
    final from = _graph.nodes[link.fromCaptureId]?.position;
    final to = _graph.nodes[link.toCaptureId]?.position;
    if (from == null || to == null) return null;
    return _curveMidpoint(from, to);
  }

  Widget _listView(List<CaptureItem> favorites) {
    final sorted = sortFavoriteItems(favorites, _listSort);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '${favorites.length} 条收藏',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF706B64)),
                  ),
                  const Spacer(),
                  _sortControl(),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                _listSort == FavoriteListSort.capturedAt
                    ? '按灵感生成时间，最新在前'
                    : '按收藏时间，最新在前',
                style: const TextStyle(fontSize: 11, color: Color(0xFF8A857D)),
              ),
            ],
          ),
        ),
        for (final item in sorted)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CaptureCard(
                  item: item,
                  onTap: () => widget.onOpenCapture(item),
                  onFavoritePressed: () => widget.onToggleFavorite(item),
                ),
                if (_listSort == FavoriteListSort.favoritedAt &&
                    item.favoriteAt != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: Row(
                      children: [
                        const Icon(Icons.favorite_border_rounded,
                            size: 13, color: Color(0xFFE85D75)),
                        const SizedBox(width: 6),
                        Text(
                          '收藏于 ${relativeTime(item.favoriteAt!)}',
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFF8A857D)),
                        ),
                      ],
                    ),
                  ),
                if (item.favoriteNote case final note? when note.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.favorite_rounded,
                            size: 13, color: Color(0xFFE85D75)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            note,
                            style: const TextStyle(
                                fontSize: 12,
                                height: 1.45,
                                color: Color(0xFF8A5A62)),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _sortControl() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _sortOption('生成时间', FavoriteListSort.capturedAt),
          _sortOption('收藏时间', FavoriteListSort.favoritedAt),
        ],
      ),
    );
  }

  Widget _sortOption(String label, FavoriteListSort sort) {
    final active = _listSort == sort;
    return Semantics(
      button: true,
      selected: active,
      label: '按$label排序',
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => setState(() => _listSort = sort),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minWidth: 86, minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: active
                  ? AppTheme.cycleAccent.withValues(alpha: 0.18)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.check_rounded,
                size: 13,
                color: active ? AppTheme.cycleAccent : Colors.transparent,
              ),
              const SizedBox(width: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color:
                      active ? AppTheme.cycleTextNavy : const Color(0xFF8A857D),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(30, 90, 30, 30),
      children: [
        Icon(Icons.hub_outlined,
            size: 58, color: AppTheme.cycleAccent.withValues(alpha: 0.55)),
        const SizedBox(height: 16),
        const Center(
          child: Text(
            '还没有收藏的灵感',
            style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTheme.cycleTextNavy),
          ),
        ),
        const SizedBox(height: 7),
        const Center(
          child: Text(
            '回到瀑布流，点卡片右上角的爱心。\n它们会在星图里重新长成脉络。',
            textAlign: TextAlign.center,
            style:
                TextStyle(fontSize: 13, height: 1.6, color: Color(0xFF8A857D)),
          ),
        ),
      ],
    );
  }
}

Offset _curveControl(Offset from, Offset to) {
  final delta = to - from;
  final distance = delta.distance;
  if (distance == 0) return from;
  final perpendicular = Offset(-delta.dy, delta.dx) / distance;
  return (from + to) / 2 + perpendicular * min(42.0, distance * 0.18);
}

Offset _curveMidpoint(Offset from, Offset to) {
  final control = _curveControl(from, to);
  return from * 0.25 + control * 0.5 + to * 0.25;
}

class _StarPainter extends CustomPainter {
  _StarPainter({
    required this.nodes,
    required this.links,
    required this.dragFrom,
    required this.dragPoint,
    required this.hoverTarget,
  });

  final Map<int, FavoriteNode> nodes;
  final List<FavoriteLink> links;
  final int? dragFrom;
  final Offset? dragPoint;
  final int? hoverTarget;

  @override
  void paint(Canvas canvas, Size size) {
    final dot = Paint()..color = const Color(0xFFD9D5CD);
    for (var x = 14.0; x < size.width; x += 28) {
      for (var y = 14.0; y < size.height; y += 28) {
        canvas.drawCircle(Offset(x, y), 1.05, dot);
      }
    }

    final halo = Paint()
      ..color = const Color(0xF2FFFDF8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.4
      ..strokeCap = StrokeCap.round;
    final line = Paint()
      ..color = const Color(0xD95C80E5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    for (final link in links) {
      final from = nodes[link.fromCaptureId]?.position;
      final to = nodes[link.toCaptureId]?.position;
      if (from == null || to == null) continue;
      _drawCurve(canvas, from, to, halo, arrow: false);
    }
    for (final link in links) {
      final from = nodes[link.fromCaptureId]?.position;
      final to = nodes[link.toCaptureId]?.position;
      if (from == null || to == null) continue;
      _drawCurve(canvas, from, to, line, arrow: true);
    }

    final from = dragFrom == null ? null : nodes[dragFrom]?.position;
    final point = dragPoint;
    if (from != null && point != null) {
      final preview = Paint()
        ..color = const Color(0xAA5C80E5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round;
      _drawCurve(canvas, from, point, preview, arrow: false);
    }
    final target = hoverTarget == null ? null : nodes[hoverTarget]?.position;
    if (target != null) {
      canvas.drawCircle(
        target,
        54,
        Paint()
          ..color = const Color(0x335C80E5)
          ..style = PaintingStyle.fill,
      );
    }
  }

  void _drawCurve(
    Canvas canvas,
    Offset from,
    Offset to,
    Paint paint, {
    required bool arrow,
  }) {
    final control = _curveControl(from, to);
    final path = Path()
      ..moveTo(from.dx, from.dy)
      ..quadraticBezierTo(control.dx, control.dy, to.dx, to.dy);
    canvas.drawPath(path, paint);
    if (!arrow) return;
    final direction = to - control;
    if (direction.distance == 0) return;
    final unit = direction / direction.distance;
    final perpendicular = Offset(-unit.dy, unit.dx);
    final tip = to - unit * min(94.0, (to - from).distance * 0.24);
    final left = tip - unit * 9 + perpendicular * 4;
    final right = tip - unit * 9 - perpendicular * 4;
    final arrowPath = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy)
      ..close();
    canvas.drawPath(arrowPath, Paint()..color = const Color(0xD95C80E5));
  }

  @override
  bool shouldRepaint(covariant _StarPainter oldDelegate) {
    return oldDelegate.nodes != nodes ||
        oldDelegate.links != links ||
        oldDelegate.dragFrom != dragFrom ||
        oldDelegate.dragPoint != dragPoint ||
        oldDelegate.hoverTarget != hoverTarget;
  }
}
