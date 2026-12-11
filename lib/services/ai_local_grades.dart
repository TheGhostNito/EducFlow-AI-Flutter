import '../models/asignatura.dart';
import '../models/evaluacion.dart';
import '../models/nota.dart';
import 'ai_academic_query_scope.dart';
import 'calculo_notas_service.dart';
import 'notas_service.dart';

ResultadoCalculoNotas calcularNotasAcademicas(
  DatosNotasUsuario datos,
  Asignatura asignatura, {
  Map<String, double> hipoteticas = const {},
  double? notaObjetivo,
  double? notaPresentacionHipotetica,
  double? notaExamenHipotetica,
  double? objetivoPresentacion,
}) => const CalculoNotasService().calcular(
  evaluaciones: datos.evaluaciones
      .where((evaluacion) => evaluacion.asignaturaId == asignatura.id)
      .map(
        (evaluacion) => EntradaCalculoNota(
          id: evaluacion.id,
          nombre: evaluacion.titulo,
          ponderacion: evaluacion.ponderacion,
          notaReal: datos.calificaciones[evaluacion.id]?.nota,
          notaHipotetica: hipoteticas[evaluacion.id],
        ),
      )
      .toList(),
  configuracion: datos.configuracion,
  objetivo:
      notaObjetivo ??
      datos.objetivos[asignatura.id]?.notaObjetivo ??
      datos.configuracion.notaAprobacion,
  configuracionAsignatura:
      datos.configuracionesCalculo[asignatura.id] ??
      ConfiguracionCalculoAsignatura.directa(asignatura.id),
  notaPresentacionHipotetica: notaPresentacionHipotetica,
  notaExamenHipotetica: notaExamenHipotetica,
  objetivoPresentacion: objetivoPresentacion,
);

String responderNotasLocales(
  String consulta,
  DatosNotasUsuario datos, {
  required bool ingles,
  DateTime? ahora,
}) {
  String tr(String es, String en) => ingles ? en : es;
  final decimales = datos.configuracion.decimales.clamp(0, 3);
  String numero(double valor) {
    final visible = const CalculoNotasService()
        .redondear(valor, datos.configuracion)
        .toStringAsFixed(decimales);
    return ingles ? visible : visible.replaceAll('.', ',');
  }

  if (datos.asignaturas.isEmpty) {
    return tr('No hay asignaturas registradas.', 'No subjects are registered.');
  }

  final texto = normalizeAcademicQuery(consulta);
  final seleccion = academicSubjectsMentioned(consulta, datos.asignaturas);
  final textoEvaluacion = RegExp(
    r'\b(evaluacion(?:es)?|examen(?:es)?|control(?:es)?|pruebas?|certamen(?:es)?|assessments?|exams?|tests?|quiz)\b',
  ).hasMatch(texto);
  final coincideTitulo = datos.evaluaciones.where((item) {
    final titulo = normalizeAcademicQuery(item.titulo);
    return titulo.isNotEmpty && containsAcademicPhrase(texto, titulo);
  }).toList();
  final promedio = RegExp(r'\b(promedios?|averages?|gpa|como voy)\b')
      .hasMatch(texto);
  final objetivo = RegExp(
    r'\b(necesito|necesaria|necesario|aprobar|pasar|need|pass)\b',
  ).hasMatch(texto);
  final objetivoIndicado = RegExp(
    r'\b(?:aprobar con|pasar con|llegar a|alcanzar|terminar con|pass with|reach)\s+(?:un[ao]?\s+|a\s+)?(\d+(?:[.,]\d+)?)\b',
    caseSensitive: false,
  ).firstMatch(consulta);
  final pideAprobacion = RegExp(r'\b(aprobar|pasar|pass)\b').hasMatch(texto);
  final notaObjetivo = objetivoIndicado == null
      ? (pideAprobacion ? datos.configuracion.notaAprobacion : null)
      : double.tryParse(objetivoIndicado[1]!.replaceAll(',', '.'));
  if (notaObjetivo != null &&
      (notaObjetivo < datos.configuracion.notaMinima ||
          notaObjetivo > datos.configuracion.notaMaxima)) {
    return tr(
      'Indica un objetivo dentro de tu escala de notas.',
      'Enter a target within your grading scale.',
    );
  }
  final escenarios = RegExp(
    r'\b(?:si (?:me )?(?:saco|obtengo)|if i (?:get|score))\s+(?:un[ao]?\s+|a\s+)?(\d+(?:[.,]\d+)?)\b',
    caseSensitive: false,
  ).firstMatch(consulta);
  final hipotetico =
      escenarios != null ||
      RegExp(
        r'\b(si (?:me |yo )?(?:saco|obtengo|tuviera)|if i|hipotetic[oa]|hypothetical)\b',
      ).hasMatch(texto);
  final pideAsignatura = RegExp(
    r'\b(?:de|en|in|for)\s+(?!(?:(?:la|las|el|los|the|ultim[ao]|last)\s+)*(?:evaluacion(?:es)?|examen(?:es)?|control(?:es)?|pruebas?|certamen(?:es)?|assessments?|exams?|tests?|quiz)\b)(?!(?:hoy|ayer|manana|mi|mis|todas?|todos?|general|my|all|today|yesterday|tomorrow)\b)\w+',
  ).hasMatch(texto);
  if (seleccion.isEmpty && coincideTitulo.isEmpty && pideAsignatura) {
    return tr(
      'Indica el nombre o la sigla de una asignatura registrada.',
      'Enter the name or code of a registered subject.',
    );
  }

  final ids = coincideTitulo.map((item) => item.asignaturaId).toSet();
  final asignaturas = seleccion.isNotEmpty
      ? seleccion
      : ids.isNotEmpty
      ? datos.asignaturas.where((item) => ids.contains(item.id))
      : datos.asignaturas;
  final porTipo = RegExp(r'\b(examen(?:es)?|exams?)\b').hasMatch(texto)
      ? TipoEvaluacion.examen
      : RegExp(r'\b(control(?:es)?)\b').hasMatch(texto)
      ? TipoEvaluacion.control
      : RegExp(r'\b(pruebas?|tests?|certamen(?:es)?)\b').hasMatch(texto)
      ? TipoEvaluacion.prueba
      : null;
  var evaluaciones = datos.evaluaciones
      .where(
        (item) =>
            asignaturas.any(
              (asignatura) => asignatura.id == item.asignaturaId,
            ) &&
            (coincideTitulo.isNotEmpty
                ? coincideTitulo.contains(item)
                : porTipo == null || item.tipo == porTipo),
      )
      .toList();
  if (!objetivo && !hipotetico) {
    final hoy = ahora ?? DateTime.now();
    final dia = DateTime(hoy.year, hoy.month, hoy.day);
    final fecha = AiDateScope.parse(consulta, hoy);
    if (const {
      AiDateScopeKind.today,
      AiDateScopeKind.tomorrow,
      AiDateScopeKind.thisWeek,
      AiDateScopeKind.nextWeek,
      AiDateScopeKind.exactDate,
      AiDateScopeKind.weekday,
    }.contains(fecha.kind)) {
      evaluaciones = evaluaciones
          .where((item) => fecha.matches(item.fecha, item.hora))
          .toList();
    }
    if (RegExp(r'\b(ultim[ao]|last|latest)\b').hasMatch(texto)) {
      evaluaciones =
          evaluaciones
              .where(
                (item) =>
                    !item.fecha.isAfter(dia) &&
                    (textoEvaluacion ||
                        datos.calificaciones.containsKey(item.id)),
              )
              .toList()
            ..sort((a, b) {
              final fecha = b.fecha.compareTo(a.fecha);
              return fecha != 0
                  ? fecha
                  : (b.hora ?? '').compareTo(a.hora ?? '');
            });
      evaluaciones = evaluaciones.take(1).toList();
    }
  }
  final notaSimulada = escenarios == null
      ? null
      : double.tryParse(escenarios[1]!.replaceAll(',', '.'));
  if (hipotetico &&
      (notaSimulada == null ||
          notaSimulada < datos.configuracion.notaMinima ||
          notaSimulada > datos.configuracion.notaMaxima ||
          evaluaciones.length != 1 ||
          datos.calificaciones.containsKey(evaluaciones.single.id) ||
          (!textoEvaluacion && coincideTitulo.isEmpty))) {
    return tr(
      'Para simular, indica una evaluación pendiente y una nota dentro de tu escala.',
      'To simulate a grade, specify a pending assessment and a grade within your scale.',
    );
  }

  final lineas = <String>[];
  for (final asignatura in asignaturas) {
    final notas = evaluaciones.where(
      (item) => item.asignaturaId == asignatura.id,
    );
    final resultado = calcularNotasAcademicas(
      datos,
      asignatura,
      notaObjetivo: notaObjetivo,
      hipoteticas: notaSimulada == null
          ? const {}
          : {evaluaciones.single.id: notaSimulada},
    );
    final parcial = resultado.promedioParcial;
    final finalProyectado = resultado.resultadoFinalProyectado;
    final valores = <String>[];
    if (hipotetico && finalProyectado != null) {
      valores.add(
        tr(
          'nota final simulada ${numero(finalProyectado)}',
          'simulated final grade ${numero(finalProyectado)}',
        ),
      );
    } else if (promedio || (!textoEvaluacion && !objetivo) || hipotetico) {
      if (resultado.estaFinalizada && finalProyectado != null) {
        valores.add(
          tr(
            'nota final ${numero(finalProyectado)}',
            'final grade ${numero(finalProyectado)}',
          ),
        );
      } else if (parcial != null) {
        valores.add(
          hipotetico
              ? tr(
                  'promedio parcial simulado ${numero(parcial)}',
                  'simulated partial average ${numero(parcial)}',
                )
              : tr(
                  'promedio parcial ${numero(parcial)}',
                  'partial average ${numero(parcial)}',
                ),
        );
      } else {
        valores.add(
          tr(
            'faltan notas o ponderaciones para calcular el promedio',
            'more grades or weights are needed to calculate the average',
          ),
        );
      }
    }
    if (objetivo && !hipotetico) {
      final examen = porTipo == TipoEvaluacion.examen
          ? resultado.notaNecesariaExamen
          : null;
      final unica = resultado.notaNecesariaUnica;
      final restante = resultado.promedioNecesarioRestante;
      if (resultado.estadoObjetivo == EstadoObjetivoNota.imposible) {
        valores.add(
          tr(
            'el objetivo no es alcanzable con las ponderaciones y la escala actuales',
            'the target is out of reach with the current weights and grading scale',
          ),
        );
      } else if (resultado.estadoObjetivo == EstadoObjetivoNota.asegurado) {
        valores.add(
          tr('el objetivo ya está asegurado', 'the target is already secured'),
        );
      } else if (examen != null) {
        valores.add(
          tr(
            'nota necesaria en el examen ${numero(examen)}',
            'exam grade needed ${numero(examen)}',
          ),
        );
      } else if (unica != null &&
          (porTipo == null ||
              notas
                      .where(
                        (item) => !datos.calificaciones.containsKey(item.id),
                      )
                      .length ==
                  1)) {
        valores.add(
          tr(
            'nota necesaria en la única evaluación pendiente ${numero(unica)}',
            'grade needed on the sole remaining assessment ${numero(unica)}',
          ),
        );
      } else if (restante != null) {
        valores.add(
          tr(
            'promedio necesario en el peso restante ${numero(restante)}',
            'average needed across the remaining weight ${numero(restante)}',
          ),
        );
      } else {
        valores.add(
          tr(
            'no hay una nota necesaria calculable con la configuración actual',
            'a required grade cannot be calculated from the current setup',
          ),
        );
      }
    }
    if (!objetivo && !hipotetico && (!promedio || textoEvaluacion)) {
      for (final item in notas) {
        final nota = datos.calificaciones[item.id]?.nota;
        if (nota != null) {
          valores.add('${item.titulo} (${numero(nota)})');
        } else if (textoEvaluacion || coincideTitulo.contains(item)) {
          valores.add(
            tr(
              '${item.titulo} (sin nota registrada)',
              '${item.titulo} (no grade recorded)',
            ),
          );
        }
      }
      if (valores.isEmpty) {
        valores.add(
          tr(
            'no encontré notas registradas para esta consulta',
            'I found no recorded grades for this query',
          ),
        );
      }
    }
    lineas.add('- **${asignatura.nombre}** — ${valores.join('; ')}.');
  }
  return lineas.join('\n');
}
