import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:float/ui/capture_markdown.dart';

void main() {
  test('Markdown 转纯文本时保留内容并去掉标记', () {
    const source = '''
## 一个标题

这是 **重点** 和 *斜体*，还有 `代码`。

- 第一条
- 第二条
''';

    final plain = markdownToPlainText(source);
    expect(plain, contains('一个标题'));
    expect(plain, contains('重点'));
    expect(plain, contains('斜体'));
    expect(plain, contains('第一条'));
    expect(plain, isNot(contains('**')));
    expect(plain, isNot(contains('##')));
  });

  test('格式比较忽略 Markdown 标点与空白', () {
    expect(
      comparableMarkdownText('**重点**\n- 一\n- 二'),
      comparableMarkdownText('重点 一 二'),
    );
  });

  test('纯文本预览会把多层 HTML 实体还原成正常标点', () {
    expect(
      markdownToPlainText('他说&amp;amp;quot;先看利益&amp;amp;quot;。'),
      '他说"先看利益"。',
    );
  });

  test('选区带着卡片标题时仍能还原整段 Markdown', () {
    const raw = '## 一个标题\n\n这是 **重点** 内容。\n\n- 第一条\n- 第二条';
    final visible = '苏格拉底\n${markdownToPlainText(raw)}\n10:24';

    expect(markdownForSelection(visible, [raw]), raw);
  });

  test('只选一个段落时也能保留该段的粗体和标题', () {
    const raw = '## 标题\n\n第一段有 **重点**。\n\n- 第一项\n- 第二项';

    expect(markdownForSelection('第一段有 重点。', [raw]), '第一段有 **重点**。');
    expect(markdownForSelection('第一项', [raw]), '- 第一项');
  });

  test('过短或无法匹配的选区不会误用整段 Markdown', () {
    expect(markdownForSelection('重点', ['这是 **重点** 内容']), isNull);
    expect(markdownForSelection('完全不同的一段文字', ['这是 **重点** 内容']), isNull);
  });

  test('跨多个段落选择时返回完整的多段 Markdown', () {
    const raw = '## 标题\n\n第一段有 **重点**。\n\n第二段有 *斜体*。\n\n- 第一项\n- 第二项';

    expect(
      markdownForSelection('第一段有 重点。\n第二段有 斜体。', [raw]),
      '第一段有 **重点**。\n\n第二段有 *斜体*。',
    );
  });

  test('从中间段选到末尾时不截断后续段落和列表', () {
    const raw = '第一段有 **重点**。\n\n第二段有 *斜体*。\n\n- 第一项\n- 第二项';

    expect(
      markdownForSelection('第二段有 斜体。\n第一项\n第二项', [raw]),
      '第二段有 *斜体*。\n\n- 第一项\n- 第二项',
    );
  });

  test('跨列表项和后续段落选择时不只返回最后一段', () {
    const raw = '- 第一项\n- 第二项\n\n结语有 **重点**。';

    expect(
      markdownForSelection('第二项\n结语有 重点。', [raw]),
      '- 第二项\n\n结语有 **重点**。',
    );
  });

  test('同时选中多条消息时不只返回其中一条', () {
    const first = '第一段有 **重点**。\n\n第二段内容。';
    const second = '另一条回复有 *格式*。';
    final selection =
        '${markdownToPlainText(first)}\n${markdownToPlainText(second)}';

    expect(markdownForSelection(selection, [first, second]), isNull);
  });

  test('两条相同消息一起选中时不只返回一条', () {
    const raw = '重复的 **内容**。';
    final selection =
        '${markdownToPlainText(raw)}\n${markdownToPlainText(raw)}';

    expect(markdownForSelection(selection, [raw]), isNull);
  });

  test('带卡片标题的整条消息仍返回完整 Markdown', () {
    const raw = '第一段有 **重点**。\n\n第二段有 *斜体*。';

    expect(
      markdownForSelection(
        '苏格拉底\n${markdownToPlainText(raw)}',
        [raw, '另一条回复。'],
        chromeLabels: ['苏格拉底'],
      ),
      raw,
    );
  });

  testWidgets('卡片预览保留粗体与标题层级', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CaptureMarkdownPreview(
            '## 标题\n\n这是 **重点内容**',
            style: TextStyle(fontSize: 14),
          ),
        ),
      ),
    );

    final rich = tester.widget<RichText>(
      find.descendant(
        of: find.byType(CaptureMarkdownPreview),
        matching: find.byType(RichText),
      ),
    );
    final spans = <TextSpan>[];
    void collect(InlineSpan span) {
      if (span is! TextSpan) return;
      spans.add(span);
      for (final child in span.children ?? const <InlineSpan>[]) {
        collect(child);
      }
    }

    collect(rich.text);
    expect(
      spans.any(
        (span) =>
            span.text?.contains('重点内容') == true &&
            span.style?.fontWeight == FontWeight.w700,
      ),
      isTrue,
    );
    expect(
      spans.any(
        (span) =>
            span.text?.contains('标题') == true &&
            (span.style?.fontSize ?? 0) > 14,
      ),
      isTrue,
    );
  });
}
