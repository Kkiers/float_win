import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/chat_session.dart';
import 'package:float/models/thinker_persona.dart';
import 'package:float/services/chat_title_service.dart';
import 'package:float/services/deepseek_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() => DeepSeekService.chatOverride = null);

  test('思维模型列表包含《影响力》', () {
    final influence = ThinkerPersonas.byId('influence');
    expect(influence.name, '《影响力》');
    expect(influence.systemPrompt, contains('稀缺'));
  });

  test('解析模型标题并忽略非法 id、重复项和标记', () {
    final titles = ChatTitleService.parseTitleResponse(
      '''```json
      [
        {"id": 3, "title": "**内容转化与信任**"},
        {"id": 3, "title": "重复标题"},
        {"id": 9, "title": "不在允许范围"},
        {"id": 4, "title": "标题：长期选题系统"}
      ]
      ```''',
      {3, 4},
    );
    expect(titles, {3: '内容转化与信任', 4: '长期选题系统'});
  });

  test('无标题时从首条用户提问生成可读标题', () {
    final session = ChatSession(
      id: 1,
      captureId: 1,
      captureIds: const [1],
      personaId: 'socratic',
      createdAt: DateTime(2026, 10, 27),
      messages: [
        ChatMessage(
          sessionId: 1,
          role: 'user',
          content: '## 怎样让内容更有记忆点？\n\n我想做一个长期栏目。',
          createdAt: DateTime(2026, 10, 27),
        ),
      ],
    );
    expect(ChatTitleService.instance.fallbackTitle(session),
        '怎样让内容更有记忆点？ 我想做一个长期栏目。');
  });

  test('批量请求只返回当前批次允许的标题', () async {
    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});
    String? seenModel;
    DeepSeekService.chatOverride = ({required messages, String? model}) async {
      seenModel = model;
      expect(messages.first['role'], 'system');
      expect(messages.last['content'], contains('信任'));
      return '[{"id": 7, "title": "内容转化与信任"}]';
    };
    final session = ChatSession(
      id: 7,
      captureId: 1,
      captureIds: const [1],
      personaId: 'socratic',
      createdAt: DateTime(2026, 10, 27),
      contextText: '用户想靠内容建立信任',
      messages: [
        ChatMessage(
          sessionId: 7,
          role: 'user',
          content: '怎么让内容转化更好？',
          createdAt: DateTime(2026, 10, 27),
        ),
        ChatMessage(
          sessionId: 7,
          role: 'assistant',
          content: '先建立信任，再谈转化。',
          createdAt: DateTime(2026, 10, 27),
        ),
      ],
    );

    final titles = await ChatTitleService.instance.suggestTitles([session]);
    expect(seenModel, 'deepseek-chat');
    expect(titles, {7: '内容转化与信任'});
  });
}
