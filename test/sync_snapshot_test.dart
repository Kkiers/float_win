import 'dart:io';

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/chat_highlight.dart';
import 'package:float/models/cycle_settings.dart';
import 'package:float/models/day_record.dart';
import 'package:float/models/period_episode.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/chat_storage.dart';
import 'package:float/services/cycle_storage.dart';
import 'package:float/services/sync_snapshot.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await CaptureStorage.instance.closeForTesting();
    await CycleStorage.instance.closeForTesting();
    tempDir = await Directory.systemTemp.createTemp('float-snapshot-test-');
    CaptureStorage.instance.testDbPath = p.join(tempDir.path, 'captures.db');
    CycleStorage.instance.testDbPath = p.join(tempDir.path, 'cycle.db');
  });

  tearDown(() async {
    await CaptureStorage.instance.closeForTesting();
    await CycleStorage.instance.closeForTesting();
    CaptureStorage.instance.testDbPath = null;
    CycleStorage.instance.testDbPath = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> seedAllTables() async {
    final captureId = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '手机上的想法',
        reaction: '不错',
        sourceHint: 'manual',
        capturedAt: DateTime(2026, 12, 1, 9, 30),
      ),
    );
    await CaptureStorage.instance.appendBlock(captureId, '追加的一段');
    final sessionId =
        await ChatStorage.instance.createSession(captureId, 'thinker');
    await ChatStorage.instance.addMessage(sessionId, 'user', '继续想想');
    await ChatStorage.instance.addMessage(sessionId, 'assistant', '好主意');
    await CycleStorage.instance.saveSettings(
      const CycleSettings(
        typicalCycleLength: 30,
        typicalPeriodLength: 6,
        onboarded: true,
      ),
    );
    await CycleStorage.instance.insertEpisode(
      PeriodEpisode(
        startDate: DateTime(2026, 12, 2),
        endDate: DateTime(2026, 12, 6),
      ),
    );
    await CycleStorage.instance.upsertDayRecord(
      DayRecord(
        date: '2026-12-02',
        flow: FlowLevel.medium,
        cramps: CrampLevel.mild,
        note: '按天记录',
      ),
    );
  }

  test('快照覆盖核心表、收藏与标签扩展表，按 Windows 端字段顺序导出', () async {
    await seedAllTables();
    final snapshot = await exportSyncSnapshot(
      await CaptureStorage.instance.database,
      await CycleStorage.instance.database,
    );

    expect(snapshot['format'], 1);
    expect(snapshot['app'], 'float');
    final captures = snapshot['captures'] as Map<String, dynamic>;
    expect(
      (captures['captures'] as List).single,
      {
        'id': 1,
        'content': '手机上的想法',
        'reaction': '不错',
        'source_hint': 'manual',
        'captured_at': DateTime(2026, 12, 1, 9, 30).millisecondsSinceEpoch,
        'favorite_at': null,
        'favorite_note': null,
        'tag_status': 'pending',
        'tag_generated_at': null,
      },
    );
    expect((captures['capture_appends'] as List), hasLength(1));
    expect((captures['chat_sessions'] as List), hasLength(1));
    expect((captures['chat_messages'] as List), hasLength(2));
    expect((captures['tags'] as List), hasLength(4));
    expect((captures['capture_tags'] as List), isEmpty);
    expect((captures['favorite_nodes'] as List), isEmpty);
    expect((captures['favorite_links'] as List), isEmpty);
    expect((captures['chat_highlights'] as List), isEmpty);
    expect(
      (captures['app_meta'] as List).where(
        (row) => row['key'] == 'favorite_layout_version',
      ),
      hasLength(1),
    );
    final cycle = snapshot['cycle'] as Map<String, dynamic>;
    expect((cycle['period_episodes'] as List), hasLength(1));
    expect((cycle['day_records'] as List), hasLength(1));
    expect((cycle['cycle_settings'] as List), hasLength(1));
    expect(isSyncSnapshotEmpty(snapshot), isFalse);
  });

  test('收藏星标、标签、对话标题与高亮在导入导出后完整保留', () async {
    final first = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '第一条收藏',
        capturedAt: DateTime(2026, 12, 1, 10),
      ),
    );
    final second = await CaptureStorage.instance.insert(
      CaptureItem(
        content: '第二条收藏',
        capturedAt: DateTime(2026, 12, 1, 11),
      ),
    );
    await CaptureStorage.instance.setFavorite(
      first,
      favorite: true,
      note: '我的星标备注',
      position: const Offset(12.5, 34.5),
    );
    await CaptureStorage.instance.setFavorite(second, favorite: true);
    expect(
      await CaptureStorage.instance.addFavoriteLink(
        fromCaptureId: first,
        toCaptureId: second,
      ),
      isTrue,
    );
    final allTags = await CaptureStorage.instance.getAllTags();
    final workTag = allTags.firstWhere((tag) => tag.key == 'work');
    final customTag = await CaptureStorage.instance.createTag('测试标签');
    await CaptureStorage.instance
        .setTagsForCapture(first, [workTag.id!, customTag.id!]);

    final sessionId = await ChatStorage.instance.createSession(
      first,
      'thinker',
      captureIds: [first, second],
      contextLabel: '两条收藏',
      contextText: '一起追问的背景',
      title: '手动标题',
      titleSource: 'manual',
    );
    final messageId = await ChatStorage.instance.addMessage(
      sessionId,
      'user',
      '需要高亮的消息',
    );
    await ChatStorage.instance.addHighlights([
      ChatHighlight(
        groupId: 'group-1',
        sessionId: sessionId,
        messageId: messageId,
        startOffset: 0,
        endOffset: 2,
        quote: '需要',
        colorIndex: 1,
        createdAt: DateTime(2026, 12, 1, 12),
      ),
    ]);
    await CycleStorage.instance.saveSettings(const CycleSettings());

    final capturesDb = await CaptureStorage.instance.database;
    final cycleDb = await CycleStorage.instance.database;
    final original = await exportSyncSnapshot(capturesDb, cycleDb);
    final originalText = original.toString();
    final captures = original['captures'] as Map<String, dynamic>;
    expect((captures['tags'] as List), hasLength(5));
    expect((captures['capture_tags'] as List), hasLength(2));
    expect((captures['favorite_nodes'] as List), hasLength(1));
    expect((captures['favorite_links'] as List), hasLength(1));
    expect((captures['chat_highlights'] as List), hasLength(1));
    final sessionRow = (captures['chat_sessions'] as List).single as Map;
    expect(sessionRow['title'], '手动标题');
    expect(sessionRow['context_label'], '两条收藏');
    expect(sessionRow['capture_ids'], '[$first,$second]');

    // 破坏收藏、标签关联、对话标题/高亮，再用快照恢复。
    await CaptureStorage.instance.setFavorite(first, favorite: false);
    await CaptureStorage.instance.setTagsForCapture(first, []);
    await ChatStorage.instance.updateTitle(sessionId, '被改掉的标题');
    await ChatStorage.instance.deleteHighlightsForSession(sessionId);
    await importSyncSnapshot(capturesDb, cycleDb, original);

    expect(
      (await exportSyncSnapshot(capturesDb, cycleDb)).toString(),
      originalText,
    );
    final restoredFirst = await CaptureStorage.instance.getById(first);
    expect(restoredFirst?.isFavorite, isTrue);
    expect(restoredFirst?.favoriteNote, '我的星标备注');
    expect(
      restoredFirst?.tags.map((tag) => tag.name),
      unorderedEquals(['工作', '测试标签']),
    );
    final graph = await CaptureStorage.instance.loadFavoriteGraph();
    expect(graph.nodes, hasLength(2));
    expect(graph.links, hasLength(1));
    final restoredSession = await ChatStorage.instance.getSession(sessionId);
    expect(restoredSession?.title, '手动标题');
    expect(restoredSession?.captureIds, [first, second]);
    expect(
      await ChatStorage.instance.getHighlightsForSession(sessionId),
      hasLength(1),
    );
  });

  test('导入快照会完整替换本机数据，并能重新导出相同哈希', () async {
    await seedAllTables();
    final capturesDb = await CaptureStorage.instance.database;
    final cycleDb = await CycleStorage.instance.database;
    final original = await exportSyncSnapshot(capturesDb, cycleDb);
    final originalText = original.toString();

    await CaptureStorage.instance.insert(
      CaptureItem(content: '导入前新增', capturedAt: DateTime(2026, 12, 9)),
    );
    await CaptureStorage.instance.delete(1);
    await ChatStorage.instance.deleteForCapture(1);
    await CycleStorage.instance.deleteEpisode(1);
    await CycleStorage.instance.deleteDayRecord('2026-12-02');
    await CycleStorage.instance.saveSettings(const CycleSettings());

    await importSyncSnapshot(capturesDb, cycleDb, original);
    final restored = await exportSyncSnapshot(capturesDb, cycleDb);

    expect(restored.toString(), originalText);
    expect(await CaptureStorage.instance.count(), 1);
    expect((await CaptureStorage.instance.getAll()).single.content, '手机上的想法');
    expect(await CaptureStorage.instance.getAppends(1), hasLength(1));
    expect(await ChatStorage.instance.getSessions(1), hasLength(1));
    expect((await ChatStorage.instance.getSessions(1)).single.messages,
        hasLength(2));
    expect(await CycleStorage.instance.getAllEpisodes(), hasLength(1));
    expect(await CycleStorage.instance.getDayRecord('2026-12-02'), isNotNull);
    expect((await CycleStorage.instance.getSettings()).typicalCycleLength, 30);
  });

  test('缺失数据表或格式错误会在写库前被拒绝', () async {
    await seedAllTables();
    final capturesDb = await CaptureStorage.instance.database;
    final cycleDb = await CycleStorage.instance.database;
    final before = (await exportSyncSnapshot(capturesDb, cycleDb)).toString();

    expect(
      () => validateSyncSnapshot({
        'format': 1,
        'captures': <String, dynamic>{},
      }),
      throwsA(isA<SyncSnapshotException>()),
    );
    expect(
      () => validateSyncSnapshot({'format': 2}),
      throwsA(isA<SyncSnapshotException>()),
    );
    await expectLater(
      importSyncSnapshot(capturesDb, cycleDb, {'format': 1}),
      throwsA(isA<SyncSnapshotException>()),
    );
    expect(
      (await exportSyncSnapshot(capturesDb, cycleDb)).toString(),
      before,
    );
  });

  test('写入失败会回滚两份数据库，不留下半份快照', () async {
    await seedAllTables();
    final capturesDb = await CaptureStorage.instance.database;
    final cycleDb = await CycleStorage.instance.database;
    final original = await exportSyncSnapshot(capturesDb, cycleDb);
    final broken = Map<String, dynamic>.from(original as Map<String, dynamic>);
    final captures = Map<String, dynamic>.from(
      broken['captures'] as Map<String, dynamic>,
    );
    captures['captures'] = [
      {
        'id': 1,
        'content': null,
        'reaction': null,
        'source_hint': null,
        'captured_at': 1,
      },
    ];
    broken['captures'] = captures;
    broken['cycle'] = <String, dynamic>{
      ...(broken['cycle'] as Map<String, dynamic>),
      'period_episodes': <Map<String, dynamic>>[],
    };

    await expectLater(
      importSyncSnapshot(capturesDb, cycleDb, broken),
      throwsA(isA<SyncSnapshotException>()),
    );
    expect(
      (await exportSyncSnapshot(capturesDb, cycleDb)).toString(),
      original.toString(),
    );
  });

  test('云端缺少周期设置行时补齐默认设置', () async {
    await seedAllTables();
    final capturesDb = await CaptureStorage.instance.database;
    final cycleDb = await CycleStorage.instance.database;
    final snapshot = await exportSyncSnapshot(capturesDb, cycleDb);
    (snapshot['cycle'] as Map<String, dynamic>)['cycle_settings'] =
        <Map<String, dynamic>>[];

    await importSyncSnapshot(capturesDb, cycleDb, snapshot);
    final settings = await CycleStorage.instance.getSettings();
    expect(settings.typicalCycleLength, 28);
    expect(settings.typicalPeriodLength, 5);
    expect(settings.onboarded, isFalse);
    expect(
      (await exportSyncSnapshot(capturesDb, cycleDb))['cycle']
          ['cycle_settings'],
      hasLength(1),
    );
  });
}
