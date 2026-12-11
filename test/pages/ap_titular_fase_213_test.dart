import 'dart:async';

import 'package:eduflow_ai/models/contexto_administrativo.dart';
import 'package:eduflow_ai/pages/admin/modulo_administrativo_view.dart';
import 'package:eduflow_ai/pages/admin/panel_administrativo.dart';
import 'package:eduflow_ai/pages/ayuda/conversacion_reporte_ayuda.dart';
import 'package:eduflow_ai/pages/session/mantenimiento_page.dart';
import 'package:eduflow_ai/services/repositorio_panel_administrativo.dart';
import 'package:eduflow_ai/services/sincronizacion_ayuda.dart';
import 'package:eduflow_ai/widgets/app_scroll_header.dart';
import 'package:eduflow_ai/widgets/app_section_heading.dart';
import 'package:eduflow_ai/widgets/main_bottom_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'OV-005 conserva el formulario durante el sondeo de mantenimiento',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 480);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final contexto = ContextoAdministrativo.desdeRpc(const {
        'tipo_cuenta': 'administrativa',
        'es_administrador': true,
        'acceso_administrativo': true,
        'usuario_uid': 'titular',
        'rol': 'AP',
        'estado': 'activo',
        'es_titular': true,
        'permisos': ['mantenimiento.gestionar'],
      }, uid: 'titular');
      const disponible = {'mantenimiento_activo': false};
      final respuestas = <Completer<Object?>>[];
      final repositorio = PanelAdministrativoRpc((nombre, _) {
        expect(nombre, 'admin_consultar_mantenimiento');
        final respuesta = Completer<Object?>();
        respuestas.add(respuesta);
        if (respuestas.length == 1) respuesta.complete(disponible);
        return respuesta.future;
      });
      final desplazamiento = ScrollController();
      addTearDown(desplazamiento.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: desplazamiento,
              child: ModuloAdministrativoView(
                modulo: ModuloAdministrativo.mantenimiento,
                contexto: contexto,
                repositorio: repositorio,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final campos = find.byType(TextField);
      const borrador = [
        'Título de prueba',
        'Mensaje de prueba',
        'Motivo interno',
      ];
      for (var i = 0; i < borrador.length; i++) {
        await tester.ensureVisible(campos.at(i));
        await tester.enterText(campos.at(i), borrador[i]);
      }
      final interruptor = find.byType(SwitchListTile);
      await tester.ensureVisible(interruptor);
      await tester.tap(interruptor);
      await tester.ensureVisible(campos.last);
      await tester.showKeyboard(campos.last);
      await tester.pumpAndSettle();

      final vistaPrevia = find.byType(MantenimientoEstudiantil);
      final previo = tester.state(vistaPrevia);
      final foco = tester
          .widget<EditableText>(find.byType(EditableText).last)
          .focusNode;
      final posicion = desplazamiento.offset;
      expect(posicion, greaterThan(0));
      expect(foco.hasFocus, isTrue);

      void comprobarBorrador() {
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(desplazamiento.offset, posicion);
        expect(foco.hasFocus, isTrue);
        expect(tester.state(vistaPrevia), same(previo));
        expect(
          tester
              .widgetList<TextField>(campos)
              .map((campo) => campo.controller!.text),
          borrador,
        );
      }

      await tester.pump(SincronizacionAyuda.intervalo);
      await tester.pump();
      expect(respuestas, hasLength(2));
      comprobarBorrador();
      respuestas.last.complete(disponible);
      await tester.pump();
      comprobarBorrador();

      await tester.pump(SincronizacionAyuda.intervalo);
      await tester.pump();
      expect(respuestas, hasLength(3));
      respuestas.last.completeError(StateError('Red no disponible'));
      await tester.pump();
      comprobarBorrador();

      await tester.pump(SincronizacionAyuda.intervalo);
      await tester.pump();
      expect(respuestas, hasLength(4));
      respuestas.last.complete({'mantenimiento_activo': true});
      await tester.pumpAndSettle();
      expect(find.text('Mantenimiento activo'), findsOneWidget);
      expect(campos, findsNothing);
      expect(vistaPrevia, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('la campana permite reintentar y separa lectura de atención', (
    tester,
  ) async {
    final contexto = ContextoAdministrativo.desdeRpc(const {
      'tipo_cuenta': 'administrativa',
      'es_administrador': true,
      'acceso_administrativo': true,
      'usuario_uid': 'titular',
      'rol': 'AP',
      'estado': 'activo',
      'es_titular': true,
      'permisos': [],
    }, uid: 'titular');
    int intentos = 0;
    final repo = PanelAdministrativoRpc((nombre, _) async {
      expect(nombre, 'admin_inicio_titular');
      intentos++;
      if (intentos == 1) return <String, Object?>{};
      return {
        'alertas': [
          {
            'id': 'reapertura:ejemplo',
            'tipo': 'reapertura',
            'titulo': 'Solicitud sin resolver',
            'pendiente': true,
          },
        ],
      };
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PanelAdministrativo(contexto: contexto, repositorio: repo),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Alertas no disponibles'), findsOneWidget);
    await tester.tap(find.byTooltip('Alertas administrativas'));
    await tester.pumpAndSettle();
    expect(find.text('No se pudieron cargar las alertas'), findsOneWidget);
    expect(find.text('No hay alertas nuevas'), findsNothing);
    await tester.tap(find.text('Reintentar').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Sin leer · 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Marcar todas como leídas'));
    await tester.pumpAndSettle();
    expect(find.text('Sin leer · 1'), findsNothing);
    expect(find.text('Por atender · 1'), findsOneWidget);
    await tester.tap(find.text('Por atender · 1'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Solicitud sin resolver').hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'el titular vuelve al origen desde un módulo con barra flotante',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final contexto = ContextoAdministrativo.desdeRpc(const {
        'tipo_cuenta': 'administrativa',
        'es_administrador': true,
        'acceso_administrativo': true,
        'usuario_uid': 'titular',
        'rol': 'AP',
        'estado': 'activo',
        'es_titular': true,
        'nombre': 'Martín Demo',
        'permisos': ['usuarios.consultar'],
      }, uid: 'titular');
      final repositorio = PanelAdministrativoRpc(
        (nombre, _) async => switch (nombre) {
          'admin_inicio_titular' => const {
            'operacion': {'mantenimiento_activo': false},
            'estudiantes': 1,
            'actividad_reportes': [
              {'dia': '2026-12-04', 'cantidad': 1},
            ],
            'alertas': [],
          },
          'admin_consultar_usuarios' => const [
            {
              'uid': 'estudiante',
              'nombre': 'Estudiante Demo',
              'estado': 'activo',
            },
          ],
          _ => throw StateError(nombre),
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: PanelAdministrativo(
            contexto: contexto,
            repositorio: repositorio,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BarraNavegacionFlotante), findsOneWidget);
      expect(find.text('Hola, Martín'), findsOneWidget);
      expect(find.text('Gestión'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Usuarios'), 200);
      await tester.ensureVisible(find.text('Usuarios'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuarios'));
      await tester.pumpAndSettle();
      expect(find.text('Estudiante Demo'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.text('Administra cuentas, operaciones y comunicaciones'),
        findsNothing,
      );
      expect(find.byType(BarraNavegacionFlotante), findsOneWidget);

      await tester.tap(find.byTooltip('Gestión'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuarios'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(
        find.text('Administra cuentas, operaciones y comunicaciones'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Reportes, Gestión y Estadísticas comparten el encabezado desplazable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 440);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final contexto = ContextoAdministrativo.desdeRpc(const {
        'tipo_cuenta': 'administrativa',
        'es_administrador': true,
        'acceso_administrativo': true,
        'usuario_uid': 'titular',
        'rol': 'AP',
        'estado': 'activo',
        'es_titular': true,
        'permisos': [
          'ayuda.gestionar',
          'estadisticas.consultar',
          'usuarios.consultar',
          'auditoria.consultar',
        ],
      }, uid: 'titular');
      final repositorio = PanelAdministrativoRpc(
        (nombre, _) async => switch (nombre) {
          'admin_inicio_titular' => {'alertas': []},
          'ayuda_consultar_estadisticas' ||
          'admin_estadisticas_titular' => <String, Object?>{},
          'admin_ayuda_consultar_reportes' => {
            'reportes': [
              for (int i = 1; i <= 12; i++)
                {
                  'id': '$i',
                  'numero': i,
                  'titulo': 'Consulta $i',
                  'estado': 'abierto',
                },
            ],
          },
          _ => throw StateError(nombre),
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: PanelAdministrativo(
            contexto: contexto,
            repositorio: repositorio,
            datosSimulados: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final (titulo, descripcion) in [
        ('Gestión', 'Administra cuentas, operaciones y comunicaciones'),
        ('Estadísticas', 'Actividad de reportes y cuentas estudiantiles'),
        ('Reportes', 'Bandeja operativa del Centro de Ayuda'),
      ]) {
        await tester.tap(find.byTooltip(titulo));
        await tester.pumpAndSettle();
        final encabezado = find.byWidgetPredicate(
          (widget) => widget is AppSectionHeading && widget.title == titulo,
        );
        expect(encabezado, findsOneWidget);
        expect(find.text(descripcion), findsOneWidget);
        expect(find.byType(AppScrollHeader), findsNothing);
      }

      await tester.drag(find.byType(ListView).first, const Offset(0, -350));
      await tester.pumpAndSettle();
      final compacto = tester.widget<AppScrollHeader>(
        find.byType(AppScrollHeader),
      );
      expect(compacto.title, 'Reportes');
      expect(compacto.progress, 1);
      expect(
        find.text('Bandeja operativa del Centro de Ayuda').hitTestable(),
        findsNothing,
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.byType(AppScrollHeader), findsNothing);
      expect(
        find.text('Bandeja operativa del Centro de Ayuda').hitTestable(),
        findsOneWidget,
      );
      expect(find.byType(BarraNavegacionFlotante), findsOneWidget);
    },
  );

  testWidgets(
    'responder en el chat usa la versión UTC y actualiza el encabezado',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 620);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bool confirmada = false;
      const fecha = '2026-12-04T04:17:00.000-03:00';
      final repositorio = AyudaEstudiantilRpc((nombre, parametros) async {
        switch (nombre) {
          case 'ayuda_obtener_mi_reporte':
            return {
              'reporte': {
                'id': 'reporte',
                'numero': 15,
                'titulo': 'Ayuda con el horario',
                'estado': 'resuelto',
                'resuelto_en': fecha,
                'solucion_propuesta': 'Ya puedes consultar tu horario.',
                'propuestas_chat': [
                  {
                    'fecha': '2026-12-03T19:00:00Z',
                    'contenido': 'Propuesta anterior.',
                    'estado': 'rechazada',
                  },
                  {
                    'fecha': fecha,
                    'contenido': null,
                    'estado': confirmada ? 'confirmada' : 'pendiente',
                  },
                ],
                'confirmacion_solucion': confirmada,
              },
              'conversacion': {'mensajes': []},
            };
          case 'ayuda_responder_propuesta':
            expect(parametros['p_propuesta_en'], '2026-12-04T07:17:00.000Z');
            expect(parametros['p_confirmada'], isTrue);
            expect(confirmada, isFalse);
            confirmada = true;
            return {'exito': true};
          default:
            throw StateError(nombre);
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ConversacionReporteAyuda(
            id: 'reporte',
            repositorio: repositorio,
            soporte: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ya puedes consultar tu horario.'), findsOneWidget);
      expect(find.text('Sí, funcionó'), findsOneWidget);
      await tester.tap(find.text('Sí, funcionó'));
      await tester.pumpAndSettle();
      expect(
        find.text('Solución confirmada · Pendiente de cierre'),
        findsWidgets,
      );
      expect(find.text('Sí, funcionó'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
