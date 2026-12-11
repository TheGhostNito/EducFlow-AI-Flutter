import 'package:eduflow_ai/models/asignatura.dart';
import 'package:eduflow_ai/models/evaluacion.dart';
import 'package:eduflow_ai/models/nota.dart';
import 'package:eduflow_ai/models/plan_estudio.dart';
import 'package:eduflow_ai/models/tarea.dart';
import 'package:eduflow_ai/services/ai_local_grades.dart';
import 'package:eduflow_ai/services/ai_local_study_plan.dart';
import 'package:eduflow_ai/services/ai_schedule_context_builder.dart';
import 'package:eduflow_ai/services/notas_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final hoy = DateTime(2026, 12, 7, 15);
  final ramo = Asignatura(
    id: 'mat',
    nombre: 'Matemáticas',
    sigla: 'MAT101',
    estado: EstadoAsignatura.enCurso,
    origen: OrigenAsignatura.manual,
    horario: const [
      BloqueHorario(
        dia: DiaSemana.lunes,
        horaInicio: '18:00',
        horaFin: '19:00',
      ),
    ],
  );
  final evaluaciones = [
    Evaluacion(
      id: 'control',
      titulo: 'Control 1',
      asignaturaId: ramo.id,
      tipo: TipoEvaluacion.control,
      fecha: DateTime(2026, 12, 3),
      creadaEn: hoy,
      actualizadaEn: hoy,
      ponderacion: 40,
    ),
    Evaluacion(
      id: 'examen',
      titulo: 'Examen final',
      asignaturaId: ramo.id,
      tipo: TipoEvaluacion.examen,
      fecha: DateTime(2026, 12, 11),
      hora: '09:00',
      creadaEn: hoy,
      actualizadaEn: hoy,
      ponderacion: 60,
    ),
  ];
  final datos = DatosNotasUsuario(
    asignaturas: [ramo],
    evaluaciones: evaluaciones,
    configuracion: ConfiguracionNotas.predeterminada,
    calificaciones: const {
      'control': CalificacionEvaluacion(evaluacionId: 'control', nota: 5.5),
    },
    objetivos: const {},
  );

  test(
    'usa las notas reales, las ponderaciones y la evaluación solicitada',
    () {
      String responder(String consulta) =>
          responderNotasLocales(consulta, datos, ingles: false, ahora: hoy);
      expect(
        responder('¿Cuál es mi promedio en MAT101?'),
        contains('promedio parcial 5,5'),
      );
      final ultima = responder('¿Qué nota saqué en mi última evaluación?');
      expect(ultima, contains('Control 1 (5,5)'));
      expect(ultima, isNot(contains('Examen final')));
      expect(
        responder('¿Qué nota saqué en el Examen final de Matemáticas?'),
        contains('Examen final (sin nota registrada)'),
      );
      expect(
        responder('¿Qué nota necesito en el examen para aprobar Matemáticas?'),
        contains('única evaluación pendiente 3,0'),
      );
      expect(
        responder(
          '¿Cuál sería mi promedio si me saco un 6,0 en el examen de Matemáticas?',
        ),
        contains('nota final simulada 5,8'),
      );
      expect(
        responder('¿Cuál es mi promedio en Química?'),
        isNot(contains('5,5')),
      );
    },
  );

  final horario = const AiScheduleContextBuilder().build(
    subjects: [ramo],
    periods: [],
    sessions: [],
    now: hoy,
  );
  final tarea = Tarea(
    id: 'tarea',
    titulo: 'Entrega',
    estado: EstadoTarea.pendiente,
    prioridad: PrioridadTarea.media,
    fechaEntrega: DateTime(2026, 12, 8),
    horaEntrega: '18:00',
    creadaEn: hoy,
    actualizadaEn: hoy,
  );
  AiLocalPlanResult resolver(String consulta, {PlanEstudioPropuesto? actual}) =>
      const AiLocalStudyPlan().resolver(
        consulta: consulta,
        ingles: false,
        editar: actual != null,
        asignaturas: [ramo],
        evaluaciones: evaluaciones,
        tareas: [tarea],
        horario: horario,
        ahora: hoy,
        conversacion: 'chat',
        actual: actual,
      );

  test('propone sesiones antes del examen y evita clases y entregas', () {
    final plan = resolver(
      'Hazme un plan de estudio para el Examen final de MAT101 del viernes con 2 sesiones a las 18:00',
    ).propuesta!;
    expect(plan.evaluacionId, 'examen');
    expect(plan.sesiones.map((item) => item.fecha.day), [9, 10]);
    expect(plan.sesiones.map((item) => item.horaInicio), ['18:00', '18:00']);
    expect(plan.revision, 1);

    final editado = resolver(
      'Mueve la sesión 2 a las 19:00 y deja esa sesión en 30 minutos',
      actual: plan,
    ).propuesta!;
    expect(editado.id, plan.id);
    expect(editado.revision, 2);
    expect(editado.sesiones.first.toJson(), plan.sesiones.first.toJson());
    expect(editado.sesiones.last.horaInicio, '19:00');
    expect(editado.sesiones.last.duracionMinutos, 30);
  });

  test('pide el ramo y rechaza horarios imposibles o cambios posteriores al examen', () {
    expect(
      AiLocalStudyPlan.esAclaracion(resolver('Crea un plan de estudio').texto),
      isTrue,
    );
    expect(
      resolver('Plan de estudio para MAT101 a las 29:00').propuesta,
      isNull,
    );
    expect(
      resolver('Plan de estudio para MAT101 para 2026-02-31').propuesta,
      isNull,
    );
    final plan = resolver('Plan de estudio de MAT101 para mi examen')
        .propuesta!;
    expect(
      resolver('Mueve la sesión 1 a 2026-12-12', actual: plan).propuesta,
      isNull,
    );
  });

  test(
    'el inicio y el fin del intervalo se respetan aun con bloques libres fuera',
    () {
      final plan = resolver(
        'Plan de estudio para MAT101 desde el 10 hasta el 10 de diciembre de 2026',
      ).propuesta!;
      expect(plan.sesiones.single.fecha, DateTime(2026, 12, 10));
      final invertido = resolver(
        'Plan de estudio para MAT101 desde el 11 hasta el 10 de diciembre de 2026',
      );
      expect(invertido.propuesta, isNull);
      expect(invertido.texto, contains('posterior al inicio'));
    },
  );
}
