import 'package:shared_preferences/shared_preferences.dart';

/// AI 相关设置：API Key、模型、API 地址、遇见节奏。用 shared_preferences 持久化。
class AiSettings {
  AiSettings._();
  static final AiSettings instance = AiSettings._();

  static const _kApiKey = 'ai_api_key';
  static const _kModel = 'ai_model';
  static const _kMeetCadence = 'meet_cadence';
  static const _kBaseUrl = 'ai_base_url';

  Future<String?> apiKey() async =>
      (await SharedPreferences.getInstance()).getString(_kApiKey);

  Future<void> setApiKey(String key) async =>
      (await SharedPreferences.getInstance()).setString(_kApiKey, key.trim());

  Future<void> clearApiKey() async =>
      (await SharedPreferences.getInstance()).remove(_kApiKey);

  Future<bool> hasKey() async => (await apiKey())?.isNotEmpty ?? false;

  Future<String> model() async =>
      (await SharedPreferences.getInstance()).getString(_kModel) ??
      'deepseek-chat';

  Future<void> setModel(String model) async =>
      (await SharedPreferences.getInstance()).setString(_kModel, model);

  /// OpenAI 兼容的 API 地址。留空使用 DeepSeek 官方地址。
  /// 例：`https://api.deepseek.com`、`http://127.0.0.1:11434/v1`。
  Future<String> baseUrl() async =>
      (await SharedPreferences.getInstance()).getString(_kBaseUrl) ?? '';

  Future<void> setBaseUrl(String url) async =>
      (await SharedPreferences.getInstance()).setString(_kBaseUrl, url.trim());

  /// 'daily' | 'weekly'
  Future<String> meetCadence() async =>
      (await SharedPreferences.getInstance()).getString(_kMeetCadence) ??
      'daily';

  Future<void> setMeetCadence(String cadence) async =>
      (await SharedPreferences.getInstance()).setString(_kMeetCadence, cadence);
}
