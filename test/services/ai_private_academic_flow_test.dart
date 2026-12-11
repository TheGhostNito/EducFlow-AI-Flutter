import 'dart:convert';
import 'dart:io';

import 'package:eduflow_ai/models/ai_conversation.dart';
import 'package:eduflow_ai/models/plan_estudio.dart';
import 'package:eduflow_ai/services/ai_service.dart';
import 'package:eduflow_ai/services/ai_study_plan_message_codec.dart';
import 'package:eduflow_ai/services/gemini_autorizado.dart';
import 'package:eduflow_ai/services/plan_estudio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/firebase_auth_test_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const uid = 'estudiante-piloto-test';
  const fechaPasada = '2026-11-01';
  const timestamp = '${fechaPasada}T12:00:00Z';
  final examen = DateTime.now()
      .add(const Duration(days: 6))
      .toIso8601String()
      .split('T')
      .first;
  final tareas = <Map<String, dynamic>>[];
  final solicitudes = <String>[];
  var admitido = true;
  const ramoDefensa = 'Evaluación de Proyectos';
  final ahoraDefensa = DateTime(2026, 12, 10, 16);

  setUpAll(() async {
    await FirebaseAuthTestHost().initialize(initialUid: uid);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://supabase.example.test',
      publishableKey: 'public-test-key',
      accessToken: () async => 'firebase-jwt-simulado',
      httpClient: MockClient((request) async {
        final ruta = request.url.path;
        solicitudes.add(ruta);
        expect(request.url.host, 'supabase.example.test');
        http.Response json(Object? data) => http.Response(
          jsonEncode(data),
          200,
          request: request,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
        if (ruta.endsWith('/gemini_estudiante_actual')) {
          return json(admitido ? uid : null);
        }
        if (ruta.endsWith('/guardar_tarea')) {
          final payload = jsonDecode(request.body) as Map;
          expect(payload['p_operacion'], 'crear');
          final guardada = <String, dynamic>{
            ...Map<String, dynamic>.from(payload['p_tarea'] as Map),
            'id': 'tarea-${tareas.length + 1}',
            'creada_en': timestamp,
            'actualizada_en': timestamp,
          };
          tareas.add(guardada);
          return json(guardada);
        }
        expect(
          request.url.queryParameters[ruta.endsWith('/usuarios')
              ? 'uid'
              : 'usuario_uid'],
          'eq.$uid',
        );
        final filas = switch (ruta.split('/').last) {
          'asignaturas' => [
            {'id': 'mat', 'nombre': 'Matemáticas', 'sigla': 'MAT101'},
            {'id': 'proyectos', 'nombre': ramoDefensa, 'sigla': 'PRO101'},
          ],
          'evaluaciones' => [
            {
              'id': 'control-proyectos',
              'asignatura_id': 'proyectos',
              'titulo': ramoDefensa,
              'tipo': 'prueba',
              'fecha': '2026-12-12',
              'hora': '10:00',
              'creada_en': timestamp,
              'actualizada_en': timestamp,
            },
            {
              'id': 'examen-proyectos',
              'asignatura_id': 'proyectos',
              'titulo': 'Examen final',
              'tipo': 'examen',
              'fecha': '2026-12-16',
              'hora': '10:00',
              'creada_en': timestamp,
              'actualizada_en': timestamp,
            },
            {
              'id': 'control',
              'asignatura_id': 'mat',
              'titulo': 'Control 1',
              'tipo': 'control',
              'fecha': fechaPasada,
              'ponderacion': 40,
              'creada_en': timestamp,
              'actualizada_en': timestamp,
            },
            {
              'id': 'examen',
              'asignatura_id': 'mat',
              'titulo': 'Examen final',
              'tipo': 'examen',
              'fecha': examen,
              'hora': '10:00',
              'ponderacion': 60,
              'creada_en': timestamp,
              'actualizada_en': timestamp,
            },
          ],
          'notas_evaluaciones' => [
            {'evaluacion_id': 'control', 'nota': 5.5},
          ],
          'usuarios' => [
            {'nivel_educativo': 'superior'},
          ],
          'tareas' => tareas,
          'configuracion_notas' ||
          'objetivos_notas' ||
          'configuracion_calculo_asignaturas' ||
          'bloques_horario' ||
          'relaciones_asignaturas' => [],
          _ => throw StateError('Solicitud inesperada: $ruta'),
        };
        return json(filas);
      }),
    );
  });

  setUp(() {
    tareas.clear();
    solicitudes.clear();
    admitido = true;
    AiService.instance.iniciarNuevoChat();
    AiService.instance.iniciarConversacion(conversationId: 'chat-piloto');
  });

  test(
    'lee la nota real y rechaza la creación de tareas sin invocar Gemini',
    () async {
      final ai = AiService.instance;
      final respuesta = await ai.enviarMensaje(
        '¿Cuál es mi promedio de Matemáticas?',
        history: [],
      );
      expect(respuesta, contains('5,5'));
      final cantidad = solicitudes.length;
      expect(
        await ai.enviarMensaje('Créame una tarea para mañana', history: []),
        contains('aún no puede'),
      );
      expect(solicitudes, hasLength(cantidad));
      expect(tareas, isEmpty);
    },
  );

  test('admisión denegada corta las lecturas de notas y planes', () async {
    admitido = false;
    final ai = AiService.instance;
    for (final mensaje in [
      '¿Cuál es mi promedio?',
      'Hazme un plan de estudio para MAT101',
    ]) {
      expect(
        await ai.enviarMensaje(mensaje, history: []),
        contains('autorizados del piloto'),
      );
    }
    expect(
      solicitudes,
      List.filled(2, '/rest/v1/rpc/gemini_estudiante_actual'),
    );
  }, skip: !geminiChatPrivado || !geminiPiloto);

  test('propone, modifica una propuesta recuperada y escribe solo al confirmar', () async {
    final ai = AiService.instance;
    await ai.enviarMensaje(
      'Hazme un plan de estudio para el Examen final de MAT101 con 2 sesiones',
      history: [],
    );
    final plan = ai.tomarUltimaPropuestaPlanEstudio()!;
    expect(tareas, isEmpty);
    ai.iniciarNuevoChat();
    ai.iniciarConversacion(conversationId: 'chat-piloto');
    ai.restaurarPlanEstudio(plan);
    final respuesta = await ai.enviarMensaje(
      'Acortar el plan a 30 minutos',
      history: [],
    );
    expect(respuesta, contains('Guardar'));
    final revision = ai.tomarUltimaPropuestaPlanEstudio()!;
    expect(revision.id, plan.id);
    expect(revision.revision, 2);
    expect(revision.sesiones.map((sesion) => sesion.duracionMinutos), [30, 30]);
    expect(tareas, isEmpty);

    await PlanEstudioService.instance.guardar(revision);
    expect(tareas, hasLength(2));
    expect(tareas.every((tarea) => tarea['asignatura_id'] == 'mat'), isTrue);
    expect(
      tareas.map((tarea) => tarea['hora_entrega']),
      revision.sesiones.map((sesion) => sesion.horaInicio),
    );
    await PlanEstudioService.instance.guardar(revision);
    expect(tareas, hasLength(2));
  }, skip: !geminiChatPrivado || !geminiPiloto);
  test('las cuatro solicitudes de la defensa producen tarjetas entre el 11 y el 15', () async {
    await HttpOverrides.runZoned(
      () async {
        var now = ahoraDefensa;
        final ai = AiService.conRelojDePlanes(() => now);
        final history = <AiChatMessage>[];
        ai.iniciarConversacion(conversationId: 'defensa');
        Future<PlanEstudioPropuesto> solicitar(String texto) async {
          final respuesta = await ai.enviarMensaje(texto, history: history);
          final propuesta = ai.tomarUltimaPropuestaPlanEstudio();
          expect(propuesta, isNotNull, reason: '$texto → $respuesta');
          expect(propuesta!.asignaturaId, 'proyectos');
          expect(propuesta.evaluacionId, 'examen-proyectos');
          expect(propuesta.sesiones, hasLength(3));
          expect(
            propuesta.sesiones.every(
              (item) => item.fecha.day >= 11 && item.fecha.day <= 15,
            ),
            isTrue,
          );
          expect(
            propuesta.sesiones.every((item) => item.duracionMinutos == 45),
            isTrue,
          );
          history.addAll([
            AiChatMessage(
              id: '${history.length}',
              role: AiChatRole.user,
              text: texto,
              createdAt: now,
            ),
            AiChatMessage(
              id: '${history.length + 1}',
              role: AiChatRole.assistant,
              text: respuesta,
              createdAt: now,
            ),
          ]);
          return propuesta;
        }

        final inicial = await solicitar(
          'Me puedes hacer un plan de estudio para evaluación de proyectos desde mañana hasta el día antes del examen?',
        );
        final guardado = AiStudyPlanMessageCodec.encodeProposal(
          history.last.text,
          inicial,
        );
        ai.iniciarNuevoChat();
        ai.iniciarConversacion(conversationId: 'defensa', history: history);
        ai.restaurarPlanEstudio(
          AiStudyPlanMessageCodec.decode(guardado).proposal,
        );
        now = DateTime(2026, 12, 11, 8);
        final confirmado = await solicitar('Mi examen es el 16 de diciembre.');
        expect(confirmado.id, inicial.id);
        expect(
          confirmado.sesiones.first.fecha.day,
          11,
          reason: 'Mañana se ancla al mensaje original.',
        );
        await solicitar(
          'Hazme un plan de estudio para Evaluación de Proyectos desde el 11 hasta el 15 de diciembre de 2026.',
        );
        final ultimo = await solicitar(
          'Hazme un plan de estudio para Evaluación de Proyectos desde el 2026-12-11 hasta el 2026-12-15, con sesiones de 45 minutos.',
        );

        expect(tareas, isEmpty);
        await ai.enviarMensaje(
          'Mueve la sesión 2 a las 19:00',
          history: history,
        );
        final editado = ai.tomarUltimaPropuestaPlanEstudio()!;
        expect(editado.id, ultimo.id);
        expect(editado.sesiones[1].horaInicio, '19:00');
        expect(tareas, isEmpty);
        await PlanEstudioService.instance.guardar(editado);
        await PlanEstudioService.instance.guardar(editado);
        expect(tareas, hasLength(editado.sesiones.length));
      },
      createHttpClient: (_) =>
          throw StateError('La prueba no admite tráfico HTTP real.'),
    );
  }, skip: !geminiChatPrivado || !geminiPiloto);

  test('retoma la aclaración de fecha que dejó la b17', () async {
    final ai = AiService.conRelojDePlanes(() => ahoraDefensa);
    ai.iniciarConversacion(
      conversationId: 'historial-b17',
      history: [
        AiChatMessage(
          id: '1',
          role: AiChatRole.user,
          createdAt: ahoraDefensa,
          text: 'Me puedes hacer un plan de estudio para evaluación de proyectos desde mañana hasta el día antes del examen?',
        ),
        AiChatMessage(
          id: '2',
          role: AiChatRole.assistant,
          createdAt: ahoraDefensa,
          text: '¿Para qué fecha quieres preparar el plan? Indica una fecha en formato AAAA-MM-DD o una evaluación registrada.',
        ),
      ],
    );
    final respuesta = await ai.enviarMensaje(
      'Mi examen es el 16 de diciembre.',
      history: [],
    );
    expect(respuesta, contains('Guardar'));
    final plan = ai.tomarUltimaPropuestaPlanEstudio()!;
    expect(plan.evaluacionId, 'examen-proyectos');
    expect(plan.sesiones.first.fecha, DateTime(2026, 12, 11));
    expect(tareas, isEmpty);
  }, skip: !geminiChatPrivado || !geminiPiloto);
}
