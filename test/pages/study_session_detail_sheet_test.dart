import 'package:eduflow_ai/models/tarea.dart';
import 'package:eduflow_ai/pages/tasks/widgets/task_detail_sheet.dart';
import 'package:eduflow_ai/widgets/app_viewport.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (size, keyboard, system) in [
    (const Size(320, 560), 0.0, 48.0),
    (const Size(740, 320), 0.0, 24.0),
    (const Size(640, 300), 144.0, 48.0),
  ]) {
    testWidgets('BUG-006 desplaza y cierra el detalle en $size ($keyboard)', (
      tester,
    ) async {
      await _openDetail(tester, size, keyboard, system);

      final sheet = find.byType(BottomSheet);
      final scroll = find.descendant(
        of: sheet,
        matching: find.byType(Scrollable),
      );
      final rect = tester.getRect(
        find.byKey(const ValueKey('task-detail-sheet-surface')),
      );
      final availableBottom = size.height - (keyboard > 0 ? keyboard : system);
      expect(rect.bottom, closeTo(availableBottom, 0.01));
      expect(rect.top, greaterThan(20));
      expect(find.text('SESIÓN DE ESTUDIO'), findsOneWidget);

      final position = tester.state<ScrollableState>(scroll).position;
      await tester.drag(scroll, const Offset(0, -85));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(position.extentAfter, 0);
      expect(tester.takeException(), isNull);

      await tester.flingFrom(
        rect.topCenter + const Offset(0, 16),
        const Offset(0, 120),
        900,
      );
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    });
  }

  testWidgets('BUG-006 ofrece cierre explícito y conserva la edición', (
    tester,
  ) async {
    await _openDetail(tester, const Size(360, 600), 0, 24);
    await tester.tap(find.byTooltip('Cerrar'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.text('Abrir detalle'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar tarea'));
    await tester.pumpAndSettle();
    expect(find.text('Editar seleccionado'), findsOneWidget);
  });

  testWidgets('BUG-006 permite leer y editar con solo 44 px útiles', (
    tester,
  ) async {
    await _openDetail(tester, const Size(640, 300), 236, 48);

    final scroll = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    final viewport = tester.getRect(scroll);
    expect(viewport.height, greaterThan(0));
    expect(viewport.top, greaterThanOrEqualTo(20));
    expect(viewport.bottom, closeTo(64, 0.01));

    final position = tester.state<ScrollableState>(scroll).position;
    await tester.drag(scroll, const Offset(0, -85));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    final description = find.text('DESCRIPCIÓN');
    await tester.ensureVisible(description);
    await tester.pumpAndSettle();
    expect(description.hitTestable(), findsOneWidget);

    expect(find.byTooltip('Cerrar').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Eliminar tarea').hitTestable(), findsOneWidget);
    final edit = find.byTooltip('Editar tarea').hitTestable();
    expect(edit, findsOneWidget);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.text('Editar seleccionado'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BUG-006 libera el foco y se adapta al cambio de insets', (
    tester,
  ) async {
    await _openDetail(
      tester,
      const Size(640, 300),
      236,
      48,
      focusBeforeOpen: true,
    );
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.byTooltip('Editar tarea').hitTestable(), findsOneWidget);

    final scroll = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    final scrollState = tester.state<ScrollableState>(scroll);
    _setKeyboard(tester, 0, 48);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Editar tarea'), findsNothing);
    expect(find.byIcon(Icons.more_horiz_rounded).hitTestable(), findsOneWidget);
    expect(tester.state<ScrollableState>(scroll), same(scrollState));

    _setKeyboard(tester, 236, 48);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Editar tarea').hitTestable(), findsOneWidget);
    expect(tester.state<ScrollableState>(scroll), same(scrollState));
    await tester.tap(find.byTooltip('Cerrar').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _openDetail(
  WidgetTester tester,
  Size size,
  double keyboard,
  double system, {
  bool focusBeforeOpen = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.viewPadding = FakeViewPadding(top: 20, bottom: system);
  _setKeyboard(tester, keyboard, system);
  addTearDown(tester.view.reset);
  final date = DateTime(2026, 11, 26);
  final result = ValueNotifier<TaskDetailAction?>(null);
  addTearDown(result.dispose);

  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => AppViewport(child: child!),
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (context) {
              final open = FilledButton(
                onPressed: () async {
                  result.value = await showTaskDetailSheet(
                    context: context,
                    task: Tarea(
                      id: 'sesion',
                      titulo: 'Repaso de álgebra',
                      prioridad: PrioridadTarea.media,
                      estado: EstadoTarea.pendiente,
                      creadaEn: date,
                      actualizadaEn: date,
                      descripcion:
                          '${List.filled(35, 'Revisar apuntes y resolver ejercicios.').join(' ')}\n'
                          '[EDUFLOW_PLAN_ESTUDIO:plan:sesion]',
                    ),
                    subjectName: 'Matemática',
                    dueText: '26 de noviembre',
                    priorityText: 'Media',
                    spanish: true,
                  );
                },
                child: ValueListenableBuilder(
                  valueListenable: result,
                  builder: (context, action, _) => Text(
                    action == TaskDetailAction.edit
                        ? 'Editar seleccionado'
                        : 'Abrir detalle',
                  ),
                ),
              );
              if (!focusBeforeOpen) return open;
              return Row(
                children: [
                  const Expanded(child: TextField()),
                  TextFieldTapRegion(child: open),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
  if (focusBeforeOpen) {
    await tester.enterText(find.byType(TextField), 'Borrador');
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
  }
  await tester.tap(find.text('Abrir detalle'));
  await tester.pumpAndSettle();
}

void _setKeyboard(WidgetTester tester, double keyboard, double system) {
  tester.view.padding = FakeViewPadding(
    top: 20,
    bottom: keyboard > 0 ? 0 : system,
  );
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
}
