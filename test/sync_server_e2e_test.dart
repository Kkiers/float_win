import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/cycle_settings.dart';
import 'package:float/models/period_episode.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/cycle_storage.dart';
import 'package:float/services/sync_service.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 真实 Node 同步服务器兼容性测试，默认跳过。
///
/// 运行：
///   $env:FLOAT_RUN_SERVER_E2E = '1'
///   flutter test test/sync_server_e2e_test.dart
bool _runE2e() {
  if (Platform.environment['FLOAT_RUN_SERVER_E2E'] != '1') return false;
  try {
    final result = Process.runSync('node', ['--version']);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test(
    '手机客户端可与仓库内真实同步服务器上传、拉取并保留备份',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('float-sync-e2e-');
      final dataDir = Directory(p.join(tempDir.path, 'server-data'));
      const token = 'e2e-secret-token-1234567890';
      final port = await _freePort();
      final logs = <String>[];

      Process? process;
      SyncService? service;
      final httpClient = http.Client();
      try {
        SharedPreferences.setMockInitialValues({});
        CaptureStorage.instance.testDbPath =
            p.join(tempDir.path, 'captures.db');
        CycleStorage.instance.testDbPath = p.join(tempDir.path, 'cycle.db');
        await CaptureStorage.instance.closeForTesting();
        await CycleStorage.instance.closeForTesting();

        process = await Process.start(
          'node',
          [p.join(Directory.current.path, 'server', 'sync-server.mjs')],
          environment: {
            ...Platform.environment,
            'HOST': '127.0.0.1',
            'PORT': '$port',
            'DATA_DIR': dataDir.path,
            'FLOAT_SYNC_TOKEN': token,
            'HISTORY_KEEP': '5',
          },
        );
        process.stdout.transform(utf8.decoder).listen(logs.add);
        process.stderr.transform(utf8.decoder).listen(logs.add);

        final baseUrl = 'http://127.0.0.1:$port';
        await _waitForHealth(httpClient, baseUrl, logs);

        service = SyncService.test(
          capturesDatabase: () => CaptureStorage.instance.database,
          cycleDatabase: () => CycleStorage.instance.database,
          backupDirectory: () async =>
              Directory(p.join(tempDir.path, 'sync-backups')),
        );
        await service.setConfig(
          enabled: true,
          url: baseUrl,
          token: token,
          policy: 'ask',
        );

        final phoneCaptureId = await CaptureStorage.instance.insert(
          CaptureItem(
            content: '手机端真实服务器同步',
            sourceHint: 'phone',
            capturedAt: DateTime(2026, 12, 27, 11),
          ),
        );
        await CaptureStorage.instance.setFavorite(
          phoneCaptureId,
          favorite: true,
          note: '端到端收藏备注',
          position: const Offset(10, 20),
        );
        final syncTag = await CaptureStorage.instance.createTag('同步标签');
        await CaptureStorage.instance.setTagsForCapture(
          phoneCaptureId,
          [syncTag.id!],
        );
        await CycleStorage.instance.saveSettings(
          const CycleSettings(
            typicalCycleLength: 31,
            typicalPeriodLength: 6,
            onboarded: true,
          ),
        );
        await CycleStorage.instance.insertEpisode(
          PeriodEpisode(
            startDate: DateTime(2026, 12, 20),
            endDate: DateTime(2026, 12, 25),
          ),
        );

        var result = await service.performSync(manual: true);
        expect(result['status'], 'ok', reason: logs.join());
        expect(result['action'], 'push');
        expect(result['revision'], 1);

        final stateFile = File(p.join(dataDir.path, 'state.json'));
        final state =
            jsonDecode(stateFile.readAsStringSync()) as Map<String, dynamic>;
        final snapshot = state['snapshot'] as Map<String, dynamic>;
        expect(
          snapshot['captures']['captures'][0]['content'],
          '手机端真实服务器同步',
        );
        expect(
            snapshot['cycle']['cycle_settings'][0]['typical_cycle_length'], 31);
        expect(
          snapshot['captures']['captures'][0]['favorite_note'],
          '端到端收藏备注',
        );
        expect(snapshot['captures']['favorite_nodes'], hasLength(1));
        expect(snapshot['captures']['tags'], hasLength(5));
        expect(snapshot['captures']['capture_tags'], hasLength(1));

        // 模拟 Windows 端通过同一 HTTP 协议提交一份新快照。
        final remote = jsonDecode(jsonEncode(snapshot)) as Map<String, dynamic>;
        final remoteCaptures = remote['captures']['captures'] as List<dynamic>;
        remoteCaptures.add({
          'id': 100,
          'content': '电脑端通过协议新增',
          'reaction': null,
          'source_hint': 'pc',
          'captured_at': 1700000000000,
        });
        final putResponse = await httpClient.put(
          Uri.parse('$baseUrl/api/state'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'baseRevision': 1,
            'deviceName': 'Windows PC',
            'snapshot': remote,
          }),
        );
        expect(putResponse.statusCode, 200, reason: putResponse.body);

        result = await service.performSync(manual: true);
        expect(result['status'], 'ok', reason: logs.join());
        expect(result['action'], 'pull');
        expect(result['revision'], 2);
        expect(result['deviceName'], 'Windows PC');

        final items = await CaptureStorage.instance.getAll();
        expect(
          items.map((item) => item.content),
          unorderedEquals(['手机端真实服务器同步', '电脑端通过协议新增']),
        );
        expect(
            (await CycleStorage.instance.getSettings()).typicalCycleLength, 31);
        expect(await CycleStorage.instance.getAllEpisodes(), hasLength(1));
        final restoredPhoneCapture = items.firstWhere(
          (item) => item.content == '手机端真实服务器同步',
        );
        expect(restoredPhoneCapture.isFavorite, isTrue);
        expect(restoredPhoneCapture.favoriteNote, '端到端收藏备注');
        expect(
          restoredPhoneCapture.tags.map((tag) => tag.name),
          contains('同步标签'),
        );

        final backups = Directory(p.join(tempDir.path, 'sync-backups'))
            .listSync()
            .whereType<File>()
            .toList();
        expect(backups, hasLength(1));
        final backup = jsonDecode(backups.single.readAsStringSync())
            as Map<String, dynamic>;
        expect(backup['snapshot']['captures']['captures'], hasLength(1));

        // 服务器覆盖前保留了上一版历史。
        final history = Directory(p.join(dataDir.path, 'history'))
            .listSync()
            .whereType<File>()
            .toList();
        expect(history, hasLength(1));
      } finally {
        service?.dispose();
        httpClient.close();
        process?.kill();
        if (process != null) {
          await process.exitCode.timeout(
            const Duration(seconds: 5),
            onTimeout: () {
              process?.kill(ProcessSignal.sigkill);
              return -1;
            },
          );
        }
        await CaptureStorage.instance.closeForTesting();
        await CycleStorage.instance.closeForTesting();
        CaptureStorage.instance.testDbPath = null;
        CycleStorage.instance.testDbPath = null;
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    },
    skip: !_runE2e(),
  );
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _waitForHealth(
  http.Client client,
  String baseUrl,
  List<String> logs,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (DateTime.now().isBefore(deadline)) {
    try {
      final response = await client
          .get(Uri.parse('$baseUrl/health'))
          .timeout(const Duration(seconds: 2));
      if (response.statusCode == 200) return;
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  throw StateError('同步服务器未在 20 秒内就绪：\n${logs.join()}');
}
