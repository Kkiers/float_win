import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/thinker_persona.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/deepseek_service.dart';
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
    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});
    CaptureStorage.instance.testDbPath = inMemoryDatabasePath;
    await CaptureStorage.instance.closeForTesting();
  });

  tearDown(() async {
    DeepSeekService.chatOverride = null;
    await CaptureStorage.instance.closeForTesting();
    CaptureStorage.instance.testDbPath = null;
  });

  testWidgets('选择 dontbesilent skill 后请求带完整 SKILL.md 与运行边界', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(content: '我想判断这个生意能不能做', capturedAt: DateTime(2026, 11, 12)),
    );
    List<Map<String, String>>? capturedMessages;
    DeepSeekService.chatOverride = ({required messages, String? model}) async {
      capturedMessages = messages;
      return '先验证需求，再投入。';
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AiChatPage(
          persona: ThinkerPersonas.byId('dbs-diagnosis'),
          contextLabel: '你的想法',
          initialContext: '我想判断这个生意能不能做',
          captureId: captureId,
          captureIds: [captureId],
          autoPrompt: '帮我诊断一下',
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle(
      const Duration(milliseconds: 20),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );

    expect(capturedMessages, isNotNull);
    final systemPrompt = capturedMessages!.first['content']!;
    expect(systemPrompt, contains('来源：dontbesilent v3.6.0'));
    expect(systemPrompt, contains('Float 当前只有对话能力'));
    expect(systemPrompt, contains('不要假装已经完成'));
    expect(systemPrompt.length, greaterThan(4000));
    expect(systemPrompt, contains('我想判断这个生意能不能做'));
  });
}
