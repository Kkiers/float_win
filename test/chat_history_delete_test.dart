import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/chat_highlight.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/chat_storage.dart';
import 'package:float/theme/app_theme.dart';
import 'package:float/ui/chat_history_page.dart';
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

  testWidgets('对话历史可删除单段对话并保留原始灵感与其他对话', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '删除对话测试的原始灵感',
        capturedAt: DateTime(2026, 11, 13),
      ),
    );
    final deletedSessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '删除测试',
      contextText: '删除对话测试的原始灵感',
      title: '要删除的会话',
      titleSource: 'manual',
    );
    final keptSessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '保留测试',
      contextText: '删除对话测试的原始灵感',
      title: '保留的会话',
      titleSource: 'manual',
    );
    final deletedMessageId = await ChatStorage.instance.addMessage(
      deletedSessionId,
      'assistant',
      '这段对话应该被删除。',
    );
    final keptMessageId = await ChatStorage.instance.addMessage(
      keptSessionId,
      'assistant',
      '这段对话应该保留。',
    );
    await ChatStorage.instance.addHighlights([
      ChatHighlight(
        groupId: 'delete-group',
        sessionId: deletedSessionId,
        messageId: deletedMessageId,
        startOffset: 0,
        endOffset: 2,
        quote: '这段',
        colorIndex: 0,
        createdAt: DateTime(2026, 11, 13),
      ),
      ChatHighlight(
        groupId: 'keep-group',
        sessionId: keptSessionId,
        messageId: keptMessageId,
        startOffset: 0,
        endOffset: 2,
        quote: '这段',
        colorIndex: 1,
        createdAt: DateTime(2026, 11, 13),
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const ChatHistoryPage(),
      ),
    );
    await settleWithDb(tester);

    expect(find.text('要删除的会话'), findsOneWidget);
    expect(find.text('保留的会话'), findsOneWidget);

    await tester.longPress(find.text('要删除的会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除对话'));
    await tester.pumpAndSettle();

    expect(find.text('删除这段对话？'), findsOneWidget);
    expect(find.textContaining('原始灵感不会被删除'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await settleWithDb(tester);

    expect(find.text('要删除的会话'), findsNothing);
    expect(find.text('保留的会话'), findsOneWidget);
    expect(await ChatStorage.instance.getSession(deletedSessionId), isNull);
    expect(await ChatStorage.instance.getSession(keptSessionId), isNotNull);
    expect(
      await ChatStorage.instance.getHighlightsForSession(deletedSessionId),
      isEmpty,
    );
    expect(
      await ChatStorage.instance.getHighlightsForSession(keptSessionId),
      hasLength(1),
    );
    expect(await CaptureStorage.instance.getById(captureId), isNotNull);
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
