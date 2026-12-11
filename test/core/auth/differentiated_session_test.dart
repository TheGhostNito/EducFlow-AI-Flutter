import 'dart:async';

import 'package:eduflow_ai/core/auth/auth_gate.dart';
import 'package:eduflow_ai/core/auth/session_controller.dart';
import 'package:eduflow_ai/core/config/app_environment_config.dart';
import 'package:eduflow_ai/models/contexto_administrativo.dart';
import 'package:eduflow_ai/services/repositorio_contexto_administrativo.dart';
import 'package:eduflow_ai/services/repositorio_panel_administrativo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

const _estudiante = {
  'tipo_cuenta': 'estudiante',
  'es_administrador': false,
  'acceso_administrativo': false,
  'es_titular': false,
  'rol': null,
  'permisos': [],
};

const _administrador = {
  'tipo_cuenta': 'administrativa',
  'es_administrador': true,
  'acceso_administrativo': true,
  'usuario_uid': 'identidad-actual',
  'rol': 'AP',
  'estado': 'activo',
  'es_titular': true,
  'permisos': ['ayuda.gestionar'],
};

class _Contextos implements RepositorioContextoAdministrativo {
  Future<Object?> Function() responder = () async => _estudiante;

  @override
  Future<ContextoAdministrativo> obtener(String uid) async =>
      ContextoAdministrativo.desdeRpc(await responder(), uid: uid);
}

void main() {
  test(
    'el RPC ausente solo se admite con compatibilidad explícita en Testing',
    () async {
      Future<Object?> ausente() async => throw const PostgrestException(
        message: 'RPC no instalado',
        code: 'PGRST202',
      );
      for (final entorno in EducFlowEnvironment.values) {
        await expectLater(
          SessionController.consultarEstadoMantenimiento(
            ausente,
            entorno: entorno,
          ),
          throwsA(isA<PostgrestException>()),
        );
      }
      await expectLater(
        SessionController.consultarEstadoMantenimiento(
          ausente,
          entorno: EducFlowEnvironment.production,
          contratoAnterior: true,
        ),
        throwsA(isA<PostgrestException>()),
      );
      expect(
        (await SessionController.consultarEstadoMantenimiento(
          ausente,
          entorno: EducFlowEnvironment.testing,
          contratoAnterior: true,
        )).activo,
        isFalse,
      );
    },
  );

  late SessionController controller;
  late _Contextos contextos;
  late StreamController<SessionUserIdentity?> auth;
  late StreamController<void> cambios;
  late List<String> pasos;
  SessionUserIdentity? usuario;
  bool mantenimiento = false;
  const identidad = SessionUserIdentity(
    uid: 'identidad-actual',
    email: null,
    displayName: null,
  );

  setUp(() {
    contextos = _Contextos();
    pasos = [];
    usuario = null;
    mantenimiento = false;
    auth = StreamController<SessionUserIdentity?>();
    cambios = StreamController<void>.broadcast();
    controller = SessionController(
      currentUserProvider: () => usuario,
      authChanges: auth.stream,
      contextRepository: contextos,
      prepareIdentity: (_, _) async => pasos.add('identidad'),
      sessionPreparation: (_, _, _) async => pasos.add('perfil'),
      signOutAction: () async => usuario = null,
      onAccessLost: (uid) async => pasos.add('limpiar:$uid'),
      checkMaintenance: () async => EstadoMantenimiento(mantenimiento),
      accessChanges: (_) => cambios.stream,
    );
  });

  tearDown(() async {
    controller.dispose();
    await auth.close();
    await cambios.close();
  });

  Future<void> entrar() =>
      controller.authenticate<void>(operation: () async => usuario = identidad);

  test('prepara el perfil solo después de clasificar al estudiante', () async {
    contextos.responder = () async {
      pasos.add('contexto');
      return _estudiante;
    };
    await entrar();
    expect(controller.status, SessionStatus.ready);
    expect(pasos, ['identidad', 'contexto', 'perfil']);
  });

  test('el AP activo llega al panel sin abrir la sesión académica', () async {
    contextos.responder = () async => _administrador;
    await entrar();
    expect(controller.status, SessionStatus.administrative);
    expect(controller.isReady, isFalse);
    expect(controller.captureTicket(), isNull);
    expect(pasos, ['identidad']);
  });

  testWidgets(
    'una cuenta bloqueada inicia sesión y puede salir sin abrir Inicio',
    (tester) async {
      contextos.responder = () async => {
        ..._estudiante,
        'estado_estudiante': 'bloqueado',
        'suspension': {
          'motivo': 'Revisión de acceso',
          'mensaje': 'Puedes solicitar una explicación.',
          'fecha': '2026-12-03T12:00:00Z',
        },
      };
      await entrar();
      await tester.pumpWidget(
        MaterialApp(
          home: AuthGate(
            sessionController: controller,
            loginBuilder: (_) => const Text('Ingreso'),
            readyBuilder: (_) => const Text('Inicio académico'),
          ),
        ),
      );
      expect(find.text('Cuenta de estudiante suspendida'), findsOneWidget);
      expect(find.text('Revisión de acceso'), findsOneWidget);
      expect(find.text('Puedes solicitar una explicación.'), findsOneWidget);
      expect(find.text('Centro de Ayuda'), findsOneWidget);
      expect(find.text('Inicio académico'), findsNothing);
      expect(pasos, ['identidad']);
      expect(usuario, identidad);
      await tester.tap(find.text('Cerrar sesión'));
      await tester.pumpAndSettle();
      expect(find.text('Ingreso'), findsOneWidget);
      expect(usuario, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('una señal del servidor cierra la sesión académica por UID', () async {
    await entrar();
    final ticket = controller.captureTicket()!;
    contextos.responder = () async => {
      ..._estudiante,
      'estado_estudiante': 'bloqueado',
    };
    cambios.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, SessionStatus.studentBlocked);
    expect(controller.isCurrentTicket(ticket, requireReady: false), isFalse);
    expect(usuario, identidad);
    expect(pasos, ['identidad', 'perfil', 'limpiar:identidad-actual']);

    contextos.responder = () async => {
      ..._estudiante,
      'estado_estudiante': 'reautenticar',
    };
    await controller.revalidateAccess();
    expect(controller.status, SessionStatus.studentReauthentication);
    expect(pasos.where((paso) => paso == 'perfil'), hasLength(1));
  });

  test(
    'revalida Firebase antes de abrir el panel al cambiar de tipo de cuenta',
    () async {
      await entrar();
      final ticket = controller.captureTicket()!;
      contextos.responder = () async => _administrador;
      await controller.revalidateAccess();
      expect(controller.status, SessionStatus.administrative);
      expect(controller.isCurrentTicket(ticket, requireReady: false), isFalse);
      expect(pasos, [
        'identidad',
        'perfil',
        'identidad',
        'limpiar:identidad-actual',
      ]);
    },
  );

  test(
    'respuesta indeterminada o de otro UID mantiene la sesión cerrada',
    () async {
      contextos.responder = () async => {
        ..._administrador,
        'usuario_uid': 'otra-identidad',
      };
      await entrar();
      expect(controller.status, SessionStatus.error);
      expect(pasos, ['identidad']);

      contextos.responder = () async => throw TimeoutException('sin respuesta');
      await controller.retry();
      expect(controller.status, SessionStatus.error);
      expect(pasos, ['identidad', 'identidad']);
    },
  );

  test(
    'detecta revocación, invalida el ticket y conserva el tipo de cuenta',
    () async {
      contextos.responder = () async => _administrador;
      await entrar();
      final ticket = controller.captureTicket(requireReady: false)!;
      contextos.responder = () async => {
        ..._administrador,
        'estado': 'revocado',
        'es_titular': false,
        'acceso_administrativo': false,
        'permisos': [],
      };
      await controller.revalidateAccess();
      expect(controller.status, SessionStatus.restricted);
      expect(controller.isCurrentTicket(ticket, requireReady: false), isFalse);
      expect(pasos, ['identidad', 'identidad', 'limpiar:identidad-actual']);

      contextos.responder = () async => _estudiante;
      await controller.retry();
      expect(controller.status, SessionStatus.error);
      expect(pasos, isNot(contains('perfil')));
    },
  );

  test('descarta un contexto tardío después de cerrar sesión', () async {
    contextos.responder = () async => _administrador;
    await entrar();
    final pendiente = Completer<Object?>();
    contextos.responder = () => pendiente.future;
    final consulta = controller.revalidateAccess();
    await controller.signOut();
    pendiente.complete(_administrador);
    await consulta;
    expect(controller.status, SessionStatus.unauthenticated);
    expect(controller.contextoAdministrativo, isNull);
  });

  test('mantenimiento cierra la ruta estudiantil y restaura desde sesión verificada', () async {
    await entrar();
    final ticket = controller.captureTicket()!;
    mantenimiento = true;
    await controller.revalidateAccess();
    expect(controller.status, SessionStatus.maintenance);
    expect(controller.isCurrentTicket(ticket, requireReady: false), isFalse);
    expect(pasos, ['identidad', 'perfil', 'limpiar:identidad-actual']);
    mantenimiento = false;
    await controller.revalidateAccess();
    expect(controller.status, SessionStatus.ready);
    expect(pasos, [
      'identidad',
      'perfil',
      'limpiar:identidad-actual',
      'identidad',
      'perfil',
    ]);
  });

  testWidgets(
    'el estudiante puede abrir sus reportes sin salir de mantenimiento',
    (tester) async {
      mantenimiento = true;
      await entrar();
      final consultas = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: AuthGate(
            sessionController: controller,
            readyBuilder: (_) => const Text('Área académica'),
            suspendedHelpRepository: AyudaEstudiantilRpc((rpc, _) async {
              consultas.add(rpc);
              return {'reportes': []};
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.status, SessionStatus.maintenance);
      expect(find.text('Área académica'), findsNothing);
      await tester.tap(find.text('Centro de Ayuda'));
      await tester.pumpAndSettle();
      expect(find.text('Mis reportes'), findsOneWidget);
      expect(find.text('Crear reporte'), findsOneWidget);
      expect(consultas, contains('ayuda_buscar_mis_reportes'));
      expect(controller.status, SessionStatus.maintenance);
      expect(pasos, isNot(contains('perfil')));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
