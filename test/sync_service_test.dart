import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/cycle_storage.dart';
import 'package:float/services/sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tempDir;
  late _FakeSyncServer server;
  late SyncService service;

  Future<void> addCapture(String content) async {
    await CaptureStorage.instance.insert(
      CaptureItem(
        content: content,
        sourceHint: 'phone',
        capturedAt: DateTime(2026, 12, 1, 10),
      ),
    );
  }

  Future<void> configure({
    String policy = 'ask',
    String? token,
    String? url,
  }) async {
    await service.setConfig(
      enabled: true,
      url: url ?? server.uri.toString(),
      token: token ?? server.token,
      policy: policy,
    );
  }

  Future<List<String>> localContents() async {
    return (await CaptureStorage.instance.getAll())
        .map((item) => item.content)
        .toList();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CaptureStorage.instance.closeForTesting();
    await CycleStorage.instance.closeForTesting();
    tempDir = await Directory.systemTemp.createTemp('float-sync-test-');
    CaptureStorage.instance.testDbPath = p.join(tempDir.path, 'captures.db');
    CycleStorage.instance.testDbPath = p.join(tempDir.path, 'cycle.db');
    server = _FakeSyncServer();
    await server.start();
    service = SyncService.test(
      capturesDatabase: () => CaptureStorage.instance.database,
      cycleDatabase: () => CycleStorage.instance.database,
      backupDirectory: () async => Directory(p.join(tempDir.path, 'backups')),
      now: () => DateTime.utc(2026, 12, 27, 3, 30),
    );
  });

  tearDown(() async {
    service.dispose();
    await server.close();
    await CaptureStorage.instance.closeForTesting();
    await CycleStorage.instance.closeForTesting();
    CaptureStorage.instance.testDbPath = null;
    CycleStorage.instance.testDbPath = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('首次同步把手机数据上传到空云端，后续只增量上传', () async {
    await configure();
    await addCapture('手机想法 1');

    var result = await service.performSync(manual: true);
    expect(result['status'], 'ok');
    expect(result['action'], 'push');
    expect(result['revision'], 1);
    expect(server.revision, 1);
    expect(server.snapshot?['captures']['captures'], hasLength(1));
    expect(
      server.snapshot?['captures']['captures'][0]['content'],
      '手机想法 1',
    );
    expect(server.snapshot?['cycle']['cycle_settings'], isEmpty);
    expect(server.lastDeviceName, 'test-device');

    var status = await service.status();
    expect(status['state']['lastRevision'], 1);
    expect(status['state']['lastHash'], isNotNull);
    expect(status['state']['status'], 'ok');

    result = await service.performSync(manual: true);
    expect(result['action'], 'noop');
    expect(server.revision, 1);

    await addCapture('手机想法 2');
    result = await service.performSync(manual: true);
    expect(result['action'], 'push');
    expect(result['revision'], 2);
    expect(server.snapshot?['captures']['captures'], hasLength(2));
    expect(server.unchangedGetCount, greaterThanOrEqualTo(1));
  });

  test('云端有新版本且手机未修改时拉取，刷新数据版本并备份本机', () async {
    await configure();
    await addCapture('手机原有想法');
    await service.performSync(manual: true);

    var pulled = 0;
    service.dataVersion.addListener(() => pulled++);
    _addRemoteCapture(server, '电脑上的新想法');

    final result = await service.performSync(manual: true);
    expect(result['status'], 'ok');
    expect(result['action'], 'pull');
    expect(result['revision'], 2);
    expect(result['deviceName'], '另一台电脑');
    expect(pulled, 1);
    expect(await localContents(), unorderedEquals(['手机原有想法', '电脑上的新想法']));

    final status = await service.status();
    expect(status['state']['lastRevision'], 2);
    expect(status['state']['lastAction'], 'pull');
    expect(status['state']['status'], 'ok');

    final backups = Directory(p.join(tempDir.path, 'backups'))
        .listSync()
        .whereType<File>()
        .toList();
    expect(backups, hasLength(1));
    final backup =
        jsonDecode(backups.single.readAsStringSync()) as Map<String, dynamic>;
    expect(backup['kind'], 'local');
    expect(backup['snapshot']['captures']['captures'], hasLength(1));
    expect(
      backup['snapshot']['captures']['captures'][0]['content'],
      '手机原有想法',
    );

    final second = await service.performSync(manual: true);
    expect(second['action'], 'noop');
  });

  test('手机为空、云端有数据时首次自动采用云端', () async {
    await configure(policy: 'ask');
    server.revision = 1;
    server.snapshot = _snapshotWithCapture(1, '电脑上的想法');
    server.updatedAt = 1000;
    server.lastDeviceName = 'Windows PC';

    final result = await service.performSync(manual: true);
    expect(result['status'], 'ok');
    expect(result['action'], 'pull');
    expect(await localContents(), ['电脑上的想法']);
    expect(await CycleStorage.instance.getSettings().then((s) => s.onboarded),
        isFalse);
  });

  test('两边都有未同步修改且策略为询问时进入冲突，可手动保留本机', () async {
    await configure();
    await addCapture('共同基线');
    await service.performSync(manual: true);

    await addCapture('手机离线新增');
    _addRemoteCapture(server, '电脑离线新增');

    var result = await service.performSync(manual: true);
    expect(result['status'], 'conflict');
    expect(result['action'], 'conflict');
    expect(result['deviceName'], '另一台电脑');
    expect((await service.status())['state']['status'], 'conflict');
    expect(await localContents(), ['共同基线', '手机离线新增']);

    result = await service.performSync(manual: true, policyOverride: 'local');
    expect(result['status'], 'ok');
    expect(result['action'], 'push');
    expect(result['revision'], 3);
    expect(server.snapshot?['captures']['captures'], hasLength(2));
    expect(
      server.snapshot?['captures']['captures']
          .map((row) => row['content'])
          .toList(),
      ['共同基线', '手机离线新增'],
    );
    expect((await service.status())['state']['status'], 'ok');
  });

  test('冲突时采用云端会覆盖手机，覆盖前的手机数据留在备份中', () async {
    await configure();
    await addCapture('共同基线');
    await service.performSync(manual: true);

    await addCapture('手机离线新增');
    _addRemoteCapture(server, '电脑离线新增');
    expect((await service.performSync(manual: true))['status'], 'conflict');

    final result =
        await service.performSync(manual: true, policyOverride: 'remote');
    expect(result['status'], 'ok');
    expect(result['action'], 'pull');
    expect(await localContents(), unorderedEquals(['共同基线', '电脑离线新增']));

    final backups = Directory(p.join(tempDir.path, 'backups'))
        .listSync()
        .whereType<File>()
        .toList();
    expect(backups, hasLength(1));
    final backup =
        jsonDecode(backups.single.readAsStringSync()) as Map<String, dynamic>;
    expect(
      backup['snapshot']['captures']['captures']
          .map((row) => row['content'])
          .toList(),
      ['共同基线', '手机离线新增'],
    );
  });

  test('上传时服务端返回 409 会进入冲突，之后可按策略解决', () async {
    await configure();
    await addCapture('手机想法');
    server.forceConflictOnPut = true;

    final result = await service.performSync(manual: true);
    expect(result['status'], 'conflict');
    expect(server.revision, 0);
    expect((await service.status())['state']['status'], 'conflict');

    final resolved =
        await service.performSync(manual: true, policyOverride: 'local');
    expect(resolved['status'], 'ok');
    expect(resolved['action'], 'push');
    expect(server.revision, 1);
  });

  test('远端快照损坏时报错且不覆盖手机数据', () async {
    await configure();
    await addCapture('手机原有想法');
    await service.performSync(manual: true);
    server.bumpRemote((snapshot) {
      (snapshot['captures'] as Map<String, dynamic>).remove('capture_appends');
    });

    await expectLater(
      service.performSync(manual: true),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'message',
          contains('capture_appends'),
        ),
      ),
    );
    expect(await localContents(), ['手机原有想法']);
    final status = await service.status();
    expect(status['state']['status'], 'error');
    expect(status['state']['error'], contains('capture_appends'));
  });

  test('配置校验、URL 规范化与切换令牌重置同步基线', () async {
    await expectLater(
      service.setConfig(
        enabled: true,
        url: '',
        token: '',
        policy: 'ask',
      ),
      throwsA(isA<SyncException>()),
    );
    await expectLater(
      service.setConfig(
        enabled: true,
        url: 'ftp://example.com',
        token: 'token',
        policy: 'ask',
      ),
      throwsA(isA<SyncException>()),
    );

    await configure();
    await addCapture('手机想法');
    await service.performSync(manual: true);

    var status = await service.status();
    expect(status['config']['url'], server.uri.toString());
    expect(status['state']['lastRevision'], 1);

    // 只多了一个结尾斜杠，不应视为换服务器。
    await configure(url: '${server.uri}/');
    status = await service.status();
    expect(status['state']['lastRevision'], 1);
    expect(status['config']['url'], server.uri.toString());

    server.token = 'new-token';
    await configure(token: 'new-token');
    status = await service.status();
    expect(status['state']['lastRevision'], 0);
    expect(status['state']['lastHash'], isNull);
    expect(status['state']['status'], 'idle');

    await service.setConfig(
      enabled: false,
      url: server.uri.toString(),
      token: 'new-token',
      policy: 'ask',
    );
    status = await service.status();
    expect(status['config']['enabled'], isFalse);
    expect(status['state']['status'], 'idle');
  });

  test('令牌错误会记录错误状态，手动同步抛出可读异常', () async {
    await configure(token: 'wrong-token');
    await addCapture('手机想法');

    await expectLater(
      service.performSync(manual: true),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'message',
          contains('同步令牌不正确'),
        ),
      ),
    );
    final status = await service.status();
    expect(status['state']['status'], 'error');
    expect(status['state']['error'], contains('同步令牌不正确'));
    expect(server.revision, 0);
  });
}

Map<String, dynamic> _snapshotWithCapture(int id, String content) {
  return {
    'format': 1,
    'app': 'float',
    'captures': {
      'captures': [
        {
          'id': id,
          'content': content,
          'reaction': null,
          'source_hint': 'pc',
          'captured_at': 1700000000000,
        },
      ],
      'capture_appends': <Map<String, dynamic>>[],
      'chat_sessions': <Map<String, dynamic>>[],
      'chat_messages': <Map<String, dynamic>>[],
    },
    'cycle': {
      'period_episodes': <Map<String, dynamic>>[],
      'day_records': <Map<String, dynamic>>[],
      'cycle_settings': <Map<String, dynamic>>[],
    },
  };
}

void _addRemoteCapture(_FakeSyncServer server, String content) {
  server.bumpRemote((snapshot) {
    final group = snapshot['captures'] as Map<String, dynamic>;
    final rows = group['captures'] as List;
    var nextId = 1;
    for (final row in rows) {
      final id = ((row as Map)['id'] as num).toInt();
      if (id >= nextId) nextId = id + 1;
    }
    rows.add({
      'id': nextId,
      'content': content,
      'reaction': null,
      'source_hint': 'pc',
      'captured_at': 1700000000000 + nextId,
    });
  });
}

class _FakeSyncServer {
  HttpServer? _server;
  String token = 'test-secret-token';
  int revision = 0;
  int updatedAt = 0;
  String? lastDeviceName;
  Map<String, dynamic>? snapshot;
  int getCount = 0;
  int unchangedGetCount = 0;
  int putAttempts = 0;
  bool forceConflictOnPut = false;

  Uri get uri => Uri.parse('http://127.0.0.1:${_server!.port}');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((request) {
      unawaited(_handle(request));
    });
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
  }

  void bumpRemote(void Function(Map<String, dynamic> snapshot) mutate) {
    final copy = jsonDecode(jsonEncode(snapshot)) as Map<String, dynamic>;
    mutate(copy);
    revision += 1;
    snapshot = copy;
    updatedAt = 1000 + revision;
    lastDeviceName = '另一台电脑';
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      response.headers.contentType = ContentType.json;
      if (!request.uri.path.endsWith('/api/state')) {
        await _send(response, 404, {'ok': false, 'error': 'not found'});
        return;
      }
      if (request.headers.value(HttpHeaders.authorizationHeader) !=
          'Bearer $token') {
        await _send(response, 401, {'ok': false, 'error': 'unauthorized'});
        return;
      }
      if (request.method == 'GET') {
        getCount += 1;
        final known = int.tryParse(request.uri.queryParameters['rev'] ?? '');
        if (revision > 0 && known == revision) {
          unchangedGetCount += 1;
          await _send(response, 200, {
            'ok': true,
            'revision': revision,
            'updatedAt': updatedAt,
            'deviceName': lastDeviceName,
            'unchanged': true,
          });
        } else {
          await _send(response, 200, {
            'ok': true,
            'revision': revision,
            'updatedAt': updatedAt,
            'deviceName': lastDeviceName,
            'snapshot': snapshot,
          });
        }
        return;
      }
      if (request.method == 'PUT') {
        putAttempts += 1;
        final text = await utf8.decoder.bind(request).join();
        final body = jsonDecode(text) as Map<String, dynamic>;
        final baseRevision = (body['baseRevision'] as num?)?.toInt() ?? -1;
        if (forceConflictOnPut || baseRevision != revision) {
          forceConflictOnPut = false;
          await _send(response, 409, {
            'ok': false,
            'error': 'conflict',
            'revision': revision,
            'updatedAt': updatedAt,
            'deviceName': lastDeviceName,
          });
          return;
        }
        revision += 1;
        snapshot = body['snapshot'] as Map<String, dynamic>;
        lastDeviceName = body['deviceName'] as String?;
        updatedAt = 1000 + revision;
        await _send(response, 200, {
          'ok': true,
          'revision': revision,
          'updatedAt': updatedAt,
        });
        return;
      }
      await _send(response, 405, {'ok': false, 'error': 'method not allowed'});
    } catch (e) {
      try {
        await _send(response, 500, {'ok': false, 'error': '$e'});
      } catch (_) {}
    }
  }

  Future<void> _send(
    HttpResponse response,
    int status,
    Map<String, dynamic> body,
  ) async {
    response.statusCode = status;
    response.write(jsonEncode(body));
    await response.close();
  }
}
