import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/chat_session.dart';
import 'package:float/services/deepseek_service.dart';
import 'package:float/services/text_entities.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'ai_api_key': 'test-key'});
  });

  tearDown(() {
    DeepSeekService.chatOverride = null;
  });

  test('常见 HTML 实体和数字实体都会解码', () {
    expect(decodeHtmlEntities('他说&quot;可以&quot;'), '他说"可以"');
    expect(decodeHtmlEntities('&#34;第一&#34;&#39;第二&#39;'), '"第一"\'第二\'');
    expect(decodeHtmlEntities('&amp;quot;二次转义&amp;quot;'), '"二次转义"');
    expect(
      decodeHtmlEntities('&amp;amp;quot;三层转义&amp;amp;quot;'),
      '"三层转义"',
    );
    expect(decodeHtmlEntities('&lt;tag&gt; &amp; &nbsp;'), '<tag> &  ');
    expect(decodeHtmlEntities('普通文本 & 符号'), '普通文本 & 符号');
    expect(decodeHtmlEntities('&unknown;'), '&unknown;');
  });

  test('历史消息和会话元数据读取时自动解码', () {
    final message = ChatMessage.fromMap({
      'id': 1,
      'session_id': 2,
      'role': 'assistant',
      'content': '他说&quot;先看利益&quot;',
      'created_at': DateTime(2026, 11, 13).millisecondsSinceEpoch,
    });
    expect(message.content, '他说"先看利益"');

    final session = ChatSession.fromMap({
      'id': 2,
      'capture_id': 3,
      'capture_ids': '[3]',
      'context_label': '&quot;背景&quot;',
      'context_text': '他说&quot;继续&quot;',
      'title': '&quot;标题&quot;',
      'title_source': 'manual',
      'persona_id': 'socratic',
      'created_at': DateTime(2026, 11, 13).millisecondsSinceEpoch,
      'updated_at': DateTime(2026, 11, 13).millisecondsSinceEpoch,
    });
    expect(session.contextLabel, '"背景"');
    expect(session.contextText, '他说"继续"');
    expect(session.title, '"标题"');
  });

  test('模型回复在返回给聊天层前解码', () async {
    DeepSeekService.chatOverride = ({
      required messages,
      String? model,
    }) async {
      return '模型说&quot;可以&quot;';
    };
    final reply = await DeepSeekService.instance.chat(
      messages: const [
        {'role': 'user', 'content': '测试'},
      ],
    );
    expect(reply, '模型说"可以"');
  });
}
