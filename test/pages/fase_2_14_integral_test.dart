import 'dart:async';

import 'package:eduflow_ai/models/contexto_administrativo.dart';
import 'package:eduflow_ai/pages/admin/modulo_administrativo_view.dart';
import 'package:eduflow_ai/pages/session/cuenta_suspendida_page.dart';
import 'package:eduflow_ai/services/repositorio_panel_administrativo.dart';
import 'package:eduflow_ai/services/sincronizacion_ayuda.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('recuperación presenta espera y conserva resultado incierto', (
    tester,
  ) async {
    final respuesta = Completer<DatosRpc>();
    var invocaciones = 0;
    var listados = 0;
    final repo = PanelAdministrativoRpc(
      (nombre, parametros) async => switch (nombre) {
        'admin_consultar_usuarios' => [
          {
            'uid': 'estudiante',
            'nombre': 'Estudiante de prueba',
            'correo_principal': 'estudiante@example.invalid',
            'estado': 'activo',
            'consulta': ++listados,
          },
        ],
        'admin_iniciar_recuperacion_cuenta' => {
          'exito': true,
          'id': parametros['p_id'],
        },
        _ => throw StateError(nombre),
      },
      identidad: (_) {
        invocaciones++;
        return respuesta.future;
      },
    );
    final contexto = ContextoAdministrativo.desdeRpc(const {
      'tipo_cuenta': 'administrativa',
      'es_administrador': true,
      'acceso_administrativo': true,
      'usuario_uid': 'titular',
      'rol': 'AP',
      'estado': 'activo',
      'es_titular': true,
      'permisos': ['usuarios.consultar', 'usuarios.recuperacion'],
    }, uid: 'titular');
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: ListView(
            children: [
              ModuloAdministrativoView(
                modulo: ModuloAdministrativo.usuarios,
                contexto: contexto,
                repositorio: repo,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Estudiante de prueba'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recuperar contraseña'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar enlace de recuperación'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Solicitando correo de recuperación…'), findsOneWidget);
    expect(find.textContaining('Firebase aceptó'), findsNothing);
    expect(invocaciones, 1);

    respuesta.complete({'exito': false, 'codigo': 'envio_incierto'});
    await tester.pumpAndSettle();
    expect(find.text('Solicitando correo de recuperación…'), findsNothing);
    expect(
      find.textContaining('El proveedor no confirmó el envío'),
      findsOneWidget,
    );
    expect(listados, 2);
    expect(invocaciones, 1);
  });

  testWidgets('la suspensión concilia el contador de mensajes de Ayuda', (
    tester,
  ) async {
    var mensajes = 2;
    await tester.pumpWidget(
      MaterialApp(
        home: CuentaSuspendidaPage(
          suspension: null,
          abrirAyuda: () {},
          cerrarSesion: () async {},
          consultarMensajes: () async => mensajes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isTrue);
    expect(find.text('2'), findsOneWidget);
    mensajes = 0;
    SincronizacionAyuda.instance.invalidar();
    await tester.pumpAndSettle();
    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
  });
}
