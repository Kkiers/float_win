import 'dart:ui';

/// A saved position for a favourite node in the star-map canvas.
class FavoriteNode {
  const FavoriteNode({required this.captureId, required this.position});

  final int captureId;
  final Offset position;

  FavoriteNode copyWith({Offset? position}) {
    return FavoriteNode(
      captureId: captureId,
      position: position ?? this.position,
    );
  }
}

/// Directed relation between two favourite captures.
class FavoriteLink {
  const FavoriteLink({
    required this.fromCaptureId,
    required this.toCaptureId,
    required this.createdAt,
  });

  final int fromCaptureId;
  final int toCaptureId;
  final DateTime createdAt;
}

/// In-memory graph with validation for the star-map editor.
///
/// Multiple parents are allowed, but self-links, duplicates, and cycles are
/// rejected so the graph remains understandable when it grows.
class FavoriteGraph {
  const FavoriteGraph({required this.nodes, required this.links});

  final Map<int, FavoriteNode> nodes;
  final List<FavoriteLink> links;

  static const empty = FavoriteGraph(nodes: {}, links: []);

  FavoriteGraph copyWith({
    Map<int, FavoriteNode>? nodes,
    List<FavoriteLink>? links,
  }) {
    return FavoriteGraph(
        nodes: nodes ?? this.nodes, links: links ?? this.links);
  }

  FavoriteLink? linkBetween(int from, int to) {
    for (final link in links) {
      if (link.fromCaptureId == from && link.toCaptureId == to) return link;
    }
    return null;
  }

  String? validateNewLink(int from, int to) {
    if (from == to) return '不能连接到自身';
    if (!nodes.containsKey(from) || !nodes.containsKey(to)) {
      return '其中一个灵感已不在收藏中';
    }
    if (linkBetween(from, to) != null) return '这条关系已经存在';
    if (_reaches(start: to, target: from)) return '这会让关系形成环';
    return null;
  }

  FavoriteGraph addLink(FavoriteLink link) {
    final error = validateNewLink(link.fromCaptureId, link.toCaptureId);
    if (error != null) return this;
    return FavoriteGraph(nodes: nodes, links: [...links, link]);
  }

  FavoriteGraph removeLink(int from, int to) {
    return FavoriteGraph(
      nodes: nodes,
      links: links
          .where((l) => !(l.fromCaptureId == from && l.toCaptureId == to))
          .toList(),
    );
  }

  FavoriteGraph upsertNode(FavoriteNode node) {
    return FavoriteGraph(nodes: {...nodes, node.captureId: node}, links: links);
  }

  FavoriteGraph removeNode(int captureId) {
    return FavoriteGraph(
      nodes: {...nodes}..remove(captureId),
      links: links
          .where(
              (l) => l.fromCaptureId != captureId && l.toCaptureId != captureId)
          .toList(),
    );
  }

  List<FavoriteLink> linksFor(int captureId) {
    return links
        .where(
            (l) => l.fromCaptureId == captureId || l.toCaptureId == captureId)
        .toList();
  }

  bool _reaches({required int start, required int target}) {
    final visited = <int>{};
    final stack = <int>[start];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (current == target) return true;
      if (!visited.add(current)) continue;
      for (final link in links) {
        if (link.fromCaptureId == current) stack.add(link.toCaptureId);
      }
    }
    return false;
  }
}
