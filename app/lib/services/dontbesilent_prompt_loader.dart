import 'package:flutter/services.dart';

import '../models/thinker_persona.dart';

/// 按需读取打包在 assets 里的 dontbesilent 官方 skill 全文。
///
/// 读取失败时直接抛错，由聊天面板阻止发送并显示原因，不退化成残缺提示词。
class DontbesilentPromptLoader {
  DontbesilentPromptLoader._();

  static final Map<String, String> _cache = <String, String>{};

  static const sourceVersion = 'v3.6.0';

  static const runtimeBoundary = '''
运行边界（Float 对话环境）：
Float 当前只有对话能力，不能读取本地文件、执行命令、调用外部服务、访问网络或修改用户设备。
当上面的 skill 要求读取文件、执行命令、调用 CLI、使用凭证或外部服务时：
1. 明确说明“这个步骤需要你在自己的电脑上完成”；
2. 给出用户可自行执行的具体操作；
3. 不要假装已经完成，不要编造文件内容、命令输出或执行结果。
除此之外，按上面的 skill 文档继续分析、写作和追问。
''';

  /// 普通模型直接返回内置提示词；dontbesilent skill 返回完整 SKILL.md + 运行边界。
  static Future<String> load(ThinkerPersona persona) async {
    final asset = persona.promptAsset;
    if (asset == null) return persona.systemPrompt;

    final cached = _cache[asset];
    if (cached != null) return cached;

    final raw = await rootBundle.loadString(asset);
    if (raw.trim().isEmpty) {
      throw StateError('Skill 文档为空：$asset');
    }

    final prompt = '${persona.systemPrompt}\n\n'
        '来源：dontbesilent $sourceVersion（$asset）\n\n'
        '$raw\n\n'
        '$runtimeBoundary';
    _cache[asset] = prompt;
    return prompt;
  }

  /// 测试用：清空缓存，确保重新从 asset 读取。
  static void clearCache() => _cache.clear();
}
