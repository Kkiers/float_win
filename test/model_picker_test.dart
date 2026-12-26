import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/thinker_persona.dart';
import 'package:float/theme/app_theme.dart';
import 'package:float/ui/model_picker_sheet.dart';

void main() {
  testWidgets('思维模型选择器分组展开、搜索并返回选择', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    ThinkerPersona? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const ValueKey('open-model-picker'),
                onPressed: () async {
                  selected = await showModelPicker(
                    context,
                    initialPersona: ThinkerPersonas.byId('socratic'),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-model-picker')));
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey('model-group-dontbesilent')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('model-group-unauthorized')), findsOneWidget);
    expect(find.byKey(const ValueKey('model-group-business')), findsOneWidget);
    expect(find.byKey(const ValueKey('model-group-general')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('model-persona-socratic')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('model-group-dontbesilent')));
    await tester.pumpAndSettle();

    expect(find.text('商业判断'), findsOneWidget);
    expect(find.text('内容表达'), findsOneWidget);
    expect(find.byKey(const ValueKey('model-persona-dbs')), findsOneWidget);
    expect(find.byKey(const ValueKey('model-persona-socratic')), findsNothing);

    final search = find.byKey(const ValueKey('model-picker-search'));
    await tester.enterText(search, 'Power');
    await tester.pumpAndSettle();
    expect(find.text('找到 3 个结果'), findsOneWidget);
    expect(
        find.byKey(const ValueKey('model-persona-book-power')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('model-persona-book-power-and-influence')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('model-persona-book-managing-with-power')),
        findsOneWidget);

    await tester.enterText(search, '通用追问');
    await tester.pumpAndSettle();
    final socratic = find.byKey(const ValueKey('model-persona-socratic'));
    expect(socratic, findsOneWidget);
    await tester.tap(socratic);
    await tester.pumpAndSettle();

    expect(selected?.id, 'socratic');
  });
}
