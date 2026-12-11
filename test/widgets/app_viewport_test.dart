import 'package:eduflow_ai/widgets/app_viewport.dart';
import 'package:eduflow_ai/widgets/form_sticky_action_bar.dart';
import 'package:eduflow_ai/widgets/web_app_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (size, system, web) in [
    (const Size(360, 640), const EdgeInsets.only(bottom: 24), false),
    (const Size(390, 780), const EdgeInsets.only(bottom: 48), false),
    (const Size(640, 320), const EdgeInsets.only(right: 48), false),
    (const Size(640, 320), const EdgeInsets.fromLTRB(44, 0, 44, 21), true),
  ]) {
    testWidgets('BUG-004 protege páginas y hojas en $size con $system', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final data = MediaQueryData(
        size: size,
        padding: web ? EdgeInsets.zero : system,
        viewPadding: web ? EdgeInsets.zero : system,
      );
      var saves = 0;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: web ? withWebSafeArea(data, system) : data,
            child: AppViewport(child: child!),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Align(
                alignment: Alignment.bottomRight,
                child: FilledButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    useSafeArea: true,
                    builder: (context) => FormStickyActionBar(
                      cancelLabel: 'Cancelar',
                      saveLabel: 'Guardar',
                      saving: false,
                      onCancel: () => Navigator.pop(context),
                      onSave: () => saves++,
                    ),
                  ),
                  child: const Text('Abrir'),
                ),
              ),
            ),
          ),
        ),
      );

      final open = find.widgetWithText(FilledButton, 'Abrir');
      final button = tester.getRect(open);
      expect(button.bottom, size.height - system.bottom);
      expect(button.right, size.width - system.right);
      await tester.tap(open);
      await tester.pumpAndSettle();
      final bar = find.byType(FormStickyActionBar);
      final barRect = tester.getRect(bar);
      expect(barRect.bottom, size.height - system.bottom);
      final lastButton = [
        tester.getBottomLeft(find.text('Cancelar')).dy,
        tester.getBottomLeft(find.text('Guardar')).dy,
      ].reduce((a, b) => a > b ? a : b);
      expect(barRect.bottom - lastButton, inInclusiveRange(20, 35));
      await tester.tap(find.text('Guardar'));
      expect(saves, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('BUG-007 un toque externo cierra el teclado y activa el botón', (
    tester,
  ) async {
    var presses = 0;
    await _pumpForm(tester, onPressed: () => presses++);
    await tester.enterText(find.byType(TextField).first, 'EducFlow AI');
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('Aplicar'));
    await tester.pump();
    expect(presses, 1);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.text('EducFlow AI'), findsOneWidget);
  });

  testWidgets('BUG-007 conserva foco al desplazar, seleccionar y editar', (
    tester,
  ) async {
    var presses = 0;
    await _pumpForm(tester, onPressed: () => presses++);
    final first = find.byType(TextField).first;
    final second = find.byType(TextField).last;
    await tester.enterText(first, 'EducFlow AI');
    await tester.pump();
    await tester.longPressAt(tester.getTopLeft(first) + const Offset(24, 24));
    await tester.pumpAndSettle();
    final editable = tester.widget<EditableText>(
      find.byType(EditableText).first,
    );
    expect(editable.controller.selection.isCollapsed, isFalse);

    final scroller = find.byType(SingleChildScrollView);
    await tester.dragFrom(tester.getCenter(scroller), const Offset(0, -70));
    await tester.pumpAndSettle();
    expect(editable.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.ensureVisible(find.text('Conservar foco'));
    await tester.tap(find.text('Conservar foco'));
    await tester.pump();
    expect(presses, 1);
    expect(editable.focusNode.hasFocus, isTrue);

    await tester.ensureVisible(second);
    await tester.tap(second);
    await tester.pump();
    expect(editable.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('Zona no editable'));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpForm(WidgetTester tester, {required VoidCallback onPressed}) {
  return tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => AppViewport(child: child!),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              const TextField(),
              FilledButton(onPressed: onPressed, child: const Text('Aplicar')),
              TextFieldTapRegion(
                child: TextButton(
                  onPressed: onPressed,
                  child: const Text('Conservar foco'),
                ),
              ),
              const TextField(),
              const Text('Zona no editable'),
              const SizedBox(height: 1000, width: double.infinity),
            ],
          ),
        ),
      ),
    ),
  );
}
