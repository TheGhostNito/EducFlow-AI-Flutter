import 'dart:async';

import 'package:eduflow_ai/core/auth/session_controller.dart';
import 'package:eduflow_ai/models/asignatura.dart';
import 'package:eduflow_ai/models/evaluacion.dart';
import 'package:eduflow_ai/models/tarea.dart';
import 'package:eduflow_ai/services/academic_notification_scheduler.dart';
import 'package:eduflow_ai/services/notification_feed_service.dart';
import 'package:eduflow_ai/services/time_format_service.dart';
import 'package:eduflow_ai/services/user_preferences_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  SessionUserIdentity identity(String uid) => SessionUserIdentity(
    uid: uid,
    email: '$uid@example.com',
    displayName: uid,
  );

  Future<void> flushSessionChanges() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  Tarea futureTask(String uid) {
    final now = DateTime.now();
    return Tarea(
      id: 'task-$uid',
      titulo: 'Tarea $uid',
      prioridad: PrioridadTarea.media,
      estado: EstadoTarea.pendiente,
      fechaEntrega: now.add(const Duration(days: 3)),
      creadaEn: now,
      actualizadaEn: now,
    );
  }

  const classBlock = BloqueHorario(
    dia: DiaSemana.lunes,
    horaInicio: '17:30',
    horaFin: '18:30',
  );
  const subject = Asignatura(
    id: 'math',
    nombre: 'Matemática',
    estado: EstadoAsignatura.enCurso,
    origen: OrigenAsignatura.manual,
    horario: [classBlock],
  );

  Future<SessionController> readyController() async {
    final auth = StreamController<SessionUserIdentity?>();
    final controller = SessionController(
      currentUserProvider: () => identity('clock'),
      authChanges: auth.stream,
      sessionPreparation: (_, _, _) async {},
      signOutAction: () async {},
    );
    await controller.requestPreparation();
    addTearDown(() async {
      controller.dispose();
      await auth.close();
    });
    return controller;
  }

  test(
    'el formato cambia los avisos visibles y conserva las horas académicas',
    () {
      final notice = NotificationFeedService.instance
          .generar(
            asignaturas: [subject],
            tareas: [],
            evaluaciones: [],
            spanish: true,
            now: DateTime(2026, 11, 23, 19),
          )
          .single
          .copyWith(leida: true);
      final service = TimeFormatService.forTesting((_) async {});
      addTearDown(service.dispose);

      final label = notice.mostrarMensaje(
        (hour) => service.formatReminderTime(hour, '12h', spanish: true),
      );
      expect(label, contains('5:30 p.m. a 6:30 p.m.'));
      expect(notice.mensaje, contains('17:30 a 18:30'));
      expect(notice.horaEvento, '17:30');
      expect(notice.momentoOrden, DateTime(2026, 11, 23, 17, 30));
      expect(notice.leida, isTrue);
    },
  );

  test(
    'cambiar formato conserva las horas, los IDs y el payload programados',
    () async {
      final controller = await readyController();
      final notifications = _FakeNotifications();
      var format = '24h';
      var subjects = [subject];
      final scheduler = AcademicNotificationScheduler.forTesting(
        sessionController: controller,
        loadPendingNotifications: notifications.loadPending,
        cancelNotification: notifications.cancel,
        scheduleNotification: notifications.schedule,
        loadSubjects: () async => subjects,
        loadPreferences: () async =>
            UserPreferences.defaults.copyWith(timeFormat: format),
      );
      addTearDown(scheduler.dispose);

      await scheduler.syncNow();
      final original = Map.of(notifications.requests);
      expect(original, isNotEmpty);
      expect(
        original.values.every((item) => item.body.contains('17:30')),
        isTrue,
      );
      notifications.attempts.clear();
      for (final nextFormat in ['12h', '24h', '12h']) {
        format = nextFormat;
        await scheduler.syncNow();
        expect(notifications.requests, original);
        expect(notifications.attempts, isEmpty);
        expect(notifications.cancelled, isEmpty);
      }
      subjects = [
        subject,
        const Asignatura(
          id: 'new-class',
          nombre: 'Nueva clase',
          estado: EstadoAsignatura.enCurso,
          origen: OrigenAsignatura.manual,
          horario: [classBlock],
        ),
      ];
      format = '12h';
      await scheduler.syncNow();
      expect(notifications.attempts, isNotEmpty);
      expect(
        notifications.attempts.every(
          (item) => item.body == 'Nueva clase comienza a las 5:30 p.m.',
        ),
        isTrue,
      );
      expect(
        notifications.requests.values.where(
          (item) => original.containsKey(item.id),
        ),
        unorderedEquals(original.values),
      );
      expect(
        notifications.requests.length,
        original.length + notifications.attempts.length,
      );

      subjects = [
        const Asignatura(
          id: 'math',
          nombre: 'Matemática',
          estado: EstadoAsignatura.enCurso,
          origen: OrigenAsignatura.manual,
          horario: [
            BloqueHorario(
              dia: DiaSemana.lunes,
              horaInicio: '18:00',
              horaFin: '19:00',
            ),
          ],
        ),
        subjects.last,
      ];
      notifications.attempts.clear();
      format = '24h';
      await scheduler.syncNow();
      for (final old in original.values) {
        final changed = notifications.requests[old.id]!;
        expect(changed.dateTime, old.dateTime.add(const Duration(minutes: 30)));
        expect(changed.payload, old.payload.replaceFirst('|17:30', '|18:00'));
        expect(changed.body, 'Matemática comienza a las 18:00.');
      }
      expect(
        notifications.attempts.every((item) => item.payload.contains('|math|')),
        isTrue,
      );
      expect(notifications.cancelled, isEmpty);
    },
  );

  for (final failurePosition in [1, 2, 3]) {
    test(
      'un fallo en el reemplazo $failurePosition se informa y se recupera sin cancelar los demás',
      () async {
        final controller = await readyController();
        final notifications = _FakeNotifications();
        var preferences = UserPreferences.defaults.copyWith(timeFormat: '24h');
        var tasks = [
          for (final index in [1, 2, 3]) futureTask('$index'),
        ];
        final scheduler = AcademicNotificationScheduler.forTesting(
          sessionController: controller,
          loadPendingNotifications: notifications.loadPending,
          cancelNotification: notifications.cancel,
          scheduleNotification: notifications.schedule,
          loadTasks: () async => tasks,
          loadPreferences: () async => preferences,
        );
        addTearDown(scheduler.dispose);
        await scheduler.syncNow();
        final original = Map.of(notifications.requests);
        expect(original, hasLength(3));
        notifications.attempts.clear();
        notifications.failAt = failurePosition;

        // El adaptador está preparado para fallar. Un ajuste visual no lo invoca.
        preferences = preferences.copyWith(timeFormat: '12h');
        await scheduler.syncNow();
        expect(notifications.attempts, isEmpty);
        expect(notifications.requests, original);

        // Un cambio real conserva el ID y el payload. El fallo puede afectar al
        // ID en curso, incluso si el adaptador rechazó la solicitud.
        preferences = preferences.copyWith(
          notifications: preferences.notifications.copyWith(
            taskReminderTime: '19:00',
          ),
        );
        notifications.dropFailedRequest = failurePosition == 3;
        await expectLater(scheduler.syncNow(), throwsStateError);
        expect(notifications.cancelled, isEmpty);
        expect(notifications.attempts, hasLength(failurePosition));
        final failed = notifications.attempts.last;
        for (final id in original.keys.where((id) => id != failed.id)) {
          expect(notifications.requests[id]?.payload, original[id]?.payload);
        }
        expect(
          notifications.requests[failed.id],
          notifications.dropFailedRequest ? isNull : same(original[failed.id]),
        );

        notifications.failAt = null;
        notifications.attempts.clear();
        await scheduler.syncNow();
        expect(notifications.attempts, hasLength(4 - failurePosition));
        expect(notifications.requests.keys, unorderedEquals(original.keys));
        for (final request in notifications.requests.values) {
          expect(
            request.dateTime,
            original[request.id]!.dateTime.add(const Duration(hours: 1)),
          );
          expect(request.payload, original[request.id]!.payload);
        }

        final removedId = notifications.requests.values
            .singleWhere((request) => request.payload == 'academic|task|task-1')
            .id;
        final previousDueDate = tasks.first.fechaEntrega!;
        final newDueDate = DateTime(
          previousDueDate.year,
          previousDueDate.month,
          previousDueDate.day + 2,
        );
        tasks = [
          tasks.first.copyWith(fechaEntrega: newDueDate),
          ...tasks.skip(1),
        ];
        notifications.attempts.clear();
        await scheduler.syncNow();
        final moved = notifications.attempts.single;
        expect(moved.id, removedId);
        expect(moved.payload, original[removedId]!.payload);
        expect(
          moved.dateTime,
          DateTime(
            newDueDate.year,
            newDueDate.month,
            newDueDate.day,
            19,
          ).subtract(const Duration(days: 1)),
        );

        tasks = tasks.skip(1).toList();
        await scheduler.syncNow();
        expect(notifications.cancelled, [removedId]);
        expect(notifications.requests, hasLength(2));
        preferences = preferences.copyWith(
          notifications: preferences.notifications.copyWith(
            tasksEnabled: false,
          ),
        );
        await scheduler.syncNow();
        expect(notifications.requests, isEmpty);
        notifications.attempts.clear();
        preferences = preferences.copyWith(timeFormat: '24h');
        await scheduler.syncNow();
        expect(notifications.attempts, isEmpty);
        expect(notifications.requests, isEmpty);
      },
    );
  }

  for (final spanish in [true, false]) {
    test(
      'los recordatorios de clases en 12 horas tienen un punto final ($spanish)',
      () async {
        final controller = await readyController();
        final notifications = _FakeNotifications();
        final scheduler = AcademicNotificationScheduler.forTesting(
          sessionController: controller,
          loadPendingNotifications: notifications.loadPending,
          cancelNotification: notifications.cancel,
          scheduleNotification: notifications.schedule,
          isSpanish: () => spanish,
          loadSubjects: () async => [
            subject,
            const Asignatura(
              id: 'morning',
              nombre: 'Física',
              estado: EstadoAsignatura.enCurso,
              origen: OrigenAsignatura.manual,
              horario: [
                BloqueHorario(
                  dia: DiaSemana.lunes,
                  horaInicio: '08:00',
                  horaFin: '09:00',
                ),
              ],
            ),
          ],
          loadPreferences: () async =>
              UserPreferences.defaults.copyWith(timeFormat: '12h'),
        );
        addTearDown(scheduler.dispose);
        await scheduler.syncNow();
        expect(
          notifications.scheduled.map((item) => item.body).toSet(),
          spanish
              ? {
                  'Matemática comienza a las 5:30 p.m.',
                  'Física comienza a las 8:00 a.m.',
                }
              : {'Matemática starts at 5:30 PM.', 'Física starts at 8:00 AM.'},
        );
      },
    );
  }

  test(
    'A logout B serializa la limpieza lenta antes de programar la sesión nueva',
    () async {
      SessionUserIdentity? current = identity('a');
      final auth = StreamController<SessionUserIdentity?>();
      final controller = SessionController(
        currentUserProvider: () => current,
        authChanges: auth.stream,
        sessionPreparation: (_, _, _) async {},
        signOutAction: () async {},
      );
      await controller.requestPreparation();
      final notifications = _FakeNotifications()
        ..pending[100] = 'academic|task|old-a'
        ..pauseNextCancellation();
      final scheduler = _scheduler(
        controller: controller,
        notifications: notifications,
        loadTasks: () async => [futureTask(current!.uid)],
      );
      scheduler.start();
      addTearDown(() async {
        await scheduler.dispose();
        controller.dispose();
        await auth.close();
      });

      current = null;
      auth.add(null);
      await notifications.cancellationStarted.future;

      current = identity('b');
      await controller.authenticate<void>(
        operation: () async {
          auth.add(current);
        },
      );
      final syncB = scheduler.syncNow();
      await flushSessionChanges();

      expect(controller.status, SessionStatus.ready);
      expect(controller.activeUid, 'b');
      expect(notifications.scheduled, isEmpty);

      notifications.finishCancellation();
      await syncB;

      expect(notifications.pending.values, contains('academic|task|task-b'));
      expect(
        notifications.pending.values,
        isNot(contains('academic|task|old-a')),
      );
    },
  );

  test('misma UID en una generación nueva espera la limpieza de la generación anterior', () async {
    SessionUserIdentity? current = identity('same-user');
    final auth = StreamController<SessionUserIdentity?>();
    final controller = SessionController(
      currentUserProvider: () => current,
      authChanges: auth.stream,
      sessionPreparation: (_, _, _) async {},
      signOutAction: () async {},
    );
    await controller.requestPreparation();
    final firstTicket = controller.captureTicket()!;
    final notifications = _FakeNotifications()
      ..pending[200] = 'academic|task|old-generation'
      ..pauseNextCancellation();
    final scheduler = _scheduler(
      controller: controller,
      notifications: notifications,
      loadTasks: () async => [futureTask('same-user')],
    );
    scheduler.start();
    addTearDown(() async {
      await scheduler.dispose();
      controller.dispose();
      await auth.close();
    });

    current = null;
    auth.add(null);
    await notifications.cancellationStarted.future;

    current = identity('same-user');
    await controller.authenticate<void>(
      operation: () async {
        auth.add(current);
      },
    );
    final secondTicket = controller.captureTicket()!;
    final newGenerationSync = scheduler.syncNow();
    await flushSessionChanges();

    expect(secondTicket.uid, firstTicket.uid);
    expect(secondTicket.generation, isNot(firstTicket.generation));
    expect(notifications.scheduled, isEmpty);

    notifications.finishCancellation();
    await newGenerationSync;

    expect(
      notifications.pending.values,
      contains('academic|task|task-same-user'),
    );
    expect(
      notifications.pending.values,
      isNot(contains('academic|task|old-generation')),
    );
  });

  test(
    'syncNow antiguo no produce efectos después de invalidar su ticket',
    () async {
      SessionUserIdentity? current = identity('a');
      final auth = StreamController<SessionUserIdentity?>();
      final preferencesPending = Completer<void>();
      final preferencesStarted = Completer<void>();
      final controller = SessionController(
        currentUserProvider: () => current,
        authChanges: auth.stream,
        sessionPreparation: (_, _, _) async {},
        signOutAction: () async {},
      );
      await controller.requestPreparation();
      final notifications = _FakeNotifications();
      final scheduler = _scheduler(
        controller: controller,
        notifications: notifications,
        loadTasks: () async => [futureTask('a')],
        beforePreferences: () async {
          if (!preferencesStarted.isCompleted) {
            preferencesStarted.complete();
            await preferencesPending.future;
          }
        },
      );
      scheduler.start();
      addTearDown(() async {
        await scheduler.dispose();
        controller.dispose();
        await auth.close();
      });

      final oldSync = scheduler.syncNow();
      await preferencesStarted.future;

      current = identity('b');
      auth.add(current);
      await flushSessionChanges();
      preferencesPending.complete();
      await oldSync;
      await scheduler.waitForIdle();

      expect(controller.activeUid, 'b');
      expect(notifications.scheduled, isEmpty);
      expect(notifications.cancelled, isEmpty);
    },
  );

  test(
    'logout normal limpia las notificaciones académicas anteriores',
    () async {
      SessionUserIdentity? current = identity('a');
      final auth = StreamController<SessionUserIdentity?>();
      final controller = SessionController(
        currentUserProvider: () => current,
        authChanges: auth.stream,
        sessionPreparation: (_, _, _) async {},
        signOutAction: () async {},
      );
      await controller.requestPreparation();
      final notifications = _FakeNotifications()
        ..pending.addAll({
          1: 'academic|task|a',
          2: 'general',
          3: 'academic|evaluation|a',
        });
      final scheduler = _scheduler(
        controller: controller,
        notifications: notifications,
      );
      scheduler.start();
      addTearDown(() async {
        await scheduler.dispose();
        controller.dispose();
        await auth.close();
      });

      current = null;
      auth.add(null);
      await flushSessionChanges();
      await scheduler.waitForIdle();

      expect(notifications.cancelled, [1, 3]);
      expect(notifications.pending, {2: 'general'});
    },
  );

  test('un evento Realtime de evaluaciones vuelve a sincronizar', () async {
    final current = identity('u1');
    final auth = StreamController<SessionUserIdentity?>();
    final evaluationChanges = StreamController<void>.broadcast();
    final controller = SessionController(
      currentUserProvider: () => current,
      authChanges: auth.stream,
      sessionPreparation: (_, _, _) async {},
      signOutAction: () async {},
    );
    await controller.requestPreparation();
    final notifications = _FakeNotifications();
    var evaluationLoads = 0;
    final scheduler = _scheduler(
      controller: controller,
      notifications: notifications,
      loadEvaluations: () async {
        evaluationLoads++;
        return const [];
      },
      watchEvaluations: () => evaluationChanges.stream,
      syncDelay: Duration.zero,
    );
    scheduler.start();
    addTearDown(() async {
      await scheduler.dispose();
      controller.dispose();
      await auth.close();
      await evaluationChanges.close();
    });

    await Future<void>.delayed(const Duration(milliseconds: 10));
    await scheduler.waitForIdle();
    final initialLoads = evaluationLoads;

    evaluationChanges.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await scheduler.waitForIdle();

    expect(initialLoads, greaterThan(0));
    expect(evaluationLoads, initialLoads + 1);
  });

  test('un evento Realtime de tareas vuelve a sincronizar', () async {
    final current = identity('u1');
    final auth = StreamController<SessionUserIdentity?>();
    final taskChanges = StreamController<void>.broadcast();
    final controller = SessionController(
      currentUserProvider: () => current,
      authChanges: auth.stream,
      sessionPreparation: (_, _, _) async {},
      signOutAction: () async {},
    );
    await controller.requestPreparation();
    final notifications = _FakeNotifications();
    var taskLoads = 0;
    final scheduler = _scheduler(
      controller: controller,
      notifications: notifications,
      loadTasks: () async {
        taskLoads++;
        return const [];
      },
      watchTasks: () => taskChanges.stream,
      syncDelay: Duration.zero,
    );
    scheduler.start();
    addTearDown(() async {
      await scheduler.dispose();
      controller.dispose();
      await auth.close();
      await taskChanges.close();
    });

    await Future<void>.delayed(const Duration(milliseconds: 10));
    await scheduler.waitForIdle();
    final initialLoads = taskLoads;

    taskChanges.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await scheduler.waitForIdle();

    expect(initialLoads, greaterThan(0));
    expect(taskLoads, initialLoads + 1);
  });
}

AcademicNotificationScheduler _scheduler({
  required SessionController controller,
  required _FakeNotifications notifications,
  Future<List<Tarea>> Function()? loadTasks,
  Stream<void> Function()? watchTasks,
  Future<List<Evaluacion>> Function()? loadEvaluations,
  Stream<void> Function()? watchEvaluations,
  Future<void> Function()? beforePreferences,
  Duration syncDelay = const Duration(days: 1),
}) {
  return AcademicNotificationScheduler.forTesting(
    sessionController: controller,
    loadPendingNotifications: notifications.loadPending,
    cancelNotification: notifications.cancel,
    scheduleNotification: notifications.schedule,
    loadPreferences: () async {
      await beforePreferences?.call();
      return UserPreferences.defaults;
    },
    loadTasks: loadTasks,
    watchTasks: watchTasks,
    loadEvaluations: loadEvaluations,
    watchEvaluations: watchEvaluations,
    syncDelay: syncDelay,
  );
}

class _FakeNotifications {
  final Map<int, String> pending = {};
  final requests = <int, AcademicNotificationRequest>{};
  final attempts = <AcademicNotificationRequest>[];
  final List<int> cancelled = [];
  final List<AcademicNotificationRequest> scheduled = [];
  int? failAt;
  bool dropFailedRequest = false;
  Completer<void> cancellationStarted = Completer<void>();
  Completer<void>? _cancellationBarrier;

  void pauseNextCancellation() {
    cancellationStarted = Completer<void>();
    _cancellationBarrier = Completer<void>();
  }

  void finishCancellation() {
    _cancellationBarrier?.complete();
    _cancellationBarrier = null;
  }

  Future<List<AcademicPendingNotification>> loadPending() async {
    return pending.entries
        .map(
          (entry) =>
              AcademicPendingNotification(id: entry.key, payload: entry.value),
        )
        .toList();
  }

  Future<void> cancel(int id) async {
    if (!cancellationStarted.isCompleted) {
      cancellationStarted.complete();
    }
    final barrier = _cancellationBarrier;
    if (barrier != null) {
      await barrier.future;
    }
    cancelled.add(id);
    pending.remove(id);
    requests.remove(id);
  }

  Future<void> schedule(AcademicNotificationRequest request) async {
    attempts.add(request);
    if (attempts.length == failAt) {
      if (dropFailedRequest) {
        pending.remove(request.id);
        requests.remove(request.id);
      }
      throw StateError('Fallo simulado al programar ${request.id}');
    }
    scheduled.add(request);
    pending[request.id] = request.payload;
    requests[request.id] = request;
  }
}
