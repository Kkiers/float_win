import 'ai_settings.dart';
import 'bridge.dart';

/// DeepSeek 大模型客户端（OpenAI 兼容接口）。
///
/// 实际请求由 Electron 主进程发出，避免浏览器 CORS 限制，也支持
/// 配置自建 / 本机 OpenAI 兼容服务地址（见 AI 设置里的「API 地址」）。
class DeepSeekService {
  DeepSeekService._();
  static final DeepSeekService instance = DeepSeekService._();

  /// 非流式对话。`messages` 为完整历史（含 system）。
  Future<String> chat({
    required List<Map<String, String>> messages,
    String? model,
  }) async {
    final key = await AiSettings.instance.apiKey();
    if (key == null || key.isEmpty) {
      throw const DeepSeekException('还没有配置 DeepSeek API Key，请先在设置里填写');
    }
    final m = model ?? await AiSettings.instance.model();
    final baseUrl = await AiSettings.instance.baseUrl();

    try {
      final r = await Bridge.callMap('aiChat', {
        'apiKey': key,
        'model': m,
        'baseUrl': baseUrl,
        'messages': messages,
      });
      final content = r['content'] as String?;
      if (content == null || content.trim().isEmpty) {
        throw const DeepSeekException('模型返回为空，请再试一次');
      }
      return content.trim();
    } on BridgeException catch (e) {
      throw DeepSeekException(e.message);
    }
  }
}

class DeepSeekException implements Exception {
  const DeepSeekException(this.message);
  final String message;

  @override
  String toString() => message;
}
