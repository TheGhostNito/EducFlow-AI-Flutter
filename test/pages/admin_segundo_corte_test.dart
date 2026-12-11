import 'dart:async';

import 'package:eduflow_ai/core/auth/auth_gate.dart';
import 'package:eduflow_ai/core/auth/session_controller.dart';
import 'package:eduflow_ai/models/contexto_administrativo.dart';
import 'package:eduflow_ai/pages/admin/modulo_administrativo_view.dart';
import 'package:eduflow_ai/pages/admin/panel_administrativo.dart';
import 'package:eduflow_ai/pages/admin/selector_periodo_auditoria.dart';
import 'package:eduflow_ai/pages/ayuda/centro_ayuda_page.dart';
import 'package:eduflow_ai/pages/ayuda/conversacion_reporte_ayuda.dart';
import 'package:eduflow_ai/pages/ayuda/detalle_reporte_ayuda.dart';
import 'package:eduflow_ai/services/repositorio_contexto_administrativo.dart';
import 'package:eduflow_ai/services/repositorio_panel_administrativo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '00000000-0000-4000-8000-000000000012';
const _reporte = {
  'id': _id,
  'numero': 123,
  'titulo': 'Acceso a mis clases',
  'categoria': 'cuenta_acceso',
  'descripcion': 'Necesito ayuda para ver mis clases.',
  'estado': 'en_revision',
};

class _Contextos implements RepositorioContextoAdministrativo {
  const _Contextos(this.respuesta);
  final DatosRpc respuesta;

  @override
  Future<ContextoAdministrativo> obtener(String uid) async =>
      ContextoAdministrativo.desdeRpc(respuesta, uid: uid);
}

void main() {
  testWidgets(
    'Solicitar respuesta alinea su icono y permite cancelar sin borrar el borrador',
    (tester) async {
      final envios = <DatosRpc>[];
      final repo = PanelAdministrativoRpc(
        (rpc, argumentos) async => switch (rpc) {
          'admin_ayuda_obtener_reporte' => {
            'reporte': _reporte,
            'conversacion': {'mensajes': []},
          },
          'ayuda_estado_escritura' => {'interlocutor': false},
          'admin_ayuda_enviar_mensaje' => {
            'exito': true,
            'mensaje_id': (envios..add(argumentos)).last['p_mensaje_id'],
          },
          _ => throw StateError(rpc),
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ConversacionReporteAyuda(
            id: _id,
            repositorio: repo,
            soporte: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> activar() async {
        await tester.tap(find.byTooltip('Opciones de conversación'));
        await tester.pumpAndSettle();
        final opcion = find.text('Solicitar respuesta');
        expect(
          tester.getTopLeft(opcion).dx,
          tester.getTopLeft(find.text('Comunicar solución')).dx,
        );
        expect(find.byIcon(Icons.mark_chat_unread_outlined), findsOneWidget);
        await tester.tap(opcion);
        await tester.pumpAndSettle();
        expect(
          find.text('El próximo mensaje solicitará una respuesta.'),
          findsOneWidget,
        );
      }

      await activar();
      await tester.enterText(
        find.byType(TextField),
        'Borrador que se conserva',
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(
        find.text('El próximo mensaje solicitará una respuesta.'),
        findsNothing,
      );
      expect(find.text('Borrador que se conserva'), findsOneWidget);
      await tester.tap(find.byTooltip('Enviar mensaje'));
      await tester.pumpAndSettle();
      expect(envios.single['p_solicita_respuesta'], isFalse);

      await activar();
      await tester.enterText(
        find.byType(TextField),
        'Confirma el dato, por favor',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Enviar mensaje'));
      await tester.pumpAndSettle();
      expect(envios, hasLength(2));
      expect(envios.last['p_solicita_respuesta'], isTrue);
      expect(
        find.text('El próximo mensaje solicitará una respuesta.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'el chat registra la reapertura al mostrar el mensaje automático',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const evento = 'reapertura-aprobada';
      final lecturas = <DatosRpc>[];
      final repo = AyudaEstudiantilRpc(
        (rpc, argumentos) async => switch (rpc) {
          'ayuda_obtener_mi_reporte' => {
            'reporte': {
              ..._reporte,
              'mensajes_sin_leer': lecturas.isEmpty ? 1 : 0,
              'ultimo_aviso_ayuda_id': lecturas.isEmpty ? evento : null,
            },
            'conversacion': {
              'mensajes': [
                {
                  'id': evento,
                  'tipo_autor': 'sistema',
                  'contenido': 'Soporte aprobó la reapertura.',
                  'creado_en': '2026-12-06T20:00:00Z',
                },
                for (int i = 1; i <= 12; i++)
                  {
                    'id': 'estudiante-$i',
                    'tipo_autor': 'estudiante',
                    'contenido': 'Mensaje posterior $i del estudiante',
                    'creado_en': DateTime.utc(
                      2026,
                      12,
                      6,
                      21,
                      i,
                    ).toIso8601String(),
                  },
              ],
            },
          },
          'ayuda_estado_escritura' => {'interlocutor': false},
          'ayuda_marcar_conversacion_leida' => {
            'exito': (lecturas..add(argumentos)).isNotEmpty,
          },
          _ => throw StateError(rpc),
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ConversacionReporteAyuda(
                      id: _id,
                      repositorio: repo,
                      soporte: false,
                    ),
                  ),
                ),
                child: const Text('Abrir conversación'),
              ),
            ),
          ),
        ),
      );
      expect(lecturas, isEmpty);
      await tester.tap(find.text('Abrir conversación'));
      await tester.pumpAndSettle();
      expect(lecturas, isEmpty);
      final contenido = find.textContaining('Soporte aprobó la reapertura.');
      await tester.scrollUntilVisible(
        contenido,
        250,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.up,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(contenido.hitTestable(), findsOneWidget);
      expect(lecturas.single, {
        'p_reporte_id': _id,
        'p_mensaje_id': evento,
        'p_soporte': false,
      });
    },
  );

  for (final (rol, pantalla) in [
    ('AP', 'Administrador Principal'),
    ('AS', 'Administrador Secundario'),
    ('AN', 'Analista'),
    ('estudiante', 'Espacio estudiantil'),
    ('restringido', 'Acceso administrativo restringido'),
  ]) {
    testWidgets('AuthGate de la app habitual dirige $rol según Supabase', (
      tester,
    ) async {
      final estudiante = rol == 'estudiante';
      final restringido = rol == 'restringido';
      final soporte = rol == 'AP' || rol == 'AS';
      final contextos = _Contextos({
        'tipo_cuenta': estudiante ? 'estudiante' : 'administrativa',
        'es_administrador': !estudiante,
        'acceso_administrativo': !estudiante && !restringido,
        'rol': estudiante
            ? null
            : restringido
            ? 'AS'
            : rol,
        'es_titular': rol == 'AP',
        if (!estudiante) 'usuario_uid': 'uid-real-verificado',
        if (!estudiante) 'estado': restringido ? 'bloqueado' : 'activo',
        'permisos': [
          if (soporte) 'ayuda.gestionar',
          if (soporte || rol == 'AN') 'estadisticas.consultar',
        ],
      });
      final auth = StreamController<SessionUserIdentity?>();
      final llamadas = <String>[];
      var preparaciones = 0;
      final sesion = SessionController(
        currentUserProvider: () => const SessionUserIdentity(
          uid: 'uid-real-verificado',
          email: null,
          displayName: null,
        ),
        authChanges: auth.stream,
        contextRepository: contextos,
        prepareIdentity: (_, _) async {},
        sessionPreparation: (_, _, _) async {
          preparaciones++;
        },
        signOutAction: () async {},
      );
      addTearDown(() async {
        sesion.dispose();
        await auth.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: AuthGate(
            sessionController: sesion,
            loginBuilder: (_) => const Text('Inicio de sesión compartido'),
            readyBuilder: (_) => const Text('Espacio estudiantil'),
            panelRepository: PanelAdministrativoRpc((nombre, _) async {
              llamadas.add(nombre);
              return switch (nombre) {
                'admin_ayuda_resumen_operativo' => {
                  'total_reportes': 2,
                  'pendientes_atencion': 1,
                  'sin_asignar': 0,
                  'asignados_a_mi': 1,
                },
                'ayuda_consultar_estadisticas' => {
                  'mes': '2026-11-01',
                  'reportes_recibidos': 6,
                  'datos_restringidos': rol == 'AN',
                },
                _ => throw StateError(nombre),
              };
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        rol == 'AP' ? find.textContaining(pantalla) : find.text(pantalla),
        findsOneWidget,
      );
      expect(preparaciones, estudiante ? 1 : 0);
      expect(
        rol == 'AP' ? find.byTooltip('Reportes') : find.text('Reportes'),
        soporte ? findsOneWidget : findsNothing,
      );
      if (rol == 'AN') {
        expect(llamadas, ['ayuda_consultar_estadisticas']);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Reportes permite reintentar y actualizar la bandeja', (
    tester,
  ) async {
    var consultas = 0;
    final primeraConsulta = Completer<Object?>();
    final repositorio = PanelAdministrativoRpc((nombre, _) async {
      return switch (nombre) {
        'admin_ayuda_resumen_operativo' => const {
          'total_reportes': 1,
          'pendientes_atencion': 1,
          'sin_asignar': 1,
          'asignados_a_mi': 0,
        },
        'admin_ayuda_consultar_reportes' when ++consultas > 1 => const {
          'reportes': [_reporte],
        },
        'admin_ayuda_consultar_reportes' => await primeraConsulta.future,
        _ => throw StateError(nombre),
      };
    });
    final contexto = ContextoAdministrativo.desdeRpc({
      'tipo_cuenta': 'administrativa',
      'es_administrador': true,
      'acceso_administrativo': true,
      'rol': 'AS',
      'es_titular': false,
      'usuario_uid': 'soporte',
      'estado': 'activo',
      'permisos': ['ayuda.gestionar'],
    }, uid: 'soporte');
    await tester.pumpWidget(
      MaterialApp(
        home: PanelAdministrativo(contexto: contexto, repositorio: repositorio),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reportes'));
    await tester.pump();
    primeraConsulta.completeError(StateError('Sin conexión durante la prueba'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('Acceso a mis clases'), findsOneWidget);
    await tester.tap(find.byTooltip('Actualizar bandeja'));
    await tester.pumpAndSettle();
    expect(consultas, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Auditoría distingue propuesta y rechazo de reapertura', (
    tester,
  ) async {
    const acciones = ['ayuda.resolucion', 'ayuda.reapertura_rechazada'];
    final contexto = ContextoAdministrativo.desdeRpc({
      'tipo_cuenta': 'administrativa',
      'es_administrador': true,
      'acceso_administrativo': true,
      'rol': 'AP',
      'es_titular': true,
      'usuario_uid': 'titular',
      'estado': 'activo',
      'permisos': ['auditoria.consultar'],
    }, uid: 'titular');
    final consultas = <DatosRpc>[];
    final repositorio = PanelAdministrativoRpc((rpc, parametros) async {
      expect(rpc, 'admin_filtrar_auditoria');
      consultas.add(parametros);
      return {
        'acciones': acciones,
        'responsables': [],
        'registros': [
          for (final accion in acciones)
            if (parametros['p_accion'] == null ||
                parametros['p_accion'] == accion)
              {'accion': accion, 'creado_en': '2026-12-04T12:00:00Z'},
        ],
      };
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModuloAdministrativoView(
            modulo: ModuloAdministrativo.auditoria,
            contexto: contexto,
            repositorio: repositorio,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Propuesta de solución enviada'), findsOneWidget);
    expect(find.text('Reapertura de reporte rechazada'), findsOneWidget);

    await tester.tap(find.text('Acción'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Propuesta de solución enviada').last);
    await tester.pumpAndSettle();
    expect(consultas.last['p_accion'], 'ayuda.resolucion');
    expect(find.text('Reapertura de reporte rechazada'), findsNothing);
  });

  testWidgets('El chat visible consulta escritura aunque no tenga el foco', (
    tester,
  ) async {
    final binding = tester.binding;
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    var consultasEscritura = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ConversacionReporteAyuda(
          id: _id,
          soporte: false,
          repositorio: AyudaEstudiantilRpc((rpc, _) async {
            if (rpc == 'ayuda_estado_escritura') {
              consultasEscritura++;
              return {'interlocutor': true};
            }
            expect(rpc, 'ayuda_obtener_mi_reporte');
            return {
              'reporte': _reporte,
              'conversacion': {'mensajes': []},
            };
          }),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(consultasEscritura, 1);
    expect(find.text('Soporte está escribiendo'), findsOneWidget);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 3));
    expect(consultasEscritura, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('El chat recupera mensajes y muestra el cierre tras reanudar', (
    tester,
  ) async {
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    var detalle = 0;
    var desconectado = false;
    var hayRespuesta = false;
    var cerrado = false;
    final repo = AyudaEstudiantilRpc((rpc, _) async {
      if (rpc == 'ayuda_estado_escritura') return {'interlocutor': false};
      expectSync(rpc, 'ayuda_obtener_mi_reporte');
      detalle++;
      if (desconectado) throw StateError('Red interrumpida');
      return {
        'reporte': {
          ..._reporte,
          'mensajes_sin_leer': 0,
          if (cerrado) 'estado': 'cerrado',
        },
        'conversacion': {
          'mensajes': [
            if (hayRespuesta)
              {
                'id': _id,
                'tipo_autor': 'administrador',
                'contenido': 'Respuesta remota de prueba',
                'creado_en': '2026-12-06T20:00:00Z',
              },
          ],
        },
      };
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ConversacionReporteAyuda(
          id: _id,
          soporte: false,
          repositorio: repo,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(detalle, 1);
    final respuesta = find.byWidgetPredicate(
      (widget) =>
          widget is SelectableText &&
          widget.data == 'Respuesta remota de prueba',
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    hayRespuesta = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(detalle, greaterThan(1));
    expect(respuesta, findsOneWidget);
    desconectado = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(respuesta, findsOneWidget);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    final ocultas = detalle;
    await tester.pump(const Duration(seconds: 12));
    expect(detalle, ocultas);
    desconectado = false;
    cerrado = true;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(detalle, ocultas + 1);
    expect(find.text('Conversación cerrada · Solo lectura'), findsOneWidget);
    expect(respuesta, findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Auditoría selecciona un rango de noviembre en vista angosta', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    DateTimeRange? periodo;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                periodo = await seleccionarPeriodoAuditoria(
                  context,
                  primeraFecha: DateTime(2026, 11, 1),
                  ultimaFecha: DateTime(2026, 12, 6),
                  actual: DateTimeRange(
                    start: DateTime(2026, 12, 1),
                    end: DateTime(2026, 12, 6),
                  ),
                );
              },
              child: const Text('Abrir período'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir período'));
    await tester.pumpAndSettle();
    final local = MaterialLocalizations.of(
      tester.element(find.byType(CalendarDatePicker)),
    );
    await tester.tap(find.byTooltip(local.previousMonthTooltip));
    await tester.pumpAndSettle();
    await tester.tap(find.text('12'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar período'));
    await tester.pumpAndSettle();
    expect(periodo?.start, DateTime(2026, 11, 12));
    expect(periodo?.end, DateTime(2026, 12, 6));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Mis reportes abre conversación propia y muestra Soporte sin identidad interna',
    (tester) async {
      final llamadas = <(String, DatosRpc)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: CentroAyudaPage(
            repositorio: AyudaEstudiantilRpc((nombre, datos) async {
              llamadas.add((nombre, datos));
              return switch (nombre) {
                'ayuda_buscar_mis_reportes' => {
                  'reportes': [_reporte],
                  'total': 1,
                },
                'ayuda_obtener_mi_reporte' => {
                  'reporte': _reporte,
                  'conversacion': {
                    'mensajes': [
                      {
                        'tipo_autor': 'administrador',
                        'autor_nombre': 'Nombre interno de prueba',
                        'contenido': 'Revisaremos tu caso.',
                      },
                    ],
                  },
                },
                'ayuda_enviar_mensaje' => {'exito': true},
                _ => throw StateError(nombre),
              };
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mis reportes'), findsOneWidget);
      await tester.tap(find.text('Acceso a mis clases'));
      await tester.pumpAndSettle();
      expect(find.text(_id), findsNothing);
      expect(find.text('#000123'), findsOneWidget);
      expect(find.text('Soporte'), findsNothing);
      final abrirChat = find.text('Abrir conversación');
      await tester.ensureVisible(abrirChat);
      await tester.tap(abrirChat);
      await tester.pumpAndSettle();
      expect(find.text('Soporte'), findsOneWidget);
      expect(find.text('Nombre interno de prueba'), findsNothing);
      await tester.enterText(find.byType(TextField), 'Gracias por la ayuda.');
      await tester.pump();
      await tester.tap(find.byTooltip('Enviar mensaje'));
      await tester.pumpAndSettle();
      final envio = llamadas
          .singleWhere((fila) => fila.$1 == 'ayuda_enviar_mensaje')
          .$2;
      expect(envio['p_reporte_id'], _id);
      expect(envio['p_contenido'], 'Gracias por la ayuda.');
      expect(envio['p_mensaje_id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(envio.containsKey('p_solicita_respuesta'), isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('#000123'), findsOneWidget);
      expect(find.text('Soporte'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test('los repositorios envían la asignación y la resolución con sus contratos reales', () async {
    final llamadas = <(String, DatosRpc)>[];
    final soporte = PanelAdministrativoRpc((nombre, datos) async {
      llamadas.add((nombre, datos));
      return {
        'exito': true,
        if (nombre == 'admin_resolver_solicitud_critica') 'ejecutada': false,
      };
    });
    await soporte.gestionarReporte(
      _id,
      'asignar',
      'Asignación para seguimiento',
      valor: 'uid-responsable',
    );
    await soporte.enviarMensaje(
      _id,
      'Te escribimos desde Soporte.',
      _id,
      solicitaRespuesta: true,
    );
    await soporte.cambiarEstado(
      _id,
      'resolver',
      detalle: 'Solución verificada.',
    );
    final decision = await soporte.resolverSolicitud(
      _id,
      'aprobada',
      'Se autoriza la solicitud',
      critica: true,
    );
    final esperadas = [
      (
        'admin_ayuda_gestionar_reporte',
        {
          'p_reporte_id': _id,
          'p_accion': 'asignar',
          'p_motivo': 'Asignación para seguimiento',
          'p_valor': 'uid-responsable',
        },
      ),
      (
        'admin_ayuda_enviar_mensaje',
        {
          'p_reporte_id': _id,
          'p_contenido': 'Te escribimos desde Soporte.',
          'p_mensaje_id': _id,
          'p_solicita_respuesta': true,
        },
      ),
      (
        'admin_ayuda_resolver_reporte',
        {
          'p_reporte_id': _id,
          'p_accion': 'resolver',
          'p_detalle': 'Solución verificada.',
        },
      ),
      (
        'admin_resolver_solicitud_critica',
        {
          'p_solicitud_id': _id,
          'p_decision': 'aprobada',
          'p_motivo_resolucion': 'Se autoriza la solicitud',
        },
      ),
    ];
    expect(
      llamadas.map((llamada) => llamada.$1),
      esperadas.map((llamada) => llamada.$1),
    );
    for (final (indice, llamada) in llamadas.indexed) {
      expect(llamada.$2, esperadas[indice].$2);
    }
    expect(decision['ejecutada'], isFalse);
  });

  test('crear reporte usa el identificador asignado por el servidor', () async {
    final estudiante = AyudaEstudiantilRpc((nombre, datos) async {
      expect(nombre, 'ayuda_crear_reporte');
      expect(datos, {
        'p_categoria': 'cuenta_acceso',
        'p_titulo': 'Acceso a mis clases',
        'p_descripcion': 'Necesito ayuda para ver mis clases.',
      });
      return {'exito': true, 'reporte_id': _id};
    });
    expect(
      await estudiante.crearReporte(
        'cuenta_acceso',
        'Acceso a mis clases',
        'Necesito ayuda para ver mis clases.',
      ),
      _id,
    );
  });

  test('el detalle de administración conserva el nombre autorizado', () async {
    final soporte = PanelAdministrativoRpc((nombre, datos) async {
      expect(nombre, 'admin_ayuda_obtener_reporte');
      expect(datos['p_reporte_id'], _id);
      return {
        'reporte': _reporte,
        'conversacion': {
          'mensajes': [
            {
              'tipo_autor': 'administrador',
              'autor_nombre': 'Responsable autorizado',
              'contenido': 'Se inicia revisión.',
            },
          ],
        },
      };
    });
    final detalle = await soporte.detalle(_id);
    expect(detalle.mensajes.single.autor, 'Responsable autorizado');
    expect(etiquetaEstadoReporte(detalle.reporte.estado), 'En revisión');
  });
}
