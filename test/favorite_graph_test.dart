import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/capture_tag.dart';
import 'package:float/models/favorite_graph.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/favorite_layout.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('FavoriteGraph 纯逻辑', () {
    FavoriteGraph graph() => const FavoriteGraph(
          nodes: {
            1: FavoriteNode(captureId: 1, position: Offset(10, 10)),
            2: FavoriteNode(captureId: 2, position: Offset(20, 20)),
            3: FavoriteNode(captureId: 3, position: Offset(30, 30)),
          },
          links: [],
        );

    test('拒绝自连、重复和成环连接', () {
      final base = graph();
      final self = base.addLink(FavoriteLink(
        fromCaptureId: 1,
        toCaptureId: 1,
        createdAt: DateTime(2026),
      ));
      expect(self.links, isEmpty);

      final first = base.addLink(FavoriteLink(
        fromCaptureId: 1,
        toCaptureId: 2,
        createdAt: DateTime(2026),
      ));
      final second = first.addLink(FavoriteLink(
        fromCaptureId: 2,
        toCaptureId: 3,
        createdAt: DateTime(2026),
      ));
      expect(second.validateNewLink(2, 1), isNotNull);
      expect(second.validateNewLink(1, 2), isNotNull);
      expect(second.validateNewLink(1, 3), isNull);
    });

    test('允许多个上游，删除节点同时移除关系', () {
      final g = graph()
          .addLink(FavoriteLink(
            fromCaptureId: 1,
            toCaptureId: 3,
            createdAt: DateTime(2026),
          ))
          .addLink(FavoriteLink(
            fromCaptureId: 2,
            toCaptureId: 3,
            createdAt: DateTime(2026),
          ));
      expect(g.links.length, 2);
      final removed = g.removeNode(1);
      expect(removed.nodes.containsKey(1), isFalse);
      expect(removed.links.length, 1);
      expect(removed.links.single.fromCaptureId, 2);
    });
  });

  group('收藏持久化', () {
    setUp(() async {
      CaptureStorage.instance.testDbPath = inMemoryDatabasePath;
      await CaptureStorage.instance.closeForTesting();
    });

    tearDown(() async {
      await CaptureStorage.instance.closeForTesting();
      CaptureStorage.instance.testDbPath = null;
    });

    test('保存坐标、连线并拒绝成环', () async {
      final ids = <int>[];
      for (var i = 1; i <= 3; i++) {
        ids.add(await CaptureStorage.instance.insert(
          CaptureItem(content: '灵感$i', capturedAt: DateTime(2026, 6, i)),
        ));
      }
      for (var i = 0; i < ids.length; i++) {
        await CaptureStorage.instance.setFavorite(
          ids[i],
          favorite: true,
          position: Offset(100.0 * i, 200.0 * i),
        );
      }
      await CaptureStorage.instance.saveFavoritePositions({
        ids[0]: const Offset(111, 222),
        ids[1]: const Offset(333, 444),
      });

      expect(
        await CaptureStorage.instance.addFavoriteLink(
          fromCaptureId: ids[0],
          toCaptureId: ids[1],
        ),
        isTrue,
      );
      expect(
        await CaptureStorage.instance.addFavoriteLink(
          fromCaptureId: ids[1],
          toCaptureId: ids[2],
        ),
        isTrue,
      );
      expect(
        await CaptureStorage.instance.addFavoriteLink(
          fromCaptureId: ids[2],
          toCaptureId: ids[0],
        ),
        isFalse,
      );
      expect(
        await CaptureStorage.instance.addFavoriteLink(
          fromCaptureId: ids[0],
          toCaptureId: ids[1],
        ),
        isFalse,
      );

      final graph = await CaptureStorage.instance.loadFavoriteGraph();
      expect(graph.nodes[ids[0]]!.position, const Offset(111, 222));
      expect(graph.nodes[ids[1]]!.position, const Offset(333, 444));
      expect(graph.links.length, 2);
    });

    test('取消收藏会删除节点与所有关联连线', () async {
      final a = await CaptureStorage.instance.insert(
        CaptureItem(content: 'a', capturedAt: DateTime(2026, 6, 1)),
      );
      final b = await CaptureStorage.instance.insert(
        CaptureItem(content: 'b', capturedAt: DateTime(2026, 6, 2)),
      );
      await CaptureStorage.instance.setFavorite(a, favorite: true);
      await CaptureStorage.instance.setFavorite(b, favorite: true);
      await CaptureStorage.instance
          .addFavoriteLink(fromCaptureId: a, toCaptureId: b);
      expect(
          await CaptureStorage.instance.getFavoriteLinksFor(a), hasLength(1));

      await CaptureStorage.instance.setFavorite(a, favorite: false);
      final graph = await CaptureStorage.instance.loadFavoriteGraph();
      expect(graph.nodes.containsKey(a), isFalse);
      expect(graph.links, isEmpty);
      expect(await CaptureStorage.instance.getFavoriteLinksFor(b), isEmpty);
    });
  });

  test('星图布局以收藏时间决定中心与向外顺序', () {
    final tag = CaptureTag.work.copyWith(id: 1);
    final earlyFavorite = CaptureItem(
      id: 1,
      content: '后来记录、先收藏',
      capturedAt: DateTime(2026, 8, 1),
      favoriteAt: DateTime(2026, 9, 1),
      tags: [tag],
    );
    final laterFavorite = CaptureItem(
      id: 2,
      content: '先记录、后收藏',
      capturedAt: DateTime(2026, 7, 1),
      favoriteAt: DateTime(2026, 9, 2),
      tags: [tag],
    );

    final positions = FavoriteLayout.arrange(
      [laterFavorite, earlyFavorite],
      [tag],
    );

    expect(positions[1], const Offset(1200, 1200));
    expect(positions[2], isNot(const Offset(1200, 1200)));
  });

  test('多收藏节点按标签分区，并保留足够的卡片间距', () {
    final tags = [
      CaptureTag.work.copyWith(id: 1),
      CaptureTag.business.copyWith(id: 2),
      CaptureTag.longTerm.copyWith(id: 3),
      CaptureTag.other.copyWith(id: 4),
    ];
    final favorites = List<CaptureItem>.generate(19, (index) {
      final tag = tags[index % tags.length];
      return CaptureItem(
        id: index + 1,
        content: '灵感 $index',
        capturedAt: DateTime(2026, 10, 1 + index),
        favoriteAt: DateTime(2026, 10, 20 + index),
        tags: [tag],
      );
    });

    final positions = FavoriteLayout.arrange(favorites, tags);
    final points = positions.values.toList();

    expect(points, hasLength(19));
    for (var i = 0; i < points.length; i++) {
      for (var j = i + 1; j < points.length; j++) {
        expect(
          (points[i] - points[j]).distance,
          greaterThanOrEqualTo(FavoriteLayout.minimumNodeDistance),
        );
      }
    }
    for (final point in points) {
      expect(point.dx, inInclusiveRange(104, FavoriteLayout.canvasSize - 104));
      expect(point.dy, inInclusiveRange(104, FavoriteLayout.canvasSize - 104));
    }
  });

  test('旧的拥挤坐标会被识别并触发重新布局', () {
    const cramped = [
      FavoriteNode(captureId: 1, position: Offset(700, 700)),
      FavoriteNode(captureId: 2, position: Offset(760, 720)),
    ];
    const spacious = [
      FavoriteNode(captureId: 1, position: Offset(400, 400)),
      FavoriteNode(captureId: 2, position: Offset(650, 400)),
    ];

    expect(FavoriteLayout.hasCrampedNodes(cramped), isTrue);
    expect(FavoriteLayout.hasCrampedNodes(spacious), isFalse);
    expect(
      FavoriteLayout.needsInitialReflow(savedVersion: 1, nodes: cramped),
      isTrue,
    );
    expect(
      FavoriteLayout.needsInitialReflow(savedVersion: 2, nodes: cramped),
      isFalse,
      reason: '布局版本写入后，用户手动摆近的位置不应再被覆盖',
    );
  });

  test('星图视野把中心节点放在视口中央，并让多节点缩放适配', () {
    final single = FavoriteLayout.viewportFor(
      [const FavoriteNode(captureId: 1, position: Offset(700, 700))],
      const Size(360, 600),
    );
    expect(single.scale, 1);
    expect(single.project(const Offset(700, 700)), const Offset(180, 300));

    final spread = FavoriteLayout.viewportFor(
      [
        const FavoriteNode(captureId: 1, position: Offset(500, 500)),
        const FavoriteNode(captureId: 2, position: Offset(900, 900)),
      ],
      const Size(360, 600),
    );
    expect(spread.scale, lessThan(1));
    expect(spread.scale,
        greaterThanOrEqualTo(FavoriteLayout.minimumReadableScale));
    expect(spread.project(const Offset(500, 500)).dx, greaterThanOrEqualTo(28));
    expect(spread.project(const Offset(900, 900)).dx, lessThanOrEqualTo(332));
  });

  test('节点很多时优先保持可读缩放，并聚焦最近收藏', () {
    final viewport = FavoriteLayout.viewportFor(
      const [
        FavoriteNode(captureId: 1, position: Offset(200, 200)),
        FavoriteNode(captureId: 2, position: Offset(2200, 2200)),
        FavoriteNode(captureId: 3, position: Offset(1800, 1800)),
      ],
      const Size(360, 600),
      focus: const Offset(1800, 1800),
    );

    expect(viewport.scale, FavoriteLayout.minimumReadableScale);
    expect(
      viewport.project(const Offset(1800, 1800)),
      const Offset(180, 300),
    );
  });
}
