import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/chat_highlight.dart';
import 'package:float/models/thinker_persona.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/chat_storage.dart';
import 'package:float/theme/app_theme.dart';
import 'package:float/ui/ai_chat_page.dart';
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

  testWidgets('长对话显示全文滚动条、高亮色块与回到底部按钮', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(content: '滚动测试', capturedAt: DateTime(2026, 11, 12)),
    );
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '滚动测试',
    );
    int? highlightedMessageId;
    for (var i = 0; i < 20; i++) {
      final role = i.isEven ? 'user' : 'assistant';
      final content = '$i ${'这是一段用于撑高对话的测试内容。' * 24}';
      final messageId = await ChatStorage.instance.addMessage(
        sessionId,
        role,
        content,
      );
      if (i == 3) highlightedMessageId = messageId;
    }
    final highlightIds = await ChatStorage.instance.addHighlights([
      ChatHighlight(
        groupId: 'rapid-highlight',
        sessionId: sessionId,
        messageId: highlightedMessageId!,
        startOffset: 0,
        endOffset: 8,
        quote: '3 这是一段',
        colorIndex: 1,
        createdAt: DateTime(2026, 11, 12),
      ),
    ]);
    final session = await ChatStorage.instance.getSession(sessionId);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '滚动测试',
          captureId: captureId,
          captureIds: [captureId],
          session: session,
        ),
      ),
    );
    await settleWithDb(tester);

    expect(find.byKey(const ValueKey('chat-scroll-rail')), findsOneWidget);
    expect(
      find.byKey(ValueKey('chat-highlight-marker-${highlightIds.single}')),
      findsOneWidget,
    );

    final scrollable = find.byType(SingleChildScrollView).first;
    await tester.drag(scrollable, const Offset(0, -1800));
    await tester.pumpAndSettle();
    await tester.drag(scrollable, const Offset(0, 620));
    await tester.pumpAndSettle();

    final fade = tester.widget<AnimatedOpacity>(
      find.byKey(const ValueKey('chat-back-to-bottom-fade')),
    );
    expect(fade.opacity, 1);

    await tester.tap(find.text('回到底部'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('chat-back-to-bottom-fade')),
          )
          .opacity,
      0,
    );

    await tester.tap(
      find.byKey(ValueKey('chat-highlight-marker-${highlightIds.single}')),
    );
    await tester.pumpAndSettle();

    await tester.longPress(
      find.byKey(ValueKey('chat-highlight-marker-${highlightIds.single}')),
    );
    await tester.pumpAndSettle();
    expect(find.text('这段荧光笔'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('marker-delete')));
    await settleWithDb(tester);
    expect(
      find.byKey(ValueKey('chat-highlight-marker-${highlightIds.single}')),
      findsNothing,
    );
  });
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
