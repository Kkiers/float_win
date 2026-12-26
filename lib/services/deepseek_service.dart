import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'ai_settings.dart';
import 'analytics_service.dart';
import 'text_entities.dart';

typedef DeepSeekChatOverride = Future<String> Function({
  required List<Map<String, String>> messages,
  String? model,
});

/// DeepSeek 大模型客户端（OpenAI 兼容接口）。
class DeepSeekService {
  DeepSeekService._();
  static final DeepSeekService instance = DeepSeekService._();

  @visibleForTesting
  static DeepSeekChatOverride? chatOverride;

  static const _endpoint = 'https://api.deepseek.com/chat/completions';
  static const _tag = 'DeepSeek';

  /// 非流式对话。`messages` 为完整历史（含 system）。
  Future<String> chat({
    required List<Map<String, String>> messages,
    String? model,
  }) async {
    final key = await AiSettings.instance.apiKey();
    if (key == null || key.trim().isEmpty) {
      throw const DeepSeekException('还没有配置 DeepSeek API Key，请先在设置里填写');
    }
    final override = chatOverride;
    if (override != null) {
      return decodeHtmlEntities(
        await override(messages: messages, model: model),
      );
    }
    final selectedModel = model ?? await AiSettings.instance.model();
    final timeout = selectedModel.contains('reasoner')
        ? const Duration(seconds: 180)
        : const Duration(seconds: 90);
    final stopwatch = Stopwatch()..start();
    final chars =
        messages.fold<int>(0, (sum, m) => sum + (m['content']?.length ?? 0));
    AnalyticsService.instance.info(_tag, '请求开始', properties: {
      'model': selectedModel,
      'messages': messages.length,
      'chars': chars,
      'timeout_seconds': timeout.inSeconds,
    });

    http.Response resp;
    try {
      resp = await http
          .post(
            Uri.parse(_endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${key.trim()}',
            },
            body: jsonEncode({
              'model': selectedModel,
              'messages': messages,
              'stream': false,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      AnalyticsService.instance.warning(_tag, '请求超时', properties: {
        'model': selectedModel,
        'elapsed_ms': stopwatch.elapsedMilliseconds,
      });
      throw DeepSeekException(
        'DeepSeek 响应超时（${timeout.inSeconds} 秒）。选中的内容较多时请重试，或改用快模型。',
      );
    } on SocketException catch (e) {
      AnalyticsService.instance.warning(_tag, '网络连接失败', properties: {
        'error': e.toString(),
      });
      throw const DeepSeekException('无法连接 DeepSeek，请检查手机网络后重试');
    } on http.ClientException catch (e) {
      AnalyticsService.instance.warning(_tag, '网络请求失败', properties: {
        'error': e.toString(),
      });
      throw const DeepSeekException('网络请求失败，请检查连接后重试');
    }

    AnalyticsService.instance.info(_tag, '收到响应', properties: {
      'status': resp.statusCode,
      'elapsed_ms': stopwatch.elapsedMilliseconds,
    });
    if (resp.statusCode != 200) {
      final message = _errorMessage(resp);
      AnalyticsService.instance.warning(_tag, '服务端返回错误', properties: {
        'status': resp.statusCode,
        'message': message,
      });
      throw DeepSeekException(message);
    }

    final Map<String, dynamic> data;
    try {
      data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    } on FormatException {
      throw const DeepSeekException('模型返回了无法解析的内容，请再试一次');
    }
    final choices = data['choices'] as List<dynamic>?;
    if (choices == null || choices.isEmpty) {
      throw const DeepSeekException('模型没有返回内容');
    }
    final message = (choices.first as Map<String, dynamic>)['message']
        as Map<String, dynamic>?;
    final content = (message?['content'] as String?)?.trim();
    final reasoning = (message?['reasoning_content'] as String?)?.trim();
    final rawReply = (content?.isNotEmpty == true ? content : reasoning) ?? '';
    final reply = decodeHtmlEntities(rawReply);
    if (reply.isEmpty) {
      throw const DeepSeekException('模型返回为空，请再试一次');
    }
    AnalyticsService.instance.info(_tag, '请求成功', properties: {
      'elapsed_ms': stopwatch.elapsedMilliseconds,
      'reply_chars': reply.length,
    });
    return reply;
  }

  String _errorMessage(http.Response resp) {
    String? detail;
    try {
      final data = jsonDecode(utf8.decode(resp.bodyBytes));
      if (data is Map<String, dynamic>) {
        final error = data['error'];
        if (error is Map<String, dynamic>) {
          detail = (error['message'] as String?)?.trim();
        }
      }
    } on FormatException {
      detail = null;
    }
    if (detail != null && detail.length > 180) {
      detail = '${detail.substring(0, 180)}…';
    }

    final friendly = switch (resp.statusCode) {
      400 => '请求格式有误，请检查选中内容后重试',
      401 => 'API Key 无效，请到设置里重新填写',
      402 => 'DeepSeek 账户余额不足，请充值后重试',
      403 => '这个 API Key 没有访问该模型的权限',
      404 => '模型地址不可用，请稍后重试',
      422 => '请求参数不被模型接受，请减少选中的内容后重试',
      429 => '请求太频繁了，稍等片刻再试',
      >= 500 => 'DeepSeek 服务暂时不可用，请稍后再试',
      _ => '请求失败（${resp.statusCode}）',
    };
    return detail == null || detail.isEmpty ? friendly : '$friendly：$detail';
  }
}

class DeepSeekException implements Exception {
  const DeepSeekException(this.message);
  final String message;

  @override
  String toString() => message;
}
