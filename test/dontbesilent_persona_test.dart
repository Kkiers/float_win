import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/thinker_persona.dart';

void main() {
  test('思维模型目录包含三个新入口和 24 个 dontbesilent skill', () {
    expect(ThinkerPersonas.groups.map((group) => group.id), [
      ThinkerPersonas.dontbesilentGroupId,
      ThinkerPersonas.unauthorizedGroupId,
      ThinkerPersonas.businessGroupId,
      ThinkerPersonas.generalGroupId,
    ]);
    expect(
      ThinkerPersonas.forGroup(ThinkerPersonas.dontbesilentGroupId),
      hasLength(24),
    );
    expect(
      ThinkerPersonas.forGroup(ThinkerPersonas.unauthorizedGroupId),
      hasLength(4),
    );
    expect(
      ThinkerPersonas.forGroup(ThinkerPersonas.businessGroupId),
      hasLength(5),
    );
    expect(
      ThinkerPersonas.forGroup(ThinkerPersonas.generalGroupId),
      hasLength(4),
    );
    expect(ThinkerPersonas.all, hasLength(37));
  });

  test('所有模型 id 唯一，历史 influence 会话仍能解析', () {
    final ids = ThinkerPersonas.all.map((persona) => persona.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
    expect(ThinkerPersonas.byId('influence').name, '《影响力》');
    expect(ThinkerPersonas.byId('socratic').groupId,
        ThinkerPersonas.generalGroupId);
    expect(ThinkerPersonas.byId('workplace-synthesis').isRecommended, isTrue);
  });

  test('dontbesilent 每个条目都有 asset、分类和一句说明', () {
    for (final persona
        in ThinkerPersonas.forGroup(ThinkerPersonas.dontbesilentGroupId)) {
      expect(persona.promptAsset, isNotNull, reason: persona.id);
      expect(persona.promptAsset, endsWith('/SKILL.md'));
      expect(persona.category, isNotEmpty, reason: persona.id);
      expect(persona.blurb.trim(), isNotEmpty, reason: persona.id);
      expect(persona.isDontbesilent, isTrue);
    }
    final categories = ThinkerPersonas.forGroup(
      ThinkerPersonas.dontbesilentGroupId,
    ).map((persona) => persona.category).toSet();
    expect(categories, {'商业判断', '内容表达', '行动学习', '多角色讨论'});
  });

  test('每个书单模型都使用书内专属框架、步骤和边界', () {
    final requiredFrameworks = <String, List<String>>{
      'workplace-synthesis': ['框架路由', '不选哪些', '框架之间结论冲突'],
      'book-influence-without-authority': ['交换模型', '货币清单', '目标行为', '关系维护'],
      'book-power': ['八维权力审计', '不可替代性', '可见度', '联盟与支持'],
      'book-power-and-influence': ['责任—授权差', '依赖图', '专长', '信誉'],
      'book-managing-with-power': ['权力地图', '关键少数', '联盟路径', '推进顺序'],
      'book-getting-to-yes': ['BATNA', '立场', '客观标准', '共同收益选项'],
      'influence': ['互惠', '承诺与一致', '社会认同', '喜好', '权威', '稀缺', '真伪校验'],
      'book-the-outsiders': ['资本配置', '现金流', '机会成本', '回购', '再投资'],
      'book-good-strategy-bad-strategy': ['坏战略检查', '诊断', '指导方针', '连贯行动'],
    };
    for (final entry in requiredFrameworks.entries) {
      final prompt = ThinkerPersonas.byId(entry.key).systemPrompt;
      expect(prompt, contains('边界'), reason: entry.key);
      expect(prompt, contains('完成标准'), reason: entry.key);
      for (final token in entry.value) {
        expect(prompt, contains(token), reason: '${entry.key} 缺少 $token');
      }
    }
  });

  test('书单模型不是同一段模板的复制', () {
    final prompts = ThinkerPersonas.all
        .where(
            (persona) => persona.groupId != ThinkerPersonas.dontbesilentGroupId)
        .map((persona) => persona.systemPrompt)
        .toList();
    expect(prompts.toSet(), hasLength(prompts.length));
  });
}
