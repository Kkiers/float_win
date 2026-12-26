import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/thinker_persona.dart';
import 'package:float/services/dontbesilent_prompt_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => DontbesilentPromptLoader.clearCache());

  test('24 个 SKILL.md 都能读取并追加 Float 运行边界', () async {
    final personas =
        ThinkerPersonas.forGroup(ThinkerPersonas.dontbesilentGroupId);
    for (final persona in personas) {
      final prompt = await DontbesilentPromptLoader.load(persona);
      expect(prompt.trim(), isNotEmpty, reason: persona.id);
      expect(prompt.length, greaterThan(1000), reason: persona.id);
      expect(prompt, contains(persona.systemPrompt), reason: persona.id);
      expect(prompt, contains('来源：dontbesilent v3.6.0'), reason: persona.id);
      expect(
        prompt,
        contains('Float 当前只有对话能力'),
        reason: persona.id,
      );
      expect(
        prompt,
        contains('不要假装已经完成'),
        reason: persona.id,
      );
    }
  });

  test('普通模型直接返回内置提示词，不读取 asset', () async {
    final persona = ThinkerPersonas.byId('socratic');
    expect(await DontbesilentPromptLoader.load(persona), persona.systemPrompt);
  });
}
