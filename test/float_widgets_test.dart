import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/theme/app_theme.dart';
import 'package:float/ui/capture_card.dart';
import 'package:float/ui/capture_detail_page.dart';
import 'package:float/ui/capture_wall.dart';
import 'package:float/ui/chat_history_page.dart';
import 'package:float/ui/cycle/day_detail_sheet.dart';
import 'package:float/ui/favorite_star_page.dart';
import 'package:float/services/chat_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    CaptureStorage.instance.testDbPath = inMemoryDatabasePath;
    await CaptureStorage.instance.closeForTesting();
  });

  tearDown(() async {
    await CaptureStorage.instance.closeForTesting();
    CaptureStorage.instance.testDbPath = null;
  });

  testWidgets('首页三段导航保留瀑布流、收藏与日历', (tester) async {
    useLargeSurface(tester);
    await CaptureStorage.instance.insert(
      CaptureItem(content: '导航测试灵感', capturedAt: DateTime(2026, 10, 26)),
    );

    await pumpWall(tester);
    expect(find.text('瀑布流'), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('日历'), findsOneWidget);
    expect(find.text('今日遇见'), findsOneWidget);

    await tester.tap(find.text('收藏'));
    await settleWithDb(tester);
    expect(find.text('灵感星图'), findsOneWidget);
    expect(find.text('还没有收藏的灵感'), findsOneWidget);

    await tester.tap(find.text('日历'));
    await settleWithDb(tester);
    expect(find.text('灵感星图'), findsNothing);
    final now = DateTime.now();
    expect(find.textContaining('${now.year}年${now.month}月'), findsOneWidget);
  });

  testWidgets('卡片爱心可直接收藏并允许跳过理由', (tester) async {
    useLargeSurface(tester);
    final id = await CaptureStorage.instance.insert(
      CaptureItem(content: '值得收藏的灵感', capturedAt: DateTime(2026, 10, 26)),
    );

    await pumpWall(tester);
    await tester.tap(find.byTooltip('收藏'));
    await settleWithDb(tester);
    expect(find.text('珍藏这条灵感'), findsOneWidget);

    await tester.tap(find.text('跳过'));
    await settleWithDb(tester);
    final updated = await CaptureStorage.instance.getById(id);
    expect(updated!.isFavorite, isTrue);
    expect(updated.favoriteNote, isEmpty);
  });

  testWidgets('详情页标签可多选并新建自定义标签', (tester) async {
    useLargeSurface(tester);
    final id = await CaptureStorage.instance.insert(
      CaptureItem(content: '带标签的灵感', capturedAt: DateTime(2026, 10, 26)),
    );
    final items = await CaptureStorage.instance.getAll();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: CaptureDetailPage(items: items, initialIndex: 0),
      ),
    );
    await settleWithDb(tester);

    await tester.ensureVisible(find.text('工作'));
    await tester.tap(find.text('工作'));
    await settleWithDb(tester);
    var updated = await CaptureStorage.instance.getById(id);
    expect(updated!.tags.map((e) => e.key), contains('work'));

    await tester.ensureVisible(find.text('新建标签'));
    await tester.tap(find.text('新建标签'));
    await settleWithDb(tester);
    await tester.enterText(find.byType(TextField), '阅读');
    await tester.tap(find.text('创建'));
    await settleWithDb(tester);

    updated = await CaptureStorage.instance.getById(id);
    expect(updated!.tags.map((e) => e.name), contains('阅读'));
  });

  testWidgets('筛选面板支持多标签命中任一与未分类', (tester) async {
    useLargeSurface(tester);
    final a = await CaptureStorage.instance.insert(
      CaptureItem(content: '灵感A', capturedAt: DateTime(2026, 10, 26)),
    );
    final b = await CaptureStorage.instance.insert(
      CaptureItem(content: '灵感B', capturedAt: DateTime(2026, 10, 25)),
    );
    final c = await CaptureStorage.instance.insert(
      CaptureItem(content: '灵感C', capturedAt: DateTime(2026, 10, 24)),
    );
    final tags = await CaptureStorage.instance.getAllTags();
    final work = tags.firstWhere((e) => e.key == 'work');
    final business = tags.firstWhere((e) => e.key == 'business');
    await CaptureStorage.instance.setTagsForCapture(a, {work.id!});
    await CaptureStorage.instance.setTagsForCapture(b, {business.id!});
    await CaptureStorage.instance.setTagsForCapture(c, <int>{});

    await pumpWall(tester);
    await tester.tap(find.text('按条件筛选'));
    await settleWithDb(tester);

    final sheet = find.byType(BottomSheet);
    await tester.tap(find.descendant(of: sheet, matching: find.text('工作')));
    await tester.pump();
    await tester.tap(find.descendant(of: sheet, matching: find.text('生意')));
    await tester.pump();
    expect(find.text('查看 2 条灵感'), findsOneWidget);

    await tester.tap(find.text('查看 2 条灵感'));
    await settleWithDb(tester);
    expect(find.text('已筛选 2 项 · 2 条'), findsOneWidget);

    await tester.tap(find.text('已筛选 2 项 · 2 条'));
    await settleWithDb(tester);
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    final unclassifiedChip = find.widgetWithText(FilterChip, '未分类');
    await tester.tap(unclassifiedChip);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(unclassifiedChip).selected, isTrue);
    expect(find.text('查看 1 条灵感'), findsOneWidget);

    await tester.tap(find.text('查看 1 条灵感'));
    await settleWithDb(tester);
    expect(find.text('未分类'), findsWidgets);
  });

  testWidgets('经期弹层在保存前预览默认五天区间', (tester) async {
    useLargeSurface(tester);
    final date = DateTime(2026, 10, 26);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: DayDetailSheet(
            date: date,
            episodes: const [],
            today: date,
            typicalPeriodLength: 5,
          ),
        ),
      ),
    );
    await settleWithDb(tester);

    await tester.tap(find.text('有月经'));
    await tester.pump();
    expect(find.text('10月26日 - 10月30日 · 5 天'), findsOneWidget);
  });

  testWidgets('星图可自动整理且清单视图可访问全部收藏', (tester) async {
    useLargeSurface(tester);
    final a = await CaptureStorage.instance.insert(
      CaptureItem(content: '星图灵感A', capturedAt: DateTime(2026, 10, 26)),
    );
    final b = await CaptureStorage.instance.insert(
      CaptureItem(content: '星图灵感B', capturedAt: DateTime(2026, 10, 25)),
    );
    await CaptureStorage.instance.setFavorite(a, favorite: true);
    await CaptureStorage.instance.setFavorite(b, favorite: true);
    await CaptureStorage.instance.addFavoriteLink(
      fromCaptureId: a,
      toCaptureId: b,
    );
    final items = await CaptureStorage.instance.getAll();
    final tags = await CaptureStorage.instance.getAllTags();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: FavoriteStarPage(
            items: items,
            tags: tags,
            onOpenCapture: (_) async {},
            onToggleFavorite: (_) async {},
          ),
        ),
      ),
    );
    await settleWithDb(tester);
    expect(find.byTooltip('自动整理'), findsOneWidget);

    await tester.tap(find.byTooltip('自动整理'));
    await settleWithDb(tester);
    var graph = await CaptureStorage.instance.loadFavoriteGraph();
    expect(graph.links, hasLength(1));

    await tester.tap(find.text('清单'));
    await settleWithDb(tester);
    expect(find.byType(CaptureCard), findsNWidgets(2));
    final listed = tester
        .widgetList<CaptureCard>(find.byType(CaptureCard))
        .map((card) => card.item.content);
    expect(listed, containsAll(['星图灵感A', '星图灵感B']));
    expect(find.text('生成时间'), findsOneWidget);
    expect(find.text('收藏时间'), findsOneWidget);

    await tester.tap(find.text('生成时间'));
    await settleWithDb(tester);
    final cards =
        tester.widgetList<CaptureCard>(find.byType(CaptureCard)).toList();
    expect(cards.map((card) => card.item.content), ['星图灵感A', '星图灵感B']);
  });

  testWidgets('整理模式拖动的位置退出后持久化，重进不会被自动重排', (tester) async {
    useLargeSurface(tester);
    final a = await CaptureStorage.instance.insert(
      CaptureItem(content: '可拖动灵感A', capturedAt: DateTime(2026, 10, 26)),
    );
    final b = await CaptureStorage.instance.insert(
      CaptureItem(content: '可拖动灵感B', capturedAt: DateTime(2026, 10, 25)),
    );
    await CaptureStorage.instance.setFavorite(a, favorite: true);
    await CaptureStorage.instance.setFavorite(b, favorite: true);
    final items = await CaptureStorage.instance.getAll();
    final tags = await CaptureStorage.instance.getAllTags();

    Future<void> pumpStar() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: FavoriteStarPage(
              items: items,
              tags: tags,
              onOpenCapture: (_) async {},
              onToggleFavorite: (_) async {},
            ),
          ),
        ),
      );
      await settleWithDb(tester);
    }

    await pumpStar();
    await tester.tap(find.byTooltip('整理星图'));
    await settleWithDb(tester);
    expect(find.textContaining('整理模式'), findsOneWidget);

    final node = find.byKey(ValueKey('star-node-$a'));
    expect(node, findsOneWidget);
    await tester.drag(node, const Offset(52, 46));
    await settleWithDb(tester);
    await tester.tap(find.byTooltip('退出整理'));
    await settleWithDb(tester);

    var graph = await CaptureStorage.instance.loadFavoriteGraph();
    final saved = graph.nodes[a]!.position;
    expect(saved, isNot(const Offset(1200, 1200)));

    await pumpStar();
    graph = await CaptureStorage.instance.loadFavoriteGraph();
    expect(graph.nodes[a]!.position, saved);
  });

  testWidgets('AI 对话历史可找到多选追问并继续打开', (tester) async {
    useLargeSurface(tester);
    await CaptureStorage.instance.insert(
      CaptureItem(content: '第一条多选灵感', capturedAt: DateTime(2026, 10, 26)),
    );
    await CaptureStorage.instance.insert(
      CaptureItem(content: '第二条多选灵感', capturedAt: DateTime(2026, 10, 26)),
    );
    final sessionId = await ChatStorage.instance.createSession(
      0,
      'socratic',
      captureIds: [1, 2],
      contextLabel: '2 条选中的灵感',
      contextText: '1. 第一条多选灵感\n2. 第二条多选灵感',
    );
    await ChatStorage.instance.addMessage(sessionId, 'user', '一起分析这两条');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '这是一个历史回答');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const ChatHistoryPage(),
      ),
    );
    await settleWithDb(tester);

    expect(find.text('2 条灵感'), findsOneWidget);
    expect(find.textContaining('这是一个历史回答'), findsOneWidget);
    await tester.tap(find.text('通用追问'));
    await settleWithDb(tester);

    expect(find.textContaining('一起分析这两条'), findsWidgets);
    expect(find.textContaining('这是一个历史回答'), findsOneWidget);
  });
}

void useLargeSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(900, 1600);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });
}

Future<void> pumpWall(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: const Scaffold(body: CaptureWallPage()),
    ),
  );
  await settleWithDb(tester);
}

Future<void> settleWithDb(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 80)),
  );
  await tester.pumpAndSettle(
    const Duration(milliseconds: 20),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}
