import 'dart:async';
import 'dart:convert';

import 'package:eduflow_ai/models/asignatura.dart';
import 'package:eduflow_ai/pages/calendar/calendar_page.dart';
import 'package:eduflow_ai/pages/calendar/widgets/calendar_class_detail_sheet.dart';
import 'package:eduflow_ai/pages/calendar/widgets/evaluation_detail_sheet.dart';
import 'package:eduflow_ai/pages/tasks/widgets/task_detail_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// El transporte HTTP ya viene con Supabase. Se usa solo para simular sus respuestas.
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/firebase_auth_test_host.dart';

const _selected = Color(0xFF5B5FEF);
const _taskDot = Color(0xFF059669);
const _mediumTaskDot = Color(0xFFF59E0B);
const _evaluationDot = Color(0xFF8B5CF6);
const _timestamp = '2026-11-01T12:00:00Z';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<List<Map<String, Object?>>>? pendingTasks;
  var requestsForTasks = 0;
  var deleteRequests = 0;
  final notificationDeletes = <String?>[];
  Completer<int>? deleteResponse;
  Completer<int>? cleanupResponse;
  final savedTasks = <String, Map<String, Object?>>{};

  setUpAll(() async {
    await FirebaseAuthTestHost().initialize(initialUid: 'calendar-test');
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://calendar.invalid.supabase.co',
      publishableKey: 'sb_publishable_testing_only',
      httpClient: MockClient((request) async {
        final table = request.url.pathSegments.last;
        Object rows = [];
        if (table == 'eliminar_tarea') {
          deleteRequests++;
          final status = await deleteResponse?.future ?? 204;
          if (status != 204) return _failedWrite(request, status);
          final args = jsonDecode(request.body) as Map<String, dynamic>;
          savedTasks.remove(args['p_tarea_id']);
          return http.Response('', 204, request: request);
        } else if (table == 'estado_notificaciones' &&
            request.method == 'DELETE') {
          notificationDeletes.add(
            request.url.queryParameters['notificacion_id'],
          );
          final status = await cleanupResponse?.future ?? 204;
          if (status != 204) return _failedWrite(request, status);
          return http.Response('', 204, request: request);
        } else if (table == 'guardar_tarea') {
          final args = jsonDecode(request.body) as Map<String, dynamic>;
          final changes = args['p_tarea'] as Map<String, dynamic>;
          final id = changes['id'] as String;
          rows = savedTasks[id] = {...savedTasks[id]!, ...changes};
        } else if (table == 'tareas') {
          requestsForTasks++;
          try {
            rows = await pendingTasks ?? savedTasks.values.toList();
          } on FormatException catch (error) {
            return http.Response(
              jsonEncode({'message': error.message}),
              400,
              request: request,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
        } else if (table == 'evaluaciones') {
          rows = [
            {
              'id': 'evaluacion-diciembre',
              'asignatura_id': 'asignatura',
              'titulo': 'Evaluación de diciembre',
              'tipo': 'prueba',
              'fecha': '2026-12-31',
              'creada_en': _timestamp,
              'actualizada_en': _timestamp,
            },
          ];
        }
        return http.Response(
          jsonEncode(rows),
          200,
          request: request,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
  });

  setUp(() {
    pendingTasks = null;
    savedTasks.clear();
    requestsForTasks = 0;
    deleteRequests = 0;
    notificationDeletes.clear();
    deleteResponse = null;
    cleanupResponse = null;
  });

  for (final cleanupStatus in [204, 400]) {
    testWidgets(
      'BUG-008 retira la tarea antes de terminar la limpieza ($cleanupStatus)',
      (tester) async {
        final deleted = _task('borrar', 'Actividad eliminada', '2026-12-31');
        final valid = {
          ..._task('valida', 'Actividad vigente', '2026-12-31'),
          'prioridad': 'media',
        };
        savedTasks.addAll({'borrar': deleted, 'valida': valid});
        await _openDecember(tester);
        final date = DateTime(2026, 12, 31);
        _expectTask('Actividad eliminada', visible: true);
        final stale = Completer<List<Map<String, Object?>>>();
        pendingTasks = stale.future;
        _refresh(tester);
        await tester.pump();
        expect(requestsForTasks, 2);

        final deletion = deleteResponse = Completer<int>();
        final cleanup = cleanupResponse = Completer<int>();
        await _confirmTaskDeletion(tester, 'Actividad eliminada');
        expect(deleteRequests, 1);
        expect(notificationDeletes, isEmpty);
        _expectTask('Actividad eliminada', visible: true);

        deletion.complete(204);
        await tester.pumpAndSettle();
        expect(notificationDeletes, ['eq.tarea-borrar']);
        expect(requestsForTasks, 2);
        expect(savedTasks.keys, ['valida']);
        final removedOnConfirmation = find
            .text('Actividad eliminada')
            .evaluate()
            .isEmpty;
        final dotsOnConfirmation = _dotColors(date).toList();

        stale.complete([
          deleted,
          {
            ..._task('obsoleta', 'Actividad obsoleta', '2026-12-31'),
            'prioridad': 'alta',
          },
        ]);
        await tester.pumpAndSettle();
        expect(requestsForTasks, 2);
        expect(find.text('Actividad obsoleta'), findsNothing);
        expect(removedOnConfirmation, isTrue);
        expect(
          dotsOnConfirmation,
          unorderedEquals([_mediumTaskDot, _evaluationDot]),
        );
        expect(find.text('Actividad vigente'), findsOneWidget);
        _expectTask('Actividad eliminada', visible: false);
        expect(
          _dotColors(date),
          unorderedEquals([_mediumTaskDot, _evaluationDot]),
        );

        pendingTasks = null;
        cleanup.complete(cleanupStatus);
        await tester.pumpAndSettle();
        expect(requestsForTasks, 3);
        expect(deleteRequests, 1);
        expect(notificationDeletes, hasLength(1));
        expect(find.text('Tarea eliminada.'), findsOneWidget);
        expect(find.text('No pudimos eliminar la tarea.'), findsNothing);
        _expectTask('Actividad eliminada', visible: false);

        savedTasks['nueva'] = _task(
          'nueva',
          'Actividad de recarga',
          '2026-12-31',
        );
        _refresh(tester);
        await tester.pumpAndSettle();
        _expectTask('Actividad de recarga', visible: true);
        expect(find.text('Actividad eliminada'), findsNothing);
        expect(requestsForTasks, 4);
      },
    );
  }

  testWidgets('BUG-008 conserva la tarea si el borrado es rechazado', (
    tester,
  ) async {
    savedTasks['borrar'] = _task(
      'borrar',
      'Actividad conservada',
      '2026-12-31',
    );
    await _openDecember(tester);
    final deletion = deleteResponse = Completer<int>();
    await _confirmTaskDeletion(tester, 'Actividad conservada');
    _expectTask('Actividad conservada', visible: true);
    deletion.complete(400);
    await tester.pumpAndSettle();
    _expectTask('Actividad conservada', visible: true);
    expect(find.text('No pudimos eliminar la tarea.'), findsOneWidget);
    expect(deleteRequests, 1);
    expect(notificationDeletes, isEmpty);
    expect(requestsForTasks, 1);
  });

  testWidgets('BUG-008 termina la limpieza tras desmontar el calendario', (
    tester,
  ) async {
    savedTasks['borrar'] = _task('borrar', 'Actividad eliminada', '2026-12-31');
    await _openDecember(tester);
    final cleanup = cleanupResponse = Completer<int>();
    await _confirmTaskDeletion(tester, 'Actividad eliminada');
    expect(notificationDeletes, ['eq.tarea-borrar']);
    expect(requestsForTasks, 1);
    _expectTask('Actividad eliminada', visible: false);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('Otra pantalla'))),
    );
    cleanup.complete(204);
    await tester.pumpAndSettle();
    expect(find.text('Otra pantalla'), findsOneWidget);
    expect(find.text('Tarea eliminada.'), findsNothing);
    expect(requestsForTasks, 1);
    expect(deleteRequests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BUG-008 una lectura antigua no restaura una tarea eliminada', (
    tester,
  ) async {
    final task = _task('tarea', 'Actividad eliminada', '2026-12-31');
    savedTasks['tarea'] = task;
    await _openDecember(tester);
    _expectTask('Actividad eliminada', visible: true);

    final old = Completer<List<Map<String, Object?>>>();
    pendingTasks = old.future;
    _refresh(tester);
    await tester.pump();
    expect(requestsForTasks, 2);
    pendingTasks = null;
    await _openTask(tester, 'Actividad eliminada', 'Eliminar tarea');
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
    await tester.pumpAndSettle();
    expect(savedTasks, isEmpty);
    _expectTask('Actividad eliminada', visible: false);

    old.complete([task]);
    await tester.pumpAndSettle();
    _expectTask('Actividad eliminada', visible: false);
  });

  testWidgets(
    'BUG-008 conserva una edición confirmada mientras espera la recarga',
    (tester) async {
      final task = _task('tarea', 'Título anterior', '2026-12-31');
      savedTasks['tarea'] = task;
      await _openDecember(tester);
      final old = Completer<List<Map<String, Object?>>>();
      pendingTasks = old.future;
      _refresh(tester);
      await tester.pump();
      final afterWrite = Completer<List<Map<String, Object?>>>();
      pendingTasks = afterWrite.future;
      await _openTask(tester, 'Título anterior', 'Editar tarea');
      await tester.enterText(
        find.byType(TextField).first,
        'Título actualizado',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Guardar cambios');
      await _reveal(tester, save);
      await tester.tap(save.hitTestable());
      await tester.pumpAndSettle();
      expect(savedTasks['tarea']?['titulo'], 'Título actualizado');
      _expectTask('Título actualizado', visible: true);
      old.complete([task, _task('otra', 'Actividad obsoleta', '2026-12-31')]);
      await tester.pumpAndSettle();
      _expectTask('Título actualizado', visible: true);
      expect(find.text('Título anterior'), findsNothing);
      expect(find.text('Actividad obsoleta'), findsNothing);
      afterWrite.complete(savedTasks.values.toList());
      await tester.pumpAndSettle();
    },
  );

  for (final latestFails in [false, true]) {
    testWidgets(
      'BUG-008 ignora la lectura anterior al navegar (fallo: $latestFails)',
      (tester) async {
        savedTasks['base'] = _task('base', 'Actividad vigente', '2027-02-28');
        await _openDecember(tester);
        await tester.tap(find.text('Ver mes completo'));
        await tester.pumpAndSettle();
        final old = Completer<List<Map<String, Object?>>>();
        pendingTasks = old.future;
        _refresh(tester);
        await tester.pump();
        final latest = Completer<List<Map<String, Object?>>>();
        pendingTasks = latest.future;
        _refresh(tester);
        await tester.pump();
        expect(requestsForTasks, 3);

        final next = find.byIcon(Icons.chevron_right_rounded);
        for (var step = 0; step < 2; step++) {
          await tester.tap(next);
          await tester.pump(const Duration(milliseconds: 16));
        }
        final february = DateTime(2027, 2, 28);
        expect(find.text('Febrero 2027'), findsOneWidget);
        final newTask = _task('nueva', 'Actividad nueva', '2027-02-28');
        if (latestFails) {
          latest.completeError(
            const FormatException('Fallo de lectura reciente'),
          );
        } else {
          latest.complete([newTask]);
        }
        await tester.pumpAndSettle();
        old.complete([_task('vieja', 'Actividad obsoleta', '2027-02-28')]);
        await tester.pumpAndSettle();
        expect(find.text('Febrero 2027'), findsOneWidget);
        expect(find.text('Actividad obsoleta'), findsNothing);
        _expectTask(
          latestFails ? 'Actividad vigente' : 'Actividad nueva',
          visible: true,
          date: february,
        );
        expect(
          find.textContaining('No pudimos cargar el calendario'),
          findsNothing,
        );

        pendingTasks = Future.value([]);
        _refresh(tester);
        await tester.pumpAndSettle();
        _expectTask('Actividad vigente', visible: false, date: february);
        _expectTask('Actividad nueva', visible: false, date: february);
      },
    );
  }

  testWidgets('BUG-008 ignora la respuesta tras desmontar el calendario', (
    tester,
  ) async {
    await _openDecember(tester);
    final pending = Completer<List<Map<String, Object?>>>();
    pendingTasks = pending.future;
    _refresh(tester);
    await tester.pump();
    expect(requestsForTasks, 2);
    await tester.pumpWidget(const MaterialApp(home: Text('Otra pantalla')));
    pending.complete([_task('tardía', 'Actividad tardía', '2026-12-31')]);
    await tester.pumpAndSettle();
    expect(find.text('Otra pantalla'), findsOneWidget);
    expect(find.text('Actividad tardía'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BUG-008 el indicador termina con la carga vigente', (
    tester,
  ) async {
    await _openDecember(tester);
    final old = Completer<List<Map<String, Object?>>>();
    pendingTasks = old.future;
    final indicator = tester.state<RefreshIndicatorState>(
      find.byType(RefreshIndicator),
    );
    unawaited(indicator.show());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(requestsForTasks, 2);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);

    final recent = Completer<List<Map<String, Object?>>>();
    pendingTasks = recent.future;
    _refresh(tester);
    await tester.pump();
    recent.complete([_task('reciente', 'Actividad reciente', '2026-12-31')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    _expectTask('Actividad reciente', visible: true);

    old.completeError(const FormatException('Fallo de la carga anterior'));
    await tester.pumpAndSettle();
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    expect(
      find.textContaining('No pudimos cargar el calendario'),
      findsNothing,
    );
    _expectTask('Actividad reciente', visible: true);
  });

  for (final (size, theme) in [
    (const Size(320, 720), ThemeData.light()),
    (const Size(720, 620), ThemeData.dark()),
  ]) {
    testWidgets('BUG-008 mantiene la identidad por fecha en $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const CalendarPage(initialEvaluationId: 'evaluacion-diciembre'),
        ),
      );
      await tester.pumpAndSettle();
      final evaluationMenu = find.byType(
        PopupMenuButton<EvaluationDetailAction>,
      );
      expect(evaluationMenu, findsOneWidget);
      Navigator.of(tester.element(evaluationMenu)).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ver mes completo'));
      await tester.pumpAndSettle();
      expect(find.text('Diciembre 2026'), findsOneWidget);
      final days = _daySurfaces();
      expect(days, findsNWidgets(35));

      final next = find.byIcon(Icons.chevron_right_rounded);
      await tester.tap(next);
      await tester.pump();
      expect(find.text('Enero 2027'), findsOneWidget);
      _expectPaintedSelection(tester);
      await tester.pump(const Duration(milliseconds: 16));
      _expectPaintedSelection(tester);

      await tester.tap(next);
      await tester.pump();
      expect(find.text('Febrero 2027'), findsOneWidget);
      expect(days, findsNWidgets(28));
      _expectPaintedSelection(tester);
      await tester.tap(find.byIcon(Icons.chevron_left_rounded));
      await tester.pump(const Duration(milliseconds: 16));
      _expectPaintedSelection(tester);
      expect(_dotColors(DateTime(2026, 12, 31)), [_evaluationDot]);

      final january20 = _day(DateTime(2027, 1, 20));
      await _reveal(tester, january20);
      await tester.tap(january20.hitTestable());
      await tester.pumpAndSettle();
      expect(_dayBackground(tester, january20), _selected);

      final tasks = Completer<List<Map<String, Object?>>>();
      pendingTasks = tasks.future;
      final refresh = tester.state<RefreshIndicatorState>(
        find.byType(RefreshIndicator),
      );
      unawaited(refresh.show());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(requestsForTasks, 2);
      await _reveal(tester, next);
      await tester.tap(next.hitTestable());
      await tester.pump();
      final february20 = _day(DateTime(2027, 2, 20));
      expect(_dayBackground(tester, february20), _selected);
      expect(_dotColors(DateTime(2027, 2, 20)), isEmpty);

      tasks.complete([
        _task('estudio', 'Sesión de febrero', '2027-02-20'),
        _task('enero', 'Tarea de enero', '2027-01-20'),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(_dayBackground(tester, february20), _selected);
      expect(_dotColors(DateTime(2027, 2, 20)), [_taskDot]);
      expect(_dotColors(DateTime(2027, 2, 19)), isEmpty);
      await tester.pumpAndSettle();

      final studySession = find.text('Sesión de febrero');
      await _reveal(tester, studySession);
      await tester.tap(studySession.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Repasar contenidos'), findsOneWidget);
      expect(find.textContaining('EDUFLOW_PLAN_ESTUDIO'), findsNothing);
      Navigator.of(tester.element(find.text('Repasar contenidos'))).pop();
      await tester.pumpAndSettle();

      final today = find.text('Hoy');
      await _reveal(tester, today);
      await tester.tap(today.hitTestable());
      await tester.pumpAndSettle();
      final now = DateUtils.dateOnly(DateTime.now());
      final adjacent = DateUtils.addDaysToDate(now, now.day == 1 ? 1 : -1);
      await _reveal(tester, _day(adjacent));
      await tester.tap(_day(adjacent).hitTestable());
      await tester.pumpAndSettle();
      expect(_dayBackground(tester, _day(adjacent)), _selected);
      expect(
        _paintedDecoration(tester, _day(now)).border?.top.color,
        const Color(0xFF8B8FFF),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('BUG-008 desplaza el detalle de clase en altura reducida', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 260);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    CalendarClassDetailAction? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showCalendarClassDetailSheet(
                  context: context,
                  subject: const Asignatura(
                    id: 'clase',
                    nombre: 'Álgebra',
                    estado: EstadoAsignatura.enCurso,
                    origen: OrigenAsignatura.manual,
                  ),
                  startTime: '10:00',
                  endTime: '11:00',
                  room: 'B201',
                  editable: true,
                  spanish: true,
                );
              },
              child: const Text('Abrir clase'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir clase'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('B201'), findsOneWidget);
    final edit = find.text('Editar clase');
    await tester.scrollUntilVisible(edit, 120);
    await tester.tap(edit.hitTestable());
    await tester.pumpAndSettle();
    expect(result, CalendarClassDetailAction.edit);
  });
}

Map<String, Object?> _task(String id, String title, String date) => {
  'id': id,
  'titulo': title,
  if (id == 'estudio')
    'descripcion': 'Repasar contenidos\n[EDUFLOW_PLAN_ESTUDIO:plan:sesion]',
  'prioridad': 'baja',
  'estado': 'pendiente',
  'fecha_entrega': date,
  'creada_en': _timestamp,
  'actualizada_en': _timestamp,
};

Finder _day(DateTime date) => find.byKey(ValueKey(date));

http.Response _failedWrite(http.Request request, int status) => http.Response(
  '{"message":"Operación rechazada"}',
  status,
  request: request,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<void> _confirmTaskDeletion(WidgetTester tester, String title) async {
  await _openTask(tester, title, 'Eliminar tarea');
  await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
  await tester.pumpAndSettle();
}

Future<void> _openDecember(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 900);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    const MaterialApp(
      home: CalendarPage(initialEvaluationId: 'evaluacion-diciembre'),
    ),
  );
  await tester.pumpAndSettle();
  final menu = find.byType(PopupMenuButton<EvaluationDetailAction>);
  Navigator.of(tester.element(menu)).pop();
  await tester.pumpAndSettle();
}

void _refresh(WidgetTester tester) {
  final indicator = tester.widget<RefreshIndicator>(
    find.byType(RefreshIndicator),
  );
  unawaited(indicator.onRefresh());
}

void _expectTask(String title, {required bool visible, DateTime? date}) {
  expect(find.text(title), visible ? findsOneWidget : findsNothing);
  final dots = _dotColors(date ?? DateTime(2026, 12, 31));
  expect(dots, visible ? contains(_taskDot) : isNot(contains(_taskDot)));
}

Future<void> _openTask(WidgetTester tester, String title, String action) async {
  final activity = find.text(title);
  await _reveal(tester, activity);
  await tester.tap(activity.hitTestable());
  await tester.pumpAndSettle();
  final sheet = find.byKey(const ValueKey('task-detail-sheet-surface'));
  await tester.tap(
    find.descendant(
      of: sheet,
      matching: find.byType(PopupMenuButton<TaskDetailAction>),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.35);
  await tester.pump();
}

Finder _daySurfaces() => find.descendant(
  of: find.byType(GridView),
  matching: find.byType(AnimatedContainer),
);

BoxDecoration _paintedDecoration(WidgetTester tester, Finder cell) =>
    tester
            .widget<DecoratedBox>(
              find
                  .descendant(of: cell, matching: find.byType(DecoratedBox))
                  .first,
            )
            .decoration
        as BoxDecoration;

Color? _dayBackground(WidgetTester tester, Finder cell) =>
    _paintedDecoration(tester, cell).color;

Iterable<Color?> _dotColors(DateTime date) => find
    .descendant(of: _day(date), matching: find.byType(DecoratedBox))
    .evaluate()
    .map((element) => (element.widget as DecoratedBox).decoration)
    .whereType<BoxDecoration>()
    .where((decoration) => decoration.shape == BoxShape.circle)
    .map((decoration) => decoration.color);

void _expectPaintedSelection(WidgetTester tester) {
  final cells = _daySurfaces();
  final paintedSelection = <int>[];
  final intendedSelection = <int>[];
  for (var index = 0; index < cells.evaluate().length; index++) {
    final cell = cells.at(index);
    final target = tester.widget<AnimatedContainer>(cell).decoration;
    if ((target as BoxDecoration).color == _selected) {
      intendedSelection.add(index);
    }
    if (_dayBackground(tester, cell) == _selected) paintedSelection.add(index);
  }
  expect(intendedSelection, hasLength(1));
  expect(paintedSelection, intendedSelection);
}
