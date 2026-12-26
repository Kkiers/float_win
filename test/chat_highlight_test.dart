import 'dart:ui' show TextRange;

import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/models/chat_highlight.dart';
import 'package:float/services/capture_storage.dart';
import 'package:float/services/chat_highlight_text.dart';
import 'package:float/services/chat_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    CaptureStorage.instance.testDbPath = inMemoryDatabasePath;
    await CaptureStorage.instance.closeForTesting();
  });

  tearDown(() async {
    await CaptureStorage.instance.closeForTesting();
    CaptureStorage.instance.testDbPath = null;
  });

  group('Markdown 可见文字映射', () {
    test('普通段落、粗体和链接都能定位到可见文字', () {
      final document = ChatMarkdownDocument.parse(
        '开头 **重点内容** 和 [链接文字](https://example.com)。',
      );
      final bold = document.locate('重点内容');
      expect(bold, isNotNull);
      expect(document.textFor(bold!), '重点内容');
      expect(document.isHighlightable(bold), isTrue);

      final link = document.locate('链接文字');
      expect(link, isNotNull);
      expect(document.textFor(link!), '链接文字');
      expect(document.isHighlightable(link), isTrue);
    });

    test('代码块和行内代码拒绝高亮', () {
      final document = ChatMarkdownDocument.parse(
        '正文\n\n```dart\nfinal x = 1;\n```\n\n结尾 `inline` 正常',
      );
      expect(document.isHighlightable(document.locate('正文')!), isTrue);
      expect(document.isHighlightable(document.locate('结尾')!), isTrue);
      expect(
        document.isHighlightable(document.locate('final x = 1;')!),
        isFalse,
      );
      expect(document.isHighlightable(document.locate('inline')!), isFalse);
    });

    test('重复短语按锚点比例选择靠后的出现位置', () {
      final document = ChatMarkdownDocument.parse('重复。\n\n中间段落。\n\n重复。');
      final first = document.locate('重复');
      final second = document.locate('重复', anchorFraction: 1);
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(second!.start, greaterThan(first!.start));
    });

    test('跨段落选区拆成同一条消息内的多个片段', () {
      final document = ChatMarkdownDocument.parse('第一段重点。\n\n第二段重点。');
      final range = document.locate('第一段重点。第二段重点。');
      expect(range, isNotNull);
      final pieces = document.splitRange(range!);
      expect(pieces, hasLength(2));
      expect(document.textFor(pieces[0]), '第一段重点。');
      expect(document.textFor(pieces[1]), '第二段重点。');
    });

    test('新颜色覆盖重叠区域时正确切分旧高亮', () {
      final pieces = subtractTextRanges(
        const TextRange(start: 0, end: 10),
        const [TextRange(start: 2, end: 4), TextRange(start: 6, end: 8)],
      );
      expect(pieces.map((piece) => [piece.start, piece.end]), [
        [0, 2],
        [4, 6],
        [8, 10],
      ]);
      expect(
        textRangesOverlap(
          const TextRange(start: 1, end: 3),
          const TextRange(start: 2, end: 5),
        ),
        isTrue,
      );
    });
  });

  group('高亮持久化', () {
    test('新增、换色、整组删除与按消息替换', () async {
      final captureId = await CaptureStorage.instance.insert(
        CaptureItem(content: '高亮测试', capturedAt: DateTime(2026, 11, 12)),
      );
      final sessionId = await ChatStorage.instance.createSession(
        captureId,
        'socratic',
        captureIds: [captureId],
        contextLabel: '你的想法',
        contextText: '高亮测试',
      );
      final messageId = await ChatStorage.instance.addMessage(
        sessionId,
        'assistant',
        '第一段重点和第二段重点。',
      );
      final now = DateTime(2026, 11, 12);
      final ids = await ChatStorage.instance.addHighlights([
        ChatHighlight(
          groupId: 'g1',
          sessionId: sessionId,
          messageId: messageId,
          startOffset: 0,
          endOffset: 3,
          quote: '第一段',
          colorIndex: 0,
          createdAt: now,
        ),
        ChatHighlight(
          groupId: 'g1',
          sessionId: sessionId,
          messageId: messageId,
          startOffset: 6,
          endOffset: 8,
          quote: '重点',
          colorIndex: 0,
          createdAt: now,
        ),
      ]);
      expect(ids, hasLength(2));
      var stored =
          await ChatStorage.instance.getHighlightsForSession(sessionId);
      expect(stored, hasLength(2));

      await ChatStorage.instance.updateHighlightColor('g1', 2);
      stored = await ChatStorage.instance.getHighlightsForSession(sessionId);
      expect(stored.every((highlight) => highlight.colorIndex == 2), isTrue);

      await ChatStorage.instance.replaceHighlightsForMessage(
        sessionId: sessionId,
        messageId: messageId,
        highlights: [
          ChatHighlight(
            groupId: 'g2',
            sessionId: sessionId,
            messageId: messageId,
            startOffset: 2,
            endOffset: 5,
            quote: '段重',
            colorIndex: 1,
            createdAt: now,
          ),
        ],
      );
      stored = await ChatStorage.instance.getHighlightsForSession(sessionId);
      expect(stored, hasLength(1));
      expect(stored.single.groupId, 'g2');

      await ChatStorage.instance.deleteHighlightsByGroup('g2');
      expect(
        await ChatStorage.instance.getHighlightsForSession(sessionId),
        isEmpty,
      );
    });

    test('编辑覆盖消息会删除该消息及之后的高亮', () async {
      final captureId = await CaptureStorage.instance.insert(
        CaptureItem(content: '编辑高亮', capturedAt: DateTime(2026, 11, 12)),
      );
      final sessionId = await ChatStorage.instance.createSession(
        captureId,
        'socratic',
        captureIds: [captureId],
        contextText: '编辑高亮',
      );
      final firstId = await ChatStorage.instance.addMessage(
        sessionId,
        'user',
        '第一问',
      );
      final secondId = await ChatStorage.instance.addMessage(
        sessionId,
        'assistant',
        '第一答',
      );
      final now = DateTime(2026, 11, 12);
      await ChatStorage.instance.addHighlights([
        ChatHighlight(
          groupId: 'g1',
          sessionId: sessionId,
          messageId: firstId,
          startOffset: 0,
          endOffset: 2,
          quote: '第一',
          colorIndex: 0,
          createdAt: now,
        ),
        ChatHighlight(
          groupId: 'g2',
          sessionId: sessionId,
          messageId: secondId,
          startOffset: 0,
          endOffset: 2,
          quote: '第一',
          colorIndex: 1,
          createdAt: now,
        ),
      ]);

      await ChatStorage.instance.replaceMessageAndDeleteAfter(
        sessionId: sessionId,
        messageId: firstId,
        content: '改过的问题',
      );
      expect(
        await ChatStorage.instance.getHighlightsForSession(sessionId),
        isEmpty,
      );
    });

    test('删除灵感时级联删除会话高亮', () async {
      final captureId = await CaptureStorage.instance.insert(
        CaptureItem(content: '删除高亮', capturedAt: DateTime(2026, 11, 12)),
      );
      final sessionId = await ChatStorage.instance.createSession(
        captureId,
        'socratic',
        captureIds: [captureId],
      );
      final messageId = await ChatStorage.instance.addMessage(
        sessionId,
        'assistant',
        '内容',
      );
      await ChatStorage.instance.addHighlights([
        ChatHighlight(
          groupId: 'g1',
          sessionId: sessionId,
          messageId: messageId,
          startOffset: 0,
          endOffset: 1,
          quote: '内',
          colorIndex: 0,
          createdAt: DateTime(2026, 11, 12),
        ),
      ]);

      await ChatStorage.instance.deleteForCapture(captureId);
      expect(
        await ChatStorage.instance.getHighlightsForSession(sessionId),
        isEmpty,
      );
    });
  });
}
