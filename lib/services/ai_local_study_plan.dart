import '../models/asignatura.dart';
import '../models/evaluacion.dart';
import '../models/plan_estudio.dart';
import '../models/sesion_clase.dart';
import '../models/tarea.dart';
import 'ai_academic_query_scope.dart';
import 'ai_study_plan_dates.dart';
import 'plan_estudio_proposal_builder.dart';

typedef AiLocalPlanResult = ({String texto, PlanEstudioPropuesto? propuesta});

class AiLocalStudyPlan {
  const AiLocalStudyPlan();

  static const _asignatura =
      '¿Para qué asignatura quieres preparar el plan? Indica su nombre o sigla.';
  static const _subject =
      'Which subject is the plan for? Enter its name or code.';
  static const _fecha =
      '¿Para qué fecha quieres preparar el plan? Indica una fecha en formato AAAA-MM-DD o una evaluación registrada.';
  static const _date =
      'When should the plan end? Enter a date in YYYY-MM-DD format or a registered assessment.';
  static const _propuesta =
      'Revisa las sesiones propuestas y selecciona Guardar para añadirlas al Calendario.';
  static const _proposal =
      'Review the proposed sessions and select Save to add them to Calendar.';

  static bool esAclaracion(String texto) =>
      const {_asignatura, _subject, _fecha, _date}.contains(texto);

  static bool esRespuestaPropuesta(String texto) =>
      const {_propuesta, _proposal}.contains(texto);

  static bool esEdicion(String consulta) => RegExp(
    r'\b(?:modific\w*|ajust\w*|cambia\w*|mueve|mover|reprogram\w*|acorta\w*|alarga\w*|reduce|deja|dejalo|dejalas|dejala|ponlas|pasa|pasala|modify|adjust|change|move|reschedule|shorten|extend|make)\b',
  ).hasMatch(normalizeAcademicQuery(consulta));

  static bool refiereAlPlan(String consulta, {required bool conPlan}) {
    final texto = normalizeAcademicQuery(consulta);
    return RegExp(r'\b(?:plan|sesion(?:es)?|sessions?)\b').hasMatch(texto) ||
        (conPlan &&
            RegExp(
              r'\b(?:primera|segunda|tercera|first|second|third|minutos?|minutes?|mins?)\b',
            ).hasMatch(texto));
  }

  AiLocalPlanResult resolver({
    required String consulta,
    required bool ingles,
    required bool editar,
    required List<Asignatura> asignaturas,
    required List<Evaluacion> evaluaciones,
    required List<Tarea> tareas,
    required Map<String, Object?> horario,
    required DateTime ahora,
    required String conversacion,
    PlanEstudioPropuesto? actual,
    DateTime? fechaSolicitud,
    List<String> aclaraciones = const [],
  }) {
    AiLocalPlanResult aclarar(String es, String en) =>
        (texto: ingles ? en : es, propuesta: null);

    final texto = normalizeAcademicQuery(consulta);
    final sugeridas = aclaraciones.reversed
        .map((turno) => academicSubjectsMentioned(turno, asignaturas))
        .where((ramos) => ramos.isNotEmpty)
        .firstOrNull;
    final identificadas = editar
        ? asignaturas.where((item) => item.id == actual?.asignaturaId).toList()
        : sugeridas ?? academicSubjectsMentioned(consulta, asignaturas);
    if (identificadas.length != 1) {
      return aclarar(_asignatura, _subject);
    }
    final ramo = identificadas.single;
    final hoy = DateTime(ahora.year, ahora.month, ahora.day);
    final hora = _leerHora(consulta);
    if (hora != null && SesionClase.horaEnMinutos(hora) == null) {
      return aclarar(
        'Indica una hora válida en formato HH:mm.',
        'Enter a valid time in HH:mm format.',
      );
    }
    final duracionTexto = RegExp(r'\b(\d{1,3})\s*(?:minutos?|minutes?|mins?)\b')
        .firstMatch(texto);
    final duracion = duracionTexto == null
        ? null
        : int.parse(duracionTexto[1]!);
    if (duracion != null && (duracion < 15 || duracion > 240)) {
      return aclarar(
        'Indica una duración entre 15 y 240 minutos.',
        'Enter a duration between 15 and 240 minutes.',
      );
    }
    final cantidadTexto = RegExp(r'\b(\d{1,2})\s+(?:sesiones|sessions)\b')
        .firstMatch(texto);
    final cantidad = cantidadTexto == null
        ? null
        : int.parse(cantidadTexto[1]!);
    final AiStudyPlanDates fechas;
    try {
      fechas = AiStudyPlanDates.interpretar(
        consulta,
        fechaSolicitud ?? ahora,
        aclaraciones: aclaraciones,
      );
    } on FormatException {
      return aclarar(_fecha, _date);
    }
    final Map<String, Object?> argumentos;
    if (editar && actual != null) {
      final cambio = _editar(actual, texto, fechas.fin, hora, duracion);
      if (cambio == null) {
        return aclarar(
          'Indica qué sesión quieres cambiar y la nueva fecha, hora o duración. Por ejemplo, «mueve la sesión 2 a las 19:00» o «deja todas las sesiones en 30 minutos».',
          'Specify the session and the new date, time, or duration. For example, “move session 2 to 19:00” or “make all sessions 30 minutes”.',
        );
      }
      argumentos = {...actual.toJson(), 'sesiones': cambio};
    } else {
      final inicioPedido = fechas.inicio ?? hoy;
      final primerDia = inicioPedido.isBefore(hoy) ? hoy : inicioPedido;
      final fin = fechas.fin;
      if (fin != null && fin.isBefore(inicioPedido)) {
        return aclarar(
          'El último día debe ser igual o posterior al inicio del plan.',
          'The last day must be on or after the start of the plan.',
        );
      }
      final proximas =
          evaluaciones
              .where(
                (item) =>
                    item.asignaturaId == ramo.id &&
                    !_inicio(item.fecha, item.hora ?? '00:00').isBefore(ahora),
              )
              .toList()
            ..sort(
              (a, b) => _inicio(
                a.fecha,
                a.hora ?? '00:00',
              ).compareTo(_inicio(b.fecha, b.hora ?? '00:00')),
            );
      final tipo =
          fechas.fechaExamen != null ||
              fechas.terminaEnExamen ||
              RegExp(r'\b(examen(?:es)?|exams?)\b').hasMatch(texto)
          ? TipoEvaluacion.examen
          : RegExp(r'\b(control(?:es)?)\b').hasMatch(texto)
          ? TipoEvaluacion.control
          : RegExp(r'\b(pruebas?|tests?)\b').hasMatch(texto)
          ? TipoEvaluacion.prueba
          : null;
      final porTipo = proximas.where(
        (item) =>
            !item.fecha.isBefore(primerDia) &&
            (tipo == null ||
                item.tipo == tipo ||
                (tipo == TipoEvaluacion.examen &&
                    RegExp(r'\b(examen|exam)\b')
                        .hasMatch(normalizeAcademicQuery(item.titulo)))),
      );
      final nombradas = porTipo.where((item) {
        final nombre = normalizeAcademicQuery(item.titulo);
        return nombre.isNotEmpty &&
            nombre != normalizeAcademicQuery(ramo.nombre) &&
            containsAcademicPhrase(texto, nombre);
      }).toList();
      final candidatas = nombradas.isNotEmpty && fechas.fechaExamen == null
          ? nombradas
          : porTipo;
      final evaluacion = fechas.fechaExamen != null
          ? candidatas
                .where((item) => item.fecha == fechas.fechaExamen)
                .firstOrNull
          : fin == null || nombradas.length == 1
          ? candidatas.firstOrNull
          : candidatas
                .where(
                  (item) =>
                      item.fecha == fin ||
                      (item.fecha == _diaOffset(fin, 1) &&
                          (tipo != null || item.tipo == TipoEvaluacion.examen)),
                )
                .firstOrNull;
      final fechaObjetivo = fin == null
          ? null
          : _diaOffset(fin, fechas.excluyeUltimoDia ? 0 : 1);
      final diaExamen = evaluacion?.fecha ?? fechas.fechaExamen;
      final fechaEvaluacion = diaExamen == null
          ? null
          : _inicio(
              diaExamen,
              fechas.terminaEnExamen && fechas.excluyeUltimoDia
                  ? '00:00'
                  : evaluacion?.hora ?? '00:00',
            );
      final limite =
          fechaEvaluacion != null &&
              (fechaObjetivo == null || fechaEvaluacion.isBefore(fechaObjetivo))
          ? fechaEvaluacion
          : fechaObjetivo;
      if (limite == null) return aclarar(_fecha, _date);
      final ultimoDia = _diaOffset(hoy, 60);
      if (!limite.isAfter(ahora) || limite.isAfter(_diaOffset(ultimoDia, 1))) {
        return aclarar(
          'Indica una fecha futura dentro de los próximos 60 días.',
          'Enter a future date within the next 60 days.',
        );
      }
      if (cantidad != null && (cantidad < 1 || cantidad > 20)) {
        return aclarar(
          'Indica entre 1 y 20 sesiones.',
          'Enter between 1 and 20 sessions.',
        );
      }
      final minutos = duracion ?? 45;
      final sesiones = <Map<String, Object?>>[];
      final total = cantidad ?? 3;
      final horas = hora == null
          ? ['18:00', '19:00', '17:00', '10:00']
          : [hora];
      for (
        var dia = primerDia;
        dia.isBefore(limite) && sesiones.length < total;
        dia = _diaOffset(dia, 1)
      ) {
        for (final inicio in horas) {
          final fechaHora = _inicio(dia, inicio);
          if (fechaHora.isBefore(ahora) ||
              fechaHora.add(Duration(minutes: minutos)).day != dia.day ||
              fechaHora.add(Duration(minutes: minutos)).isAfter(limite) ||
              !_disponible(fechaHora, minutos, horario, evaluaciones, tareas)) {
            continue;
          }
          final numero = sesiones.length + 1;
          sesiones.add({
            'titulo': ingles
                ? 'Study session $numero'
                : 'Sesión de estudio $numero',
            'actividad': _actividad(numero, total, ingles),
            'fecha': fechaPlanEstudioSql(dia),
            'horaInicio': inicio,
            'duracionMinutos': minutos,
          });
          break;
        }
      }
      if (sesiones.isEmpty ||
          (cantidad != null && sesiones.length != cantidad)) {
        return aclarar(
          'No encontré suficientes bloques libres antes de la fecha objetivo. Prueba otra hora, duración o fecha.',
          'I could not find enough free slots before the target date. Try another time, duration, or date.',
        );
      }
      argumentos = {
        'titulo': ingles
            ? 'Study plan for ${ramo.nombre}'
            : 'Plan de estudio de ${ramo.nombre}',
        'objetivo':
            evaluacion?.titulo ??
            (ingles ? 'Review ${ramo.nombre}' : 'Repasar ${ramo.nombre}'),
        'asignaturaId': ramo.id,
        'evaluacionId': evaluacion?.id,
        'sesiones': sesiones,
      };
    }

    try {
      final propuesta = const PlanEstudioProposalBuilder().build(
        arguments: argumentos,
        asignaturas: identificadas,
        conversationId: conversacion,
        now: ahora,
        current: actual,
      );
      final objetivo = evaluaciones
          .where((item) => item.id == propuesta.evaluacionId)
          .firstOrNull;
      if (editar &&
          propuesta.sesiones.any(
            (item) =>
                item.inicio.isBefore(ahora) ||
                !item.inicio.isBefore(_diaOffset(hoy, 61)) ||
                (objetivo != null &&
                    item.fin.isAfter(
                      _inicio(objetivo.fecha, objetivo.hora ?? '00:00'),
                    )) ||
                (item.fin.day != item.inicio.day) ||
                !_disponible(
                  item.inicio,
                  item.duracionMinutos,
                  horario,
                  evaluaciones,
                  tareas,
                ),
          )) {
        return aclarar(
          'El cambio deja una sesión en el pasado, fuera del día o en conflicto con el calendario. Elige otro bloque.',
          'The change leaves a session in the past, outside the day, or in conflict with the calendar. Choose another slot.',
        );
      }
      return (texto: ingles ? _proposal : _propuesta, propuesta: propuesta);
    } on FormatException catch (error) {
      return aclarar(
        'No pude preparar esa propuesta. ${error.message}',
        'I could not prepare that proposal. Check the dates, times, and session overlaps.',
      );
    }
  }

  static List<Map<String, Object?>>? _editar(
    PlanEstudioPropuesto plan,
    String texto,
    DateTime? fecha,
    String? hora,
    int? duracion,
  ) {
    if (fecha == null && hora == null && duracion == null) return null;
    final numero = RegExp(r'\b(?:sesion|session)\s+(\d{1,2})\b')
        .firstMatch(texto);
    final ordinal = RegExp(
      r'\b(?:primera|segunda|tercera|first|second|third)\s+(?:sesion|session)\b',
    ).firstMatch(texto);
    final indice = numero != null
        ? int.parse(numero[1]!) - 1
        : switch (ordinal?[0]?.split(' ').first) {
            'primera' || 'first' => 0,
            'segunda' || 'second' => 1,
            'tercera' || 'third' => 2,
            _ => null,
          };
    if (indice != null && (indice < 0 || indice >= plan.sesiones.length)) {
      return null;
    }
    if (indice == null &&
        plan.sesiones.length > 1 &&
        ((fecha != null || hora != null) ||
            RegExp(r'\b(?:sesion|session)\b').hasMatch(texto)) &&
        !RegExp(r'\b(todas|todos|all|cada|each)\b').hasMatch(texto)) {
      return null;
    }
    return [
      for (final (i, sesion) in plan.sesiones.indexed)
        {
          ...sesion.toJson(),
          if (indice == null || indice == i) ...{
            'fecha': ?(fecha == null ? null : fechaPlanEstudioSql(fecha)),
            'horaInicio': ?hora,
            'duracionMinutos': ?duracion,
          },
        },
    ];
  }

  static String? _leerHora(String consulta) {
    final valor = RegExp(
      r'\b(\d{1,2}:\d{2})\b|\b(?:a las|at)\s+(\d{1,2})\b',
      caseSensitive: false,
    ).firstMatch(consulta);
    if (valor == null) return null;
    final hora = valor[1] ?? '${valor[2]}:00';
    return hora.padLeft(5, '0');
  }

  static bool _disponible(
    DateTime inicio,
    int minutos,
    Map<String, Object?> horario,
    List<Evaluacion> evaluaciones,
    List<Tarea> tareas,
  ) {
    final fin = inicio.add(Duration(minutes: minutos));
    final fecha = fechaPlanEstudioSql(inicio);
    final dia = inicio.weekday <= 6
        ? DiaSemana.values[inicio.weekday - 1].valorFirestore
        : '';
    bool cruza(String? desde, String? hasta) =>
        desde != null &&
        hasta != null &&
        _inicio(inicio, desde).isBefore(fin) &&
        _inicio(inicio, hasta).isAfter(inicio);
    final semanales = (horario['clasesSemanales'] as List).cast<Map>();
    final fechadas = (horario['sesionesConFechaProximos60Dias'] as List)
        .cast<Map>();
    if (semanales.any(
          (item) =>
              item['dia'] == dia &&
              (item['fechaInicioPeriodo'] == null ||
                  fecha.compareTo(item['fechaInicioPeriodo'] as String) >= 0) &&
              (item['fechaFinPeriodo'] == null ||
                  fecha.compareTo(item['fechaFinPeriodo'] as String) <= 0) &&
              cruza(item['horaInicio'] as String?, item['horaFin'] as String?),
        ) ||
        fechadas.any(
          (item) =>
              item['fecha'] == fecha &&
              cruza(item['horaInicio'] as String?, item['horaFin'] as String?),
        )) {
      return false;
    }

    bool contiene(DateTime? dia, String? hora, {int duracion = 1}) {
      if (dia == null || hora == null || fechaPlanEstudioSql(dia) != fecha) {
        return false;
      }
      final punto = _inicio(dia, hora);
      return punto.isBefore(fin) &&
          punto.add(Duration(minutes: duracion)).isAfter(inicio);
    }

    return !evaluaciones.any((item) => contiene(item.fecha, item.hora)) &&
        !tareas.any((item) {
          final descripcion = item.descripcion ?? '';
          final duracion = descripcion.contains('[EDUFLOW_PLAN_ESTUDIO:')
              ? int.tryParse(
                  RegExp(
                        r'^Duración: (\d+) minutos$',
                        multiLine: true,
                      ).firstMatch(descripcion)?[1] ??
                      '',
                )
              : null;
          return item.pendiente &&
              contiene(
                item.fechaEntrega,
                item.horaEntrega,
                duracion: duracion ?? 1,
              );
        });
  }

  static DateTime _inicio(DateTime dia, String hora) {
    final minutos =
        SesionClase.horaEnMinutos(hora) ??
        (throw const FormatException(
          'La hora debe estar entre 00:00 y 23:59.',
        ));
    return DateTime(dia.year, dia.month, dia.day, minutos ~/ 60, minutos % 60);
  }

  static DateTime _diaOffset(DateTime dia, int dias) =>
      DateTime(dia.year, dia.month, dia.day + dias);

  static String _actividad(int numero, int total, bool ingles) {
    if (numero == total) {
      return ingles
          ? 'Complete a short practice test and review your mistakes.'
          : 'Resuelve una práctica breve y revisa tus errores.';
    }
    return numero == 1
        ? ingles
              ? 'Review your notes and identify the topics that need more practice.'
              : 'Revisa tus apuntes e identifica los temas que requieren más práctica.'
        : ingles
        ? 'Work through practice problems and review difficult concepts.'
        : 'Resuelve ejercicios y repasa los conceptos que te costaron más.';
  }
}
