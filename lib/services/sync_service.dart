import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'analytics_service.dart';
import 'capture_storage.dart';
import 'cycle_storage.dart';
import 'sync_snapshot.dart';

typedef SyncDatabaseProvider = Future<Database> Function();
typedef SyncPreferencesProvider = Future<SharedPreferences> Function();
typedef SyncBackupDirectoryProvider = Future<Directory> Function();

const List<String> kSyncPolicies = ['ask', 'local', 'remote'];
const List<String> _syncStatuses = ['idle', 'ok', 'error', 'conflict'];

const String _kEnabled = 'sync_enabled';
const String _kUrl = 'sync_url';
const String _kToken = 'sync_token';
const String _kPolicy = 'sync_policy';
const String _kLastRevision = 'sync_last_revision';
const String _kLastHash = 'sync_last_hash';
const String _kLastSyncAt = 'sync_last_sync_at';
const String _kStatus = 'sync_status';
const String _kError = 'sync_error';
const String _kLastAction = 'sync_last_action';

class SyncException implements Exception {
  const SyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SyncConfig {
  const SyncConfig({
    this.enabled = false,
    this.url = '',
    this.token = '',
    this.policy = 'ask',
  });

  final bool enabled;
  final String url;
  final String token;
  final String policy;

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'url': url,
        'token': token,
        'policy': policy,
      };
}

class _SyncState {
  _SyncState({
    this.lastRevision = 0,
    this.lastHash,
    this.lastSyncAt = 0,
    this.status = 'idle',
    this.error,
    this.lastAction,
  });

  int lastRevision;
  String? lastHash;
  int lastSyncAt;
  String status;
  String? error;
  String? lastAction;

  Map<String, dynamic> toJson() => {
        'lastRevision': lastRevision,
        'lastHash': lastHash,
        'lastSyncAt': lastSyncAt,
        'status': status,
        'error': error,
        'lastAction': lastAction,
      };
}

class _HttpResult {
  const _HttpResult({required this.data, this.conflict = false});

  final Map<String, dynamic> data;
  final bool conflict;
}

/// 手机端跨设备同步。
///
/// 与 Windows 端共用同一协议：`GET/PUT /api/state`，Bearer 令牌，整库快照，
/// 基于服务端 revision 与上次同步内容哈希做冲突检测。手机端直接读写本机
/// `sqflite` 数据库，不依赖桌面端运行。
class SyncService extends ChangeNotifier {
  SyncService._({
    SyncDatabaseProvider? capturesDatabase,
    SyncDatabaseProvider? cycleDatabase,
    SyncPreferencesProvider? preferences,
    SyncBackupDirectoryProvider? backupDirectory,
    http.Client? httpClient,
    DateTime Function()? now,
    String? deviceName,
    bool autoSyncEnabled = true,
  })  : _capturesDatabase =
            capturesDatabase ?? (() => CaptureStorage.instance.database),
        _cycleDatabase =
            cycleDatabase ?? (() => CycleStorage.instance.database),
        _preferences = preferences ?? SharedPreferences.getInstance,
        _backupDirectory = backupDirectory ?? _defaultBackupDirectory,
        _http = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null,
        _now = now ?? DateTime.now,
        _deviceName = deviceName ?? _detectDeviceName(),
        _autoSyncEnabled = autoSyncEnabled;

  /// 生产环境单例；测试用 [SyncService.test] 注入依赖。
  static final SyncService instance = SyncService._();

  @visibleForTesting
  factory SyncService.test({
    required SyncDatabaseProvider capturesDatabase,
    required SyncDatabaseProvider cycleDatabase,
    SyncPreferencesProvider? preferences,
    SyncBackupDirectoryProvider? backupDirectory,
    http.Client? httpClient,
    DateTime Function()? now,
    String deviceName = 'test-device',
    bool autoSyncEnabled = false,
  }) {
    return SyncService._(
      capturesDatabase: capturesDatabase,
      cycleDatabase: cycleDatabase,
      preferences: preferences,
      backupDirectory: backupDirectory,
      httpClient: httpClient,
      now: now,
      deviceName: deviceName,
      autoSyncEnabled: autoSyncEnabled,
    );
  }

  final SyncDatabaseProvider _capturesDatabase;
  final SyncDatabaseProvider _cycleDatabase;
  final SyncPreferencesProvider _preferences;
  final SyncBackupDirectoryProvider _backupDirectory;
  final http.Client _http;
  final bool _ownsHttpClient;
  final DateTime Function() _now;
  final String _deviceName;
  final bool _autoSyncEnabled;

  SyncConfig _config = const SyncConfig();
  _SyncState _state = _SyncState();
  Future<void>? _initFuture;
  bool _initialized = false;
  bool _running = false;
  bool _pending = false;
  Timer? _debounce;
  Timer? _periodic;

  /// 每次从云端成功拉取后递增，页面监听它来重新读取本地数据库。
  final ValueNotifier<int> dataVersion = ValueNotifier<int>(0);

  static Future<Directory> _defaultBackupDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'sync-backups'));
  }

  static String _detectDeviceName() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty && host.toLowerCase() != 'localhost') {
        return 'Android · $host';
      }
    } catch (_) {}
    return 'Android 手机';
  }

  Future<void> initialize() => _initFuture ??= _initialize();

  Future<void> _initialize() async {
    await _load();
    _initialized = true;
    if (_config.enabled && _autoSyncEnabled) {
      _startPeriodic();
      _scheduleAutoSync(const Duration(milliseconds: 600));
    }
  }

  Future<void> _load() async {
    final prefs = await _preferences();
    final policy = prefs.getString(_kPolicy);
    _config = SyncConfig(
      enabled: prefs.getBool(_kEnabled) ?? false,
      url: prefs.getString(_kUrl) ?? '',
      token: prefs.getString(_kToken) ?? '',
      policy: kSyncPolicies.contains(policy) ? policy! : 'ask',
    );
    final status = prefs.getString(_kStatus);
    _state = _SyncState(
      lastRevision: prefs.getInt(_kLastRevision) ?? 0,
      lastHash: prefs.getString(_kLastHash),
      lastSyncAt: prefs.getInt(_kLastSyncAt) ?? 0,
      status: _syncStatuses.contains(status) ? status! : 'idle',
      error: prefs.getString(_kError),
      lastAction: prefs.getString(_kLastAction),
    );
    if (!_config.enabled) {
      _state
        ..status = 'idle'
        ..error = null;
    }
  }

  Future<void> _saveConfig() async {
    final prefs = await _preferences();
    await Future.wait([
      prefs.setBool(_kEnabled, _config.enabled),
      prefs.setString(_kUrl, _config.url),
      prefs.setString(_kToken, _config.token),
      prefs.setString(_kPolicy, _config.policy),
    ]);
  }

  Future<void> _saveState() async {
    final prefs = await _preferences();
    final lastHash = _state.lastHash;
    final error = _state.error;
    final lastAction = _state.lastAction;
    await Future.wait([
      prefs.setInt(_kLastRevision, _state.lastRevision),
      lastHash == null
          ? prefs.remove(_kLastHash)
          : prefs.setString(_kLastHash, lastHash),
      prefs.setInt(_kLastSyncAt, _state.lastSyncAt),
      prefs.setString(_kStatus, _state.status),
      error == null ? prefs.remove(_kError) : prefs.setString(_kError, error),
      lastAction == null
          ? prefs.remove(_kLastAction)
          : prefs.setString(_kLastAction, lastAction),
    ]);
  }

  Map<String, dynamic> _statusPayload() => {
        'config': _config.toJson(),
        'state': _state.toJson(),
        'deviceName': _deviceName,
      };

  /// 返回 `{config, state, deviceName}`，字段与 Windows 端保持一致。
  Future<Map<String, dynamic>> status() async {
    await initialize();
    return _statusPayload();
  }

  String _normalizeUrl(String raw) =>
      raw.trim().replaceFirst(RegExp(r'/+$'), '');

  String _endpoint(String rawUrl) {
    var url = _normalizeUrl(rawUrl);
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      throw const SyncException('同步服务器地址需要以 http:// 或 https:// 开头');
    }
    if (!RegExp(r'/api/state$', caseSensitive: false).hasMatch(url)) {
      url = '$url/api/state';
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) {
      throw const SyncException('同步服务器地址格式不正确');
    }
    return url;
  }

  /// 保存同步配置；切换服务器或令牌会让旧的同步基线失效。
  Future<Map<String, dynamic>> setConfig({
    required bool enabled,
    required String url,
    required String token,
    required String policy,
  }) async {
    await initialize();
    final next = SyncConfig(
      enabled: enabled,
      url: _normalizeUrl(url),
      token: token.trim(),
      policy: kSyncPolicies.contains(policy) ? policy : 'ask',
    );
    if (next.url.isNotEmpty) _endpoint(next.url);
    if (next.enabled) {
      if (next.url.isEmpty) throw const SyncException('请填写同步服务器地址');
      if (next.token.isEmpty) throw const SyncException('请填写同步令牌');
    }

    final endpointChanged =
        next.url != _config.url || next.token != _config.token;
    final wasEnabled = _config.enabled;
    _config = next;
    await _saveConfig();

    if (endpointChanged) {
      _state = _SyncState();
      await _saveState();
    }

    if (!next.enabled) {
      _debounce?.cancel();
      _debounce = null;
      _periodic?.cancel();
      _periodic = null;
      _state
        ..status = 'idle'
        ..error = null;
      await _saveState();
    } else if (_autoSyncEnabled) {
      _startPeriodic();
      if (!wasEnabled || endpointChanged) {
        _scheduleAutoSync(const Duration(milliseconds: 600));
      }
    }
    notifyListeners();
    return _statusPayload();
  }

  void _startPeriodic() {
    _periodic?.cancel();
    if (!_autoSyncEnabled) return;
    _periodic = Timer.periodic(const Duration(seconds: 20), (_) {
      _runAutoSync();
    });
  }

  void _scheduleAutoSync(
      [Duration delay = const Duration(milliseconds: 2500)]) {
    if (!_initialized || !_autoSyncEnabled || !_config.enabled) return;
    _debounce?.cancel();
    _debounce = Timer(delay, _runAutoSync);
  }

  /// 本地数据库写入后调用，合并短时间内多次修改再一次上传。
  void markLocalDirty() {
    if (!_initialized || _state.status == 'conflict') return;
    _scheduleAutoSync();
  }

  /// App 回到前台时调用，尽快检查一次远端改动。
  void nudgeNow() {
    if (!_initialized) return;
    _scheduleAutoSync(const Duration(milliseconds: 500));
  }

  void _runAutoSync() {
    if (!_initialized || !_config.enabled) return;
    if (_running) {
      _pending = true;
      return;
    }
    if (_state.status == 'conflict') return;
    unawaited(_performAutoSync());
  }

  Future<void> _performAutoSync() async {
    try {
      await performSync();
    } catch (_) {
      // 自动同步失败的状态已写入 state，由设置页展示。
    }
  }

  Future<_HttpResult> _request(
    String method, {
    Map<String, dynamic>? body,
    String query = '',
  }) async {
    final uri = Uri.parse('${_endpoint(_config.url)}$query');
    final headers = <String, String>{
      'Authorization': 'Bearer ${_config.token}',
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    };

    http.Response response;
    try {
      final future = method == 'GET'
          ? _http.get(uri, headers: headers)
          : _http.put(uri, headers: headers, body: jsonEncode(body));
      response = await future.timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw const SyncException('同步请求超时，请检查网络');
    } catch (e) {
      final detail = e is SocketException ? e.message : e.toString();
      throw SyncException('无法连接同步服务器：$detail');
    }

    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) data = decoded.cast<String, dynamic>();
    } catch (_) {}

    if (response.statusCode == 409) {
      return _HttpResult(data: data ?? const {}, conflict: true);
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw SyncException('同步令牌不正确（HTTP ${response.statusCode}）');
    }
    if (response.statusCode == 404) {
      throw const SyncException('找不到同步接口，请检查服务器地址');
    }
    if (response.statusCode == 413) {
      throw const SyncException('同步数据过大，服务器拒绝保存');
    }
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data == null ||
        data['ok'] != true) {
      throw SyncException(
        (data != null ? data['error']?.toString() : null) ??
            '同步服务器返回错误（HTTP ${response.statusCode}）',
      );
    }
    return _HttpResult(data: data);
  }

  int _asInt(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  String _hashSnapshot(Map<String, dynamic> snapshot) {
    return sha256.convert(utf8.encode(jsonEncode(snapshot))).toString();
  }

  Future<String> _exportHash(Database capturesDb, Database cycleDb) async {
    return _hashSnapshot(await exportSyncSnapshot(capturesDb, cycleDb));
  }

  Future<void> _backupLocal(Map<String, dynamic> snapshot) async {
    try {
      final dir = await _backupDirectory();
      await dir.create(recursive: true);
      final now = _now();
      final stamp =
          now.toUtc().toIso8601String().replaceAll(RegExp('[:.]'), '-');
      final file = File(p.join(dir.path, 'local-$stamp.json'));
      await file.writeAsString(jsonEncode({
        'createdAt': now.millisecondsSinceEpoch,
        'kind': 'local',
        'snapshot': snapshot,
      }));
      final files = await dir
          .list()
          .where((e) =>
              e is File &&
              e.path.endsWith('.json') &&
              p.basename(e.path).startsWith('local-'))
          .toList();
      files.sort((a, b) => a.path.compareTo(b.path));
      while (files.length > 10) {
        final oldest = files.removeAt(0);
        try {
          await oldest.delete();
        } catch (_) {}
      }
    } catch (e) {
      // 备份失败不应阻止同步拉取；与 Windows 端行为保持一致。
      AnalyticsService.instance.warning(
        'SyncService',
        '同步前备份本地快照失败',
        properties: {'error': e.toString()},
      );
    }
  }

  Future<Map<String, dynamic>> _enterConflict(
    bool manual,
    Map<String, dynamic> info,
  ) async {
    _state
      ..status = 'conflict'
      ..error = null;
    await _saveState();
    notifyListeners();
    return {
      'status': 'conflict',
      'action': 'conflict',
      'revision': _asInt(info['revision']),
      'updatedAt': _asInt(info['updatedAt']),
      'deviceName': info['deviceName']?.toString() ?? '',
    };
  }

  Future<Map<String, dynamic>> _pushSnapshot(
    Database capturesDb,
    Database cycleDb, {
    required Map<String, dynamic> snapshot,
    required String localHash,
    required int baseRevision,
    required bool manual,
  }) async {
    final resp = await _request(
      'PUT',
      body: {
        'baseRevision': baseRevision,
        'deviceName': _deviceName,
        'snapshot': snapshot,
      },
    );
    if (resp.conflict) return _enterConflict(manual, resp.data);

    final newRevision = _asInt(resp.data['revision']);
    _state
      ..lastRevision = newRevision > 0 ? newRevision : baseRevision + 1
      ..lastHash = localHash
      ..lastSyncAt = _now().millisecondsSinceEpoch
      ..status = 'ok'
      ..error = null
      ..lastAction = 'push';
    await _saveState();
    if (await _exportHash(capturesDb, cycleDb) != localHash) {
      _pending = true;
    }
    notifyListeners();
    return {
      'status': 'ok',
      'action': 'push',
      'revision': _state.lastRevision,
      'updatedAt': _asInt(resp.data['updatedAt']),
    };
  }

  /// 执行一次同步。
  ///
  /// 手动调用时网络/校验错误会抛出 [SyncException]；自动同步返回包含
  /// `status: error` 的结果。冲突始终以 `status: conflict` 返回。
  Future<Map<String, dynamic>> performSync({
    bool manual = false,
    String? policyOverride,
  }) async {
    await initialize();
    if (!_config.enabled) {
      const message = '同步未启用：请先填写服务器地址和令牌，并打开“启用同步”';
      if (manual) throw const SyncException(message);
      return const {'status': 'error', 'error': message};
    }
    if (_running) {
      _pending = true;
      return const {'status': 'busy'};
    }

    _running = true;
    try {
      final policy =
          policyOverride != null && kSyncPolicies.contains(policyOverride)
              ? policyOverride
              : _config.policy;
      final capturesDb = await _capturesDatabase();
      final cycleDb = await _cycleDatabase();

      final localSnapshot = await exportSyncSnapshot(capturesDb, cycleDb);
      final localHash = _hashSnapshot(localSnapshot);
      final localEmpty = isSyncSnapshotEmpty(localSnapshot);
      final lastHash = _state.lastHash;
      final lastRevision = _state.lastRevision;
      final neverSynced = lastHash == null;

      final remote = await _request(
        'GET',
        query: lastRevision > 0 ? '?rev=$lastRevision' : '',
      );
      if (remote.conflict) return _enterConflict(manual, remote.data);
      final remoteData = remote.data;
      final remoteRevision = _asInt(remoteData['revision']);

      // 服务端自上次同步后没变：只上传本地修改，不下载整份快照。
      if (remoteData['unchanged'] == true && remoteRevision == lastRevision) {
        if (lastHash != null && localHash == lastHash) {
          _state
            ..status = 'ok'
            ..error = null
            ..lastSyncAt = _now().millisecondsSinceEpoch
            ..lastAction = 'noop';
          await _saveState();
          notifyListeners();
          return {
            'status': 'ok',
            'action': 'noop',
            'revision': remoteRevision,
            'updatedAt': _asInt(remoteData['updatedAt']),
            'unchanged': true,
          };
        }
        return _pushSnapshot(
          capturesDb,
          cycleDb,
          snapshot: localSnapshot,
          localHash: localHash,
          baseRevision: remoteRevision,
          manual: manual,
        );
      }

      final rawRemote = remoteData['snapshot'];
      final remoteSnapshot =
          rawRemote is Map ? rawRemote.cast<String, dynamic>() : null;

      String action;
      if (remoteSnapshot == null) {
        action = localEmpty ? 'noop' : 'push';
      } else if (neverSynced) {
        if (localEmpty) {
          action = 'pull';
        } else {
          action = policy == 'remote'
              ? 'pull'
              : policy == 'local'
                  ? 'push'
                  : 'conflict';
        }
      } else if (remoteRevision == lastRevision) {
        action = localHash != lastHash ? 'push' : 'noop';
      } else {
        final dirty = localHash != lastHash;
        if (!dirty) {
          action = 'pull';
        } else {
          action = policy == 'remote'
              ? 'pull'
              : policy == 'local'
                  ? 'push'
                  : 'conflict';
        }
      }

      if (action == 'conflict') {
        return _enterConflict(manual, {
          'revision': remoteRevision,
          'updatedAt': remoteData['updatedAt'],
          'deviceName': remoteData['deviceName'],
        });
      }

      if (action == 'pull') {
        // 网络请求期间本地若被修改，放弃本次覆盖，稍后重新拉取并以最新远端为准。
        if (await _exportHash(capturesDb, cycleDb) != localHash) {
          _pending = true;
          return const {'status': 'retry'};
        }
        await _backupLocal(localSnapshot);
        await importSyncSnapshot(capturesDb, cycleDb, remoteSnapshot);
        final newHash = await _exportHash(capturesDb, cycleDb);
        _state
          ..lastRevision = remoteRevision
          ..lastHash = newHash
          ..lastSyncAt = _now().millisecondsSinceEpoch
          ..status = 'ok'
          ..error = null
          ..lastAction = 'pull';
        await _saveState();
        dataVersion.value += 1;
        notifyListeners();
        return {
          'status': 'ok',
          'action': 'pull',
          'revision': remoteRevision,
          'updatedAt': _asInt(remoteData['updatedAt']),
          'deviceName': remoteData['deviceName']?.toString() ?? '',
        };
      }

      if (action == 'push') {
        return _pushSnapshot(
          capturesDb,
          cycleDb,
          snapshot: localSnapshot,
          localHash: localHash,
          baseRevision: remoteRevision,
          manual: manual,
        );
      }

      // noop：记录成功检查；首次同步时同时建立本地基线。
      _state
        ..lastRevision = remoteRevision
        ..lastSyncAt = _now().millisecondsSinceEpoch
        ..status = 'ok'
        ..error = null
        ..lastAction = 'noop';
      if (neverSynced) _state.lastHash = localHash;
      await _saveState();
      notifyListeners();
      return {
        'status': 'ok',
        'action': 'noop',
        'revision': remoteRevision,
        'updatedAt': _asInt(remoteData['updatedAt']),
      };
    } catch (e) {
      final message = e is SyncException
          ? e.message
          : e is SyncSnapshotException
              ? e.message
              : e.toString();
      _state
        ..status = 'error'
        ..error = message;
      await _saveState();
      notifyListeners();
      if (manual) {
        throw e is SyncException ? e : SyncException(message);
      }
      return {'status': 'error', 'error': message};
    } finally {
      _running = false;
      if (_pending) {
        _pending = false;
        if (_config.enabled && _autoSyncEnabled) {
          _scheduleAutoSync(const Duration(milliseconds: 1200));
        }
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _periodic?.cancel();
    dataVersion.dispose();
    if (_ownsHttpClient) _http.close();
    super.dispose();
  }
}
