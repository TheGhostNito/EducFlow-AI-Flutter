import 'package:eduflow_ai/main_admin_preview.dart' as preview;
import 'package:eduflow_ai/models/contexto_administrativo.dart';
import 'package:eduflow_ai/pages/admin/panel_administrativo.dart';
import 'package:eduflow_ai/services/repositorio_panel_administrativo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'la vista AP recorre Inicio, Reportes, detalle y Gestión en móvil',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      preview.main();
      await tester.pumpAndSettle();
      await tester.tap(find.text('AP titular'));
      await tester.pumpAndSettle();
      expect(find.text('Vista local · Datos simulados'), findsOneWidget);
      expect(find.text('Resumen operativo'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Reportes'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Filtros'), findsOneWidget);
      await tester.tap(find.text('Duda al importar un horario'));
      await tester.pumpAndSettle();
      expect(find.text('Abrir conversación'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Consulta sobre el cálculo de notas'), findsOneWidget);

      await tester.tap(find.byTooltip('Gestión'));
      await tester.pumpAndSettle();
      expect(
        find.text('Administra cuentas, operaciones y comunicaciones'),
        findsOneWidget,
      );
      expect(find.text('Mantenimiento'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('la revisión local abre la suspensión y su apelación', (
    tester,
  ) async {
    preview.main();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Estudiante suspendido'));
    await tester.pumpAndSettle();
    expect(find.text('Cuenta de estudiante suspendida'), findsOneWidget);
    await tester.tap(find.text('Centro de Ayuda'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apelación de muestra'));
    await tester.pumpAndSettle();
    expect(find.text('Soporte'), findsNothing);
    final abrirChat = find.text('Abrir conversación');
    await tester.ensureVisible(abrirChat);
    await tester.tap(abrirChat);
    await tester.pumpAndSettle();
    expect(find.text('Soporte'), findsOneWidget);
    expect(
      find.text('Recibimos tu apelación. Puedes responder en este reporte.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('la revisión abre Ayuda estudiantil y mantenimiento', (
    tester,
  ) async {
    preview.main();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Centro de Ayuda estudiantil'));
    await tester.pumpAndSettle();
    expect(find.text('Mis reportes'), findsOneWidget);
    expect(find.text('Crear reporte'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Mantenimiento'));
    await tester.pumpAndSettle();
    expect(
      find.text('EducFlow AI se encuentra en mantenimiento'),
      findsOneWidget,
    );
    expect(find.textContaining('Fin previsto'), findsOneWidget);
    await tester.tap(find.text('Centro de Ayuda'));
    await tester.pumpAndSettle();
    expect(find.text('Mis reportes'), findsOneWidget);
    expect(find.text('Crear reporte'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('el Analista no abre bandeja individual ni módulos de titular', (
    tester,
  ) async {
    final contexto = ContextoAdministrativo.desdeRpc(const {
      'tipo_cuenta': 'administrativa',
      'es_administrador': true,
      'acceso_administrativo': true,
      'usuario_uid': 'analista',
      'rol': 'AN',
      'estado': 'activo',
      'es_titular': false,
      'permisos': ['estadisticas.consultar', 'solicitudes.propias.consultar'],
    }, uid: 'analista');
    await tester.pumpWidget(
      MaterialApp(
        home: PanelAdministrativo(
          contexto: contexto,
          repositorio: PanelAdministrativoRpc((nombre, _) async {
            expect(nombre, 'ayuda_consultar_estadisticas');
            return {
              'mes': '2026-11-01',
              'reportes_recibidos': null,
              'por_categoria': [],
              'datos_restringidos': true,
            };
          }),
        ),
      ),
    );
    expect(find.text('Reportes'), findsNothing);
    await tester.tap(find.text('Más'));
    await tester.pumpAndSettle();
    expect(find.text('Solicitudes'), findsOneWidget);
    expect(find.text('Administradores'), findsNothing);
    expect(find.text('Auditoría'), findsNothing);
  });
}
