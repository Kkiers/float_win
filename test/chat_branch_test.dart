import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/thinker_persona.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/chat_storage.dart';
import 'package:float/services/deepseek_service.dart';
import 'package:float/theme/app_theme.dart';
import 'package:float/ui/ai_chat_page.dart';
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
    DeepSeekService.chatOverride = null;
    await CaptureStorage.instance.closeForTesting();
    CaptureStorage.instance.testDbPath = null;
  });

  testWidgets('对话右上角可重新发送并创建带自选上下文的新分支', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '分支测试的原始灵感',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sourceId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '分支测试的原始灵感',
    );
    await ChatStorage.instance.addMessage(sourceId, 'user', '第一问');
    await ChatStorage.instance.addMessage(sourceId, 'assistant', '第一答');
    await ChatStorage.instance.addMessage(sourceId, 'user', '请重新分析');
    await ChatStorage.instance.addMessage(sourceId, 'assistant', '旧回答');
    final source = (await ChatStorage.instance.getAllSessions()).single;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '分支测试的原始灵感',
          captureId: captureId,
          captureIds: [captureId],
          session: source,
        ),
      ),
    );
    await settleWithDb(tester);

    await tester.tap(find.byTooltip('对话选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新发送为新分支'));
    await settleWithDb(tester);

    expect(find.text('思维模型'), findsOneWidget);
    expect(find.text('灵感背景'), findsOneWidget);
    expect(find.text('对话上下文'), findsOneWidget);
    expect(find.byKey(const ValueKey('branch-source-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('branch-turn-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('branch-turn-1')), findsOneWidget);
    expect(find.text('将重新发送'), findsOneWidget);

    await tester.tap(find.byKey(const Key('branch-start')));
    await settleWithDb(tester);

    final sessions = await ChatStorage.instance.getAllSessions();
    expect(sessions, hasLength(2));
    final branch = sessions.firstWhere((session) => session.id != sourceId);
    expect(branch.personaId, 'socratic');
    expect(branch.contextLabel, '你的想法 · 重新发送');
    expect(
      branch.messages.map((message) => message.content),
      ['第一问', '第一答', '请重新分析'],
    );
    expect(
      (await ChatStorage.instance.getAllSessions())
          .firstWhere((session) => session.id == sourceId)
          .messages,
      hasLength(4),
    );
  });

  testWidgets('对话历史长按可直接进入重新发送分支', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '历史里的灵感',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '历史里的灵感',
    );
    await ChatStorage.instance.addMessage(sessionId, 'user', '继续分析');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const ChatHistoryPage(),
      ),
    );
    await settleWithDb(tester);

    await tester.longPress(find.text('通用追问'));
    await tester.pumpAndSettle();
    expect(find.text('重新发送为新分支'), findsOneWidget);
    await tester.tap(find.text('重新发送为新分支'));
    await settleWithDb(tester);
    expect(find.text('思维模型'), findsOneWidget);
    expect(find.text('将重新发送'), findsOneWidget);
  });

  testWidgets('新分支会带上勾选上下文并真正调用所选模型', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '需要重新分析的灵感',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sourceId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '需要重新分析的灵感',
    );
    await ChatStorage.instance.addMessage(sourceId, 'user', '第一问');
    await ChatStorage.instance.addMessage(sourceId, 'assistant', '第一答');
    await ChatStorage.instance.addMessage(sourceId, 'user', '请重新分析');
    await ChatStorage.instance.addMessage(sourceId, 'assistant', '这段不该带上');
    final source = (await ChatStorage.instance.getAllSessions()).single;

    final requests = <List<Map<String, String>>>[];
    DeepSeekService.chatOverride = ({required messages, String? model}) async {
      requests.add([
        for (final message in messages) Map<String, String>.from(message),
      ]);
      return '## 新回答\n\n这是 **新的** 分析。';
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '需要重新分析的灵感',
          captureId: captureId,
          captureIds: [captureId],
          session: source,
        ),
      ),
    );
    await settleWithDb(tester);

    await tester.tap(find.byTooltip('对话选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新发送为新分支'));
    await settleWithDb(tester);
    await tester.tap(find.byKey(const Key('branch-start')));
    await settleWithDb(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 160)),
    );
    await settleWithDb(tester);

    expect(requests, hasLength(1));
    final request = requests.single;
    expect(request.first['role'], 'system');
    expect(
      request.first['content'],
      contains(ThinkerPersonas.byId('socratic').systemPrompt),
    );
    expect(
      request.map((message) => message['content']),
      containsAll(['第一问', '第一答', '请重新分析']),
    );
    expect(
      request.map((message) => message['content']),
      isNot(contains('这段不该带上')),
    );

    final sessions = await ChatStorage.instance.getAllSessions();
    final branch = sessions.firstWhere((session) => session.id != sourceId);
    expect(
      branch.messages.map((message) => message.content),
      ['第一问', '第一答', '请重新分析', '## 新回答\n\n这是 **新的** 分析。'],
    );
    expect(
      sessions.firstWhere((session) => session.id == sourceId).messages,
      hasLength(4),
    );
  });

  testWidgets('最后一次提问可取消上下文并改成新的重发问题', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '重新选择上下文的灵感',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sourceId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '重新选择上下文的灵感',
    );
    await ChatStorage.instance.addMessage(sourceId, 'user', '第一问');
    await ChatStorage.instance.addMessage(sourceId, 'assistant', '第一答');
    await ChatStorage.instance.addMessage(sourceId, 'user', '请重新分析');
    await ChatStorage.instance.addMessage(sourceId, 'assistant', '旧回答');
    final source = (await ChatStorage.instance.getAllSessions()).single;

    final requests = <List<Map<String, String>>>[];
    DeepSeekService.chatOverride = ({required messages, String? model}) async {
      requests.add([
        for (final message in messages) Map<String, String>.from(message),
      ]);
      return '新的回答';
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '重新选择上下文的灵感',
          captureId: captureId,
          captureIds: [captureId],
          session: source,
        ),
      ),
    );
    await settleWithDb(tester);
    await tester.tap(find.byTooltip('对话选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新发送为新分支'));
    await settleWithDb(tester);

    final lastQuestion = find.byKey(const ValueKey('branch-turn-2'));
    await tester.ensureVisible(lastQuestion);
    await tester.tap(lastQuestion);
    await tester.pumpAndSettle();
    final promptField = find.byKey(const ValueKey('branch-prompt'));
    await tester.ensureVisible(promptField);
    await tester.enterText(promptField, '换成新的问题');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('branch-start')));
    await settleWithDb(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 160)),
    );
    await settleWithDb(tester);

    expect(requests, hasLength(1));
    final contents =
        requests.single.map((message) => message['content']).toList();
    expect(contents, contains('换成新的问题'));
    expect(contents, isNot(contains('请重新分析')));

    final sessions = await ChatStorage.instance.getAllSessions();
    final branch = sessions.firstWhere((session) => session.id != sourceId);
    expect(
      branch.messages.map((message) => message.content),
      ['第一问', '第一答', '换成新的问题', '新的回答'],
    );
  });

  testWidgets('分支可以从现有灵感中补充上下文', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final firstId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '原来的灵感',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final secondId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '可加入的第二条灵感',
        capturedAt: DateTime(2026, 10, 26),
      ),
    );
    final sourceId = await ChatStorage.instance.createSession(
      firstId,
      'socratic',
      captureIds: [firstId],
      contextLabel: '原来的灵感',
      contextText: '原来的灵感',
    );
    await ChatStorage.instance.addMessage(sourceId, 'user', '继续分析');
    final source = (await ChatStorage.instance.getAllSessions()).single;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '原来的灵感',
          initialContext: '原来的灵感',
          captureId: firstId,
          captureIds: [firstId],
          session: source,
        ),
      ),
    );
    await settleWithDb(tester);
    await tester.tap(find.byTooltip('对话选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新发送为新分支'));
    await settleWithDb(tester);

    final addButton = find.byKey(const ValueKey('branch-add-source'));
    await tester.ensureVisible(addButton);
    await tester.tap(addButton);
    await settleWithDb(tester);
    expect(find.textContaining('可加入的第二条灵感'), findsWidgets);
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('branch-add-source-confirm')),
    );
    await settleWithDb(tester);
    await tester.tap(find.byKey(const Key('branch-start')));
    await settleWithDb(tester);

    final sessions = await ChatStorage.instance.getAllSessions();
    final branch = sessions.firstWhere((session) => session.id != sourceId);
    expect(branch.captureIds.toSet(), {firstId, secondId});
    expect(branch.contextText, contains('原来的灵感'));
    expect(branch.contextText, contains('可加入的第二条灵感'));
  });

  testWidgets('对话历史可长按重命名并保留手动标题', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '重命名测试',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '重命名测试',
      title: '旧标题',
      titleSource: 'manual',
    );
    await ChatStorage.instance.addMessage(sessionId, 'user', '如何提高转化率');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const ChatHistoryPage(),
      ),
    );
    await settleWithDb(tester);

    await tester.longPress(find.text('旧标题'));
    await tester.pumpAndSettle();
    expect(find.text('用 AI 重新命名'), findsOneWidget);
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '转化率复盘');
    await tester.tap(find.text('保存'));
    await settleWithDb(tester);

    final stored = await ChatStorage.instance.getSession(sessionId);
    expect(stored!.title, '转化率复盘');
    expect(stored.titleSource, 'manual');
  });

  testWidgets('用户自己的消息也可以整条复制', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '复制测试',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '复制测试',
    );
    await ChatStorage.instance.addMessage(sessionId, 'user', '这是我发出的消息');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '这是模型回复');
    final session = (await ChatStorage.instance.getAllSessions()).single;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '复制测试',
          captureId: captureId,
          captureIds: [captureId],
          session: session,
        ),
      ),
    );
    await settleWithDb(tester);

    await tester.tap(find.byTooltip('消息操作'));
    await tester.pumpAndSettle();
    expect(find.text('复制整条消息'), findsOneWidget);
  });

  testWidgets('用户消息可打开预填编辑面板，空内容不可发送且助手消息无编辑入口', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '编辑面板测试',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '编辑面板测试',
    );
    await ChatStorage.instance
        .addMessage(sessionId, 'user', '**原始问题**\n\n- 第一项');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '模型回复');
    final session = (await ChatStorage.instance.getAllSessions()).single;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '编辑面板测试',
          captureId: captureId,
          captureIds: [captureId],
          session: session,
        ),
      ),
    );
    await settleWithDb(tester);

    await tester.tap(find.byTooltip('消息操作'));
    await tester.pumpAndSettle();
    expect(find.text('编辑并重新发送'), findsOneWidget);
    expect(find.text('复制整条消息'), findsOneWidget);
    await tester.tap(find.text('编辑并重新发送'));
    await tester.pumpAndSettle();

    final editField = find.byKey(const ValueKey('edit-resend-text'));
    expect(editField, findsOneWidget);
    expect(
      tester.widget<TextField>(editField).controller!.text,
      '**原始问题**\n\n- 第一项',
    );
    expect(find.text('保留原对话，创建分支'), findsOneWidget);
    expect(find.text('将永久删除此消息之后的 1 条内容。'), findsOneWidget);

    await tester.enterText(editField, '   ');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
              find.byKey(const ValueKey('edit-resend-submit')))
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const ValueKey('edit-mode-overwrite')));
    await tester.pump();
    expect(find.text('覆盖并重发'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('保留格式操作'));
    await tester.pumpAndSettle();
    expect(find.text('编辑并重新发送'), findsNothing);
  });

  testWidgets('编辑用户消息可创建只带编辑点之前上下文的分支', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '编辑分支的灵感背景',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sourceId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '编辑分支的灵感背景',
      title: '原始对话',
      titleSource: 'manual',
    );
    await ChatStorage.instance.addMessage(sourceId, 'user', '第一问');
    await ChatStorage.instance.addMessage(sourceId, 'assistant', '第一答');
    await ChatStorage.instance.addMessage(sourceId, 'user', '第二问 **重点**');
    await ChatStorage.instance.addMessage(sourceId, 'assistant', '不该带上的旧回答');
    final source = (await ChatStorage.instance.getSession(sourceId))!;

    final requests = <List<Map<String, String>>>[];
    DeepSeekService.chatOverride = ({required messages, String? model}) async {
      requests.add([
        for (final message in messages) Map<String, String>.from(message),
      ]);
      return '分支新回答';
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '编辑分支的灵感背景',
          captureId: captureId,
          captureIds: [captureId],
          session: source,
        ),
      ),
    );
    await settleWithDb(tester);

    await tester.tap(find.byTooltip('消息操作').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑并重新发送'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('edit-resend-text')),
      '第二问 **改后**\n\n> 保留引用',
    );
    await tester.pump();
    expect(find.text('将永久删除此消息之后的 1 条内容。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-resend-submit')));
    await settleWithDb(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await settleWithDb(tester);

    expect(requests, hasLength(1));
    expect(
      requests.single.skip(1).map((message) => message['content']).toList(),
      ['第一问', '第一答', '第二问 **改后**\n\n> 保留引用'],
    );

    final sessions = await ChatStorage.instance.getAllSessions();
    expect(sessions, hasLength(2));
    final branch = sessions.firstWhere((session) => session.id != sourceId);
    expect(branch.title, '原始对话 · 编辑分支');
    expect(branch.titleSource, 'manual');
    expect(
      branch.messages.map((message) => message.content),
      ['第一问', '第一答', '第二问 **改后**\n\n> 保留引用', '分支新回答'],
    );
    expect(
      (await ChatStorage.instance.getSession(sourceId))!.messages.map(
            (message) => message.content,
          ),
      ['第一问', '第一答', '第二问 **重点**', '不该带上的旧回答'],
    );
  });

  testWidgets('覆盖编辑会更新原消息、删除后续内容并追加新回答', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '覆盖编辑测试',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '覆盖编辑测试',
      title: '覆盖对话',
      titleSource: 'manual',
    );
    await ChatStorage.instance.addMessage(sessionId, 'user', '第一问');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '第一答');
    await ChatStorage.instance.addMessage(sessionId, 'user', '旧的第二问');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '旧的第二答');
    final session = (await ChatStorage.instance.getSession(sessionId))!;

    final requests = <List<Map<String, String>>>[];
    DeepSeekService.chatOverride = ({required messages, String? model}) async {
      requests.add([
        for (final message in messages) Map<String, String>.from(message),
      ]);
      return '覆盖后的新回答';
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '覆盖编辑测试',
          captureId: captureId,
          captureIds: [captureId],
          session: session,
        ),
      ),
    );
    await settleWithDb(tester);

    await tester.tap(find.byTooltip('消息操作').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑并重新发送'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('edit-resend-text')),
      '改后的第二问',
    );
    await tester.tap(find.byKey(const ValueKey('edit-mode-overwrite')));
    await tester.pump();
    expect(find.text('覆盖并重发'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-resend-submit')));
    await settleWithDb(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await settleWithDb(tester);

    final sessions = await ChatStorage.instance.getAllSessions();
    expect(sessions, hasLength(1));
    expect(sessions.single.title, '覆盖对话');
    expect(
      sessions.single.messages.map((message) => message.content),
      ['第一问', '第一答', '改后的第二问', '覆盖后的新回答'],
    );
    expect(
      requests.single.skip(1).map((message) => message['content']).toList(),
      ['第一问', '第一答', '改后的第二问'],
    );
  });

  testWidgets('无 Key 不修改会话，覆盖失败后可重试补回回答', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    SharedPreferences.setMockInitialValues({});

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '失败重试测试',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '失败重试测试',
      title: '重试对话',
      titleSource: 'manual',
    );
    await ChatStorage.instance.addMessage(sessionId, 'user', '第一问');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '第一答');
    await ChatStorage.instance.addMessage(sessionId, 'user', '第二问');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '第二答');
    final session = (await ChatStorage.instance.getSession(sessionId))!;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('socratic'),
          contextLabel: '你的想法',
          initialContext: '失败重试测试',
          captureId: captureId,
          captureIds: [captureId],
          session: session,
        ),
      ),
    );
    await settleWithDb(tester);

    await tester.tap(find.byTooltip('消息操作').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑并重新发送'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('edit-resend-text')),
      '无 Key 的新问题',
    );
    await tester.tap(find.byKey(const ValueKey('edit-resend-submit')));
    await settleWithDb(tester);

    expect(find.text('AI 设置'), findsOneWidget);
    expect(
      (await ChatStorage.instance.getSession(sessionId))!.messages.map(
            (message) => message.content,
          ),
      ['第一问', '第一答', '第二问', '第二答'],
    );

    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});
    await tester.tap(find.byTooltip('Back'));
    await settleWithDb(tester);
    var shouldFail = true;
    DeepSeekService.chatOverride = ({required messages, String? model}) async {
      if (shouldFail) throw Exception('模拟网络失败');
      return '重试成功';
    };

    await tester.tap(find.byTooltip('消息操作').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑并重新发送'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('edit-resend-text')),
      '失败后覆盖重发',
    );
    await tester.tap(find.byKey(const ValueKey('edit-mode-overwrite')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edit-resend-submit')));
    await settleWithDb(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await settleWithDb(tester);

    expect(find.textContaining('模拟网络失败'), findsOneWidget);
    expect(
      (await ChatStorage.instance.getSession(sessionId))!.messages.map(
            (message) => message.content,
          ),
      ['第一问', '第一答', '失败后覆盖重发'],
    );

    shouldFail = false;
    await tester.tap(find.text('重试'));
    await settleWithDb(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await settleWithDb(tester);

    expect(
      (await ChatStorage.instance.getSession(sessionId))!.messages.map(
            (message) => message.content,
          ),
      ['第一问', '第一答', '失败后覆盖重发', '重试成功'],
    );
  });

  testWidgets('打开历史页会自动用 AI 命名未命名对话', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '内容如何建立信任',
        capturedAt: DateTime(2026, 10, 27),
      ),
    );
    final sessionId = await ChatStorage.instance.createSession(
      captureId,
      'socratic',
      captureIds: [captureId],
      contextLabel: '你的想法',
      contextText: '内容如何建立信任',
    );
    await ChatStorage.instance.addMessage(sessionId, 'user', '怎么让内容更有信任感');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '先持续兑现小承诺。');
    DeepSeekService.chatOverride = ({required messages, String? model}) async {
      return '[{"id": $sessionId, "title": "用内容建立信任"}]';
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const ChatHistoryPage(),
      ),
    );
    await settleWithDb(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await settleWithDb(tester);

    expect(find.text('用内容建立信任'), findsOneWidget);
    final stored = await ChatStorage.instance.getSession(sessionId);
    expect(stored!.title, '用内容建立信任');
    expect(stored.titleSource, 'ai');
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
