import 'package:flutter/foundation.dart';

import 'bridge.dart';

/// 跨设备同步（Windows 端由 Electron 主进程执行，手机端由同步逻辑执行）。
/// 这里只负责在设置页读写同步配置和触发立即同步。
class SyncService {
  SyncService._();
  static final SyncService instance = SyncService._();

  /// Shared UI 代码监听该通知器；Windows 端拉取后由 Electron 刷新整个页面。
  final ValueNotifier<int> dataVersion = ValueNotifier<int>(0);

  /// 返回 {config: {enabled,url,token,policy}, state: {...}, deviceName}
  static Future<Map<String, dynamic>> status() async {
    return Bridge.callMap('syncStatus');
  }

  static Future<Map<String, dynamic>> setConfig({
    required bool enabled,
    required String url,
    required String token,
    required String policy,
  }) async {
    return Bridge.callMap('syncSetConfig', {
      'enabled': enabled,
      'url': url,
      'token': token,
      'policy': policy,
    });
  }

  /// 手动同步。policy 可临时指定 'local'（本机优先）或 'remote'（云端优先）。
  /// 返回 {status: ok|conflict|noop|error, action: pull|push|noop|conflict, ...}
  static Future<Map<String, dynamic>> syncNow({String? policy}) async {
    return Bridge.callMap('syncNow', {if (policy != null) 'policy': policy});
  }

  /// 从云端拉取数据后刷新主窗口（重新加载本地数据）。
  static Future<void> reloadMain() async {
    await Bridge.call('reloadMain');
  }
}
