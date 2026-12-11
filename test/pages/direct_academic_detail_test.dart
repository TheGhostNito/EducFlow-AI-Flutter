import 'dart:async';

import 'package:eduflow_ai/models/asignatura.dart';
import 'package:eduflow_ai/models/evaluacion.dart';
import 'package:eduflow_ai/models/nota.dart';
import 'package:eduflow_ai/models/tarea.dart';
import 'package:eduflow_ai/pages/calendar/calendar_page.dart';
import 'package:eduflow_ai/pages/evaluations/evaluations_page.dart';
import 'package:eduflow_ai/pages/tasks/tasks_page.dart';
import 'package:eduflow_ai/services/asignaturas_service.dart';
import 'package:eduflow_ai/services/evaluaciones_service.dart';
import 'package:eduflow_ai/services/notas_service.dart';
import 'package:eduflow_ai/services/tareas_service.dart';
import 'package:eduflow_ai/widgets/app_viewport.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Sustituye el almacenamiento de SharedPreferencesAsync durante esta prueba.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  final DateTime now = DateTime(2026, 9, 7);

  test('Tareas localiza por ID el elemento que debe abrir directamente', () {
    final List<Tarea> tasks = [
      Tarea(
        id: 'task-1',
        titulo: 'Primera',
        prioridad: PrioridadTarea.media,
        estado: EstadoTarea.pendiente,
        creadaEn: now,
        actualizadaEn: now,
      ),
      Tarea(
        id: 'task-2',
        titulo: 'Objetivo',
        prioridad: PrioridadTarea.alta,
        estado: EstadoTarea.pendiente,
        creadaEn: now,
        actualizadaEn: now,
      ),
    ];

    expect(findTaskForInitialDetail(tasks, 'task-2')?.titulo, 'Objetivo');
    expect(findTaskForInitialDetail(tasks, 'missing'), isNull);
  });

  testWidgets(
    'BUG-006 confirma o cancela desde el detalle durante el teclado',
    (tester) async {
      final previousPreferences = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            'educflow-swipe-delete-tasks-v2': true,
          });
      addTearDown(
        () => SharedPreferencesAsyncPlatform.instance = previousPreferences,
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 300);
      tester.view.viewPadding = const FakeViewPadding(top: 20, bottom: 48);
      addTearDown(tester.view.reset);
      final task = Tarea(
        id: 'study-session',
        titulo: 'Repaso de álgebra',
        descripcion: '[EDUFLOW_PLAN_ESTUDIO:plan:session]',
        prioridad: PrioridadTarea.media,
        estado: EstadoTarea.pendiente,
        creadaEn: now,
        actualizadaEn: now,
      );
      final tasks = _DeletionDataSource(task);
      final taskService = TareasService(
        dataSource: tasks,
        uidProvider: () => 'user',
        limpiarEstadoNotificacion: (_) async {},
      );
      final subjectsService = AsignaturasService(
        dataSource: _SubjectsDataSource([]),
        uidProvider: () => 'user',
      );

      void setKeyboard(double bottom) {
        tester.view.padding = FakeViewPadding(
          top: 20,
          bottom: bottom == 0 ? 48 : 0,
        );
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
      }

      Future<void> openConfirmation(int attempt) async {
        setKeyboard(236);
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => AppViewport(child: child!),
            home: TasksPage(
              key: ValueKey(attempt),
              initialTaskId: task.id,
              tareasService: taskService,
              asignaturasService: subjectsService,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(tasks.deletions, isEmpty);
        await tester.tap(find.byTooltip('Eliminar tarea').hitTestable());
        await tester.pumpAndSettle();
        expect(tasks.deletions, isEmpty);
      }

      final cancel = find.widgetWithText(TextButton, 'Cancelar').hitTestable();
      final confirm = find
          .widgetWithText(FilledButton, 'Eliminar')
          .hitTestable();

      void expectActionsWithin(double bottom) {
        expect(tester.takeException(), isNull);
        expect(cancel, findsOneWidget);
        expect(confirm, findsOneWidget);
        for (final button in [cancel, confirm]) {
          final bounds = tester.getRect(button);
          expect(bounds.top, greaterThanOrEqualTo(20));
          expect(bounds.bottom, lessThanOrEqualTo(bottom));
        }
        expect(tasks.deletions, isEmpty);
      }

      await openConfirmation(1);
      expectActionsWithin(64);
      setKeyboard(188);
      await tester.pump();
      expectActionsWithin(112);
      setKeyboard(0);
      await tester.pumpAndSettle();
      expectActionsWithin(252);
      expect(find.byType(AlertDialog), findsOneWidget);
      setKeyboard(188);
      await tester.pump();
      expectActionsWithin(112);
      await tester.tap(cancel);
      setKeyboard(0);
      await tester.pumpAndSettle();
      expect(tasks.deletions, isEmpty);
      expect(find.byKey(ValueKey('swipe-tarea-${task.id}')), findsOneWidget);

      await openConfirmation(2);
      expectActionsWithin(64);
      setKeyboard(188);
      await tester.pump();
      expectActionsWithin(112);
      await tester.tap(confirm);
      setKeyboard(0);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tasks.deletions, [task.id]);
      expect(find.byKey(ValueKey('swipe-tarea-${task.id}')), findsNothing);
    },
  );

  test('Calendario localiza por ID la evaluación que debe enfocar', () {
    final List<Evaluacion> evaluations = [
      Evaluacion(
        id: 'evaluation-1',
        titulo: 'Unidad 1',
        asignaturaId: 'subject',
        tipo: TipoEvaluacion.prueba,
        fecha: now,
        creadaEn: now,
        actualizadaEn: now,
      ),
      Evaluacion(
        id: 'evaluation-2',
        titulo: 'Unidad 2',
        asignaturaId: 'subject',
        tipo: TipoEvaluacion.examen,
        fecha: now.add(const Duration(days: 1)),
        creadaEn: now,
        actualizadaEn: now,
      ),
    ];

    expect(
      findEvaluationForInitialDetail(evaluations, 'evaluation-2')?.titulo,
      'Unidad 2',
    );
    expect(findEvaluationForInitialDetail(evaluations, 'missing'), isNull);
    expect(
      findEvaluationForDetail(evaluations, 'evaluation-2')?.titulo,
      'Unidad 2',
    );
    expect(findEvaluationForDetail(evaluations, 'missing'), isNull);
  });

  test('Evaluaciones deriva el estado temporal sin persistirlo', () {
    Evaluacion evaluation(DateTime date) => Evaluacion(
      id: 'evaluation',
      titulo: 'Prueba',
      asignaturaId: 'subject',
      tipo: TipoEvaluacion.prueba,
      fecha: date,
      creadaEn: now,
      actualizadaEn: now,
    );

    expect(
      estadoTemporalEvaluacion(evaluation(DateTime(2026, 9, 6)), ahora: now),
      EstadoTemporalEvaluacion.anterior,
    );
    expect(
      estadoTemporalEvaluacion(evaluation(now), ahora: now),
      EstadoTemporalEvaluacion.hoy,
    );
    expect(
      estadoTemporalEvaluacion(evaluation(DateTime(2026, 9, 8)), ahora: now),
      EstadoTemporalEvaluacion.proxima,
    );
  });

  test('Tareas y evaluaciones se filtran por asignatura', () {
    final List<Tarea> tasks = [
      Tarea(
        id: 'task-a',
        titulo: 'Tarea A',
        asignaturaId: 'subject-a',
        prioridad: PrioridadTarea.media,
        estado: EstadoTarea.pendiente,
        creadaEn: now,
        actualizadaEn: now,
      ),
      Tarea(
        id: 'task-b',
        titulo: 'Tarea B',
        asignaturaId: 'subject-b',
        prioridad: PrioridadTarea.media,
        estado: EstadoTarea.pendiente,
        creadaEn: now,
        actualizadaEn: now,
      ),
    ];
    final List<Evaluacion> evaluations = [
      Evaluacion(
        id: 'evaluation-a',
        titulo: 'Evaluación A',
        asignaturaId: 'subject-a',
        tipo: TipoEvaluacion.prueba,
        fecha: now,
        creadaEn: now,
        actualizadaEn: now,
      ),
      Evaluacion(
        id: 'evaluation-b',
        titulo: 'Evaluación B',
        asignaturaId: 'subject-b',
        tipo: TipoEvaluacion.prueba,
        fecha: now,
        creadaEn: now,
        actualizadaEn: now,
      ),
    ];

    expect(filterTasksForSubject(tasks, 'subject-a').single.id, 'task-a');
    expect(
      filterEvaluationsForSubject(evaluations, 'subject-a').single.id,
      'evaluation-a',
    );
    expect(filterTasksForSubject(tasks, null), hasLength(2));
    expect(filterEvaluationsForSubject(evaluations, ''), hasLength(2));
  });

  testWidgets('Evaluaciones carga el listado y abre el detalle por ID', (
    tester,
  ) async {
    final DateTime today = DateTime.now();
    final Evaluacion evaluation = Evaluacion(
      id: 'evaluation-direct',
      titulo: 'Examen integrador',
      asignaturaId: 'subject',
      tipo: TipoEvaluacion.examen,
      fecha: today.add(const Duration(days: 2)),
      descripcion: 'Contenidos de todas las unidades.',
      ponderacion: 35,
      creadaEn: today,
      actualizadaEn: today,
    );
    final evaluationsService = EvaluacionesService(
      dataSource: _EvaluationsDataSource([evaluation]),
      uidProvider: () => 'user',
    );
    final subjectsService = AsignaturasService(
      dataSource: _SubjectsDataSource([
        const Asignatura(
          id: 'subject',
          nombre: 'Matemática',
          estado: EstadoAsignatura.enCurso,
          origen: OrigenAsignatura.manual,
        ),
      ]),
      uidProvider: () => 'user',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: EvaluationsPage(
          initialEvaluationId: evaluation.id,
          evaluacionesService: evaluationsService,
          asignaturasService: subjectsService,
          gradesLoader: () async => const DatosCalificacionesEvaluaciones(
            configuracion: ConfiguracionNotas.predeterminada,
            calificaciones: {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      find.byKey(const ValueKey('evaluation-card-evaluation-direct')),
      findsOneWidget,
    );
    expect(find.text('Examen integrador'), findsWidgets);
    expect(find.text('Matemática'), findsWidgets);
    expect(find.text('Contenidos de todas las unidades.'), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);
  });

  testWidgets('Evaluaciones muestra una nota real y la retira al recargar', (
    tester,
  ) async {
    final DateTime yesterday = DateTime.now().subtract(const Duration(days: 1));
    final Evaluacion evaluation = Evaluacion(
      id: 'evaluation-graded',
      titulo: 'Prueba corregida',
      asignaturaId: 'subject',
      tipo: TipoEvaluacion.prueba,
      fecha: yesterday,
      creadaEn: yesterday,
      actualizadaEn: yesterday,
    );
    final dataSource = _EvaluationsDataSource([evaluation]);
    final gradeChanges = StreamController<void>.broadcast();
    final evaluationsService = EvaluacionesService(
      dataSource: dataSource,
      uidProvider: () => 'user',
    );
    final subjectsService = AsignaturasService(
      dataSource: _SubjectsDataSource([
        const Asignatura(
          id: 'subject',
          nombre: 'Matemática',
          estado: EstadoAsignatura.enCurso,
          origen: OrigenAsignatura.manual,
        ),
      ]),
      uidProvider: () => 'user',
    );
    DatosCalificacionesEvaluaciones grades =
        const DatosCalificacionesEvaluaciones(
          configuracion: ConfiguracionNotas(
            notaMinima: 1,
            notaMaxima: 7,
            notaAprobacion: 4,
            decimales: 1,
            politicaRedondeo: PoliticaRedondeoNotas.masCercano,
          ),
          calificaciones: {
            'evaluation-graded': CalificacionEvaluacion(
              evaluacionId: 'evaluation-graded',
              nota: 2.5,
            ),
          },
        );

    await tester.pumpWidget(
      MaterialApp(
        home: EvaluationsPage(
          evaluacionesService: evaluationsService,
          asignaturasService: subjectsService,
          gradesLoader: () async => grades,
          gradeChanges: () => gradeChanges.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Anterior'), findsOneWidget);
    expect(find.text('Evaluada'), findsOneWidget);
    expect(find.text('Nota: 2,5'), findsOneWidget);
    expect(find.text('Aprobada'), findsNothing);
    final Text evaluatedLabel = tester.widget<Text>(find.text('Evaluada'));
    expect(evaluatedLabel.style?.color, const Color(0xFF059669));

    await tester.tap(
      find.byKey(const ValueKey('evaluation-card-evaluation-graded')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('evaluation-detail-graded')),
      findsOneWidget,
    );
    expect(find.text('2,5'), findsOneWidget);

    Navigator.of(tester.element(find.text('Prueba corregida').last)).pop();
    await tester.pumpAndSettle();
    grades = const DatosCalificacionesEvaluaciones(
      configuracion: ConfiguracionNotas.predeterminada,
      calificaciones: {},
    );
    gradeChanges.add(null);
    await tester.pumpAndSettle();

    expect(find.text('Anterior'), findsOneWidget);
    expect(find.text('Evaluada'), findsNothing);
    expect(find.text('Nota: 2,5'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await gradeChanges.close();
    await dataSource.dispose();
  });
}

class _EvaluationsDataSource implements EvaluacionesDataSource {
  _EvaluationsDataSource(this.items);

  final List<Evaluacion> items;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  Future<void> dispose() => _changes.close();

  @override
  Future<List<Evaluacion>> obtenerTodas(String uid) async => List.of(items);

  @override
  Future<Evaluacion?> obtenerPorId(String uid, String id) async {
    for (final Evaluacion item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  Future<Evaluacion> crear(String uid, Evaluacion evaluacion) async =>
      evaluacion;

  @override
  Future<void> actualizar(String uid, Evaluacion evaluacion) async {}

  @override
  Future<void> eliminar(String uid, String id) async {}

  @override
  Stream<void> observarCambios(String uid) => _changes.stream;
}

class _SubjectsDataSource implements AsignaturasDataSource {
  _SubjectsDataSource(this.items);

  final List<Asignatura> items;

  @override
  Future<List<Asignatura>> obtenerTodas(String uid) async => List.of(items);

  @override
  Future<Asignatura?> obtenerPorId(String uid, String id) async {
    for (final Asignatura item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  Future<void> agregar(String uid, Asignatura asignatura) async {}

  @override
  Future<void> actualizar(String uid, Asignatura asignatura) async {}

  @override
  Future<void> eliminar(String uid, String id) async {}

  @override
  Stream<void> observarCambios(String uid) => const Stream<void>.empty();
}

class _DeletionDataSource implements TareasDataSource {
  _DeletionDataSource(this.task);

  final Tarea task;
  final List<String> deletions = [];

  @override
  Future<List<Tarea>> obtenerTodas(String uid) async => [
    if (!deletions.contains(task.id)) task,
  ];

  @override
  Future<void> eliminar(String uid, String id) async => deletions.add(id);

  @override
  Future<Tarea?> obtenerPorId(String uid, String id) =>
      throw UnimplementedError();

  @override
  Future<Tarea> crear(String uid, Tarea tarea) => throw UnimplementedError();

  @override
  Future<Tarea> actualizar(String uid, Tarea tarea) =>
      throw UnimplementedError();

  @override
  Stream<void> observarCambios(String uid) => const Stream<void>.empty();
}
