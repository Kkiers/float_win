import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/capture_tag.dart';
import 'package:float/services/capture_filter.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/tagging_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    CaptureStorage.instance.testDbPath = inMemoryDatabasePath;
    await CaptureStorage.instance.closeForTesting();
  });

  tearDown(() async {
    await CaptureStorage.instance.closeForTesting();
    CaptureStorage.instance.testDbPath = null;
  });

  group('标签存储', () {
    test('首次创建包含四个内置标签且颜色固定', () async {
      final tags = await CaptureStorage.instance.getAllTags();
      expect(tags.map((e) => e.name), ['工作', '生意', '长期规划', '其他']);
      expect(tags.first.colorArgb, 0xFF4E6EF2);
      expect(tags.every((e) => e.isBuiltin), isTrue);
    });

    test('自定义标签重名复用，名称最多 16 个字符', () async {
      final first = await CaptureStorage.instance.createTag('阅读');
      final second = await CaptureStorage.instance.createTag(' 阅读 ');
      expect(second.id, first.id);
      expect(first.isBuiltin, isFalse);

      final longName = List.filled(17, '字').join();
      expect(
        () => CaptureStorage.instance.createTag(longName),
        throwsArgumentError,
      );
    });

    test('一条灵感可挂多个标签并批量装配', () async {
      final tags = await CaptureStorage.instance.getAllTags();
      final work = tags.firstWhere((e) => e.key == 'work');
      final business = tags.firstWhere((e) => e.key == 'business');
      final id = await CaptureStorage.instance.insert(
        CaptureItem(content: '客户产品需求', capturedAt: DateTime(2026, 6, 1)),
      );
      await CaptureStorage.instance
          .setTagsForCapture(id, [work.id!, business.id!]);

      final item = await CaptureStorage.instance.getById(id);
      expect(item!.tags.map((e) => e.key), ['work', 'business']);
    });

    test('手动标签不会被 AI 或本地规则覆盖', () async {
      final tags = await CaptureStorage.instance.getAllTags();
      final work = tags.firstWhere((e) => e.key == 'work');
      final business = tags.firstWhere((e) => e.key == 'business');
      final id = await CaptureStorage.instance.insert(
        CaptureItem(content: '手动分类', capturedAt: DateTime(2026, 6, 1)),
      );
      await CaptureStorage.instance.setTagsForCapture(id, [work.id!]);

      final saved = await CaptureStorage.instance.saveTaggingResult(
        id,
        [business.id!],
        status: 'ai',
      );
      expect(saved, isFalse);
      final item = await CaptureStorage.instance.getById(id);
      expect(item!.tags.single.id, work.id);
    });
  });

  group('筛选', () {
    final work = CaptureTag.work.copyWith(id: 1);
    final business = CaptureTag.business.copyWith(id: 2);
    final other = CaptureTag.other.copyWith(id: 4);
    final items = [
      CaptureItem(
        id: 1,
        content: '同时命中',
        capturedAt: DateTime(2026, 6, 3),
        tags: [work, business],
      ),
      CaptureItem(
        id: 2,
        content: '生意',
        capturedAt: DateTime(2026, 6, 2),
        tags: [business],
      ),
      CaptureItem(
        id: 3,
        content: '其他',
        capturedAt: DateTime(2026, 6, 1),
        tags: [other],
      ),
      CaptureItem(
        id: 4,
        content: '没有标签',
        capturedAt: DateTime(2026, 5, 31),
      ),
    ];

    test('多标签命中任一，并保持日期倒序', () {
      final result = CaptureFilter.filter(
        items,
        tagIds: {1, 2},
        includeUnclassified: false,
      );
      expect(result.map((e) => e.id), [1, 2]);
    });

    test('按标签分组时每条只归入首个命中标签', () {
      final groups = CaptureFilter.groupByTag(
        items,
        allTags: [work, business, other],
        tagIds: {1, 2},
        includeUnclassified: false,
      );
      expect(groups.map((e) => e.label), ['工作', '生意']);
      expect(groups[0].items.map((e) => e.id), [1]);
      expect(groups[1].items.map((e) => e.id), [2]);
    });

    test('未分类筛选只返回没有标签的灵感', () {
      final result = CaptureFilter.filter(
        items,
        tagIds: {},
        includeUnclassified: true,
      );
      expect(result.map((e) => e.id), [4]);
    });
  });

  group('标签建议解析', () {
    final tags = [
      CaptureTag.work.copyWith(id: 1),
      CaptureTag.business.copyWith(id: 2),
      CaptureTag.longTerm.copyWith(id: 3),
      CaptureTag.other.copyWith(id: 4),
    ];

    test('过滤未知标签、去重并限制为三个', () {
      final response = [
        '```json',
        jsonEncode({
          'results': [
            {
              'id': 7,
              'tags': ['工作', '未知', '工作', '生意', '长期规划', '其他'],
            },
          ],
        }),
        '```',
      ].join();
      final parsed = TaggingService.parseAiResponse(
        response,
        allowedTags: tags,
        captureIds: {7},
      );
      expect(parsed[7], [1, 2, 3]);
    });

    test('忽略不存在的灵感 id 与非法 JSON', () {
      expect(
        TaggingService.parseAiResponse(
          '{results:[{id:999,tags:[工作]}]}',
          allowedTags: tags,
          captureIds: {7},
        ),
        isEmpty,
      );
      expect(
        TaggingService.parseAiResponse(
          'not json',
          allowedTags: tags,
          captureIds: {7},
        ),
        isEmpty,
      );
    });

    test('无 Key 时本地关键词兜底', () {
      expect(TaggingService.localClassify('明天和客户开会，讨论产品需求', tags), contains(1));
      expect(TaggingService.localClassify('这个生意订单的利润要重算', tags), contains(2));
      expect(TaggingService.localClassify('完全无关的一句话', tags), [4]);
    });

    test('AI 提示中的示例是合法 JSON 格式', () {
      final prompt = TaggingService.buildPrompt(
        [
          CaptureItem(
            id: 1,
            content: '明天和客户开会',
            capturedAt: DateTime(2026, 6, 1),
          ),
        ],
        tags,
      );
      expect(prompt, contains('{"results":[{"id":1,"tags":["工作"]}]}'));
    });
  });
}
