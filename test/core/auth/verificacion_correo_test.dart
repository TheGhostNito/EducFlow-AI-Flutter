import 'dart:async';

import 'package:eduflow_ai/core/auth/auth_gate.dart';
import 'package:eduflow_ai/core/auth/auth_service.dart';
import 'package:eduflow_ai/core/auth/session_controller.dart';
import 'package:eduflow_ai/core/auth/verificacion_correo.dart';
import 'package:eduflow_ai/pages/session/verificacion_correo_estudiante.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late _Cuenta cuenta;
  late _Firebase auth;
  late _Preferencias preferencias;
  late DateTime ahora;
  late VerificacionCorreo servicio;

  setUp(() {
    cuenta = _Cuenta('estudiante');
    auth = _Firebase(cuenta);
    preferencias = _Preferencias();
    ahora = DateTime.utc(2026);
    servicio = VerificacionCorreo(
      auth: auth,
      preferencias: preferencias,
      reloj: () => ahora,
    );
  });

  test('el registro inicia el envío sin esperar su entrega', () async {
    final correoPendiente = Completer<void>();
    cuenta.envioPendiente = correoPendiente;
    final registro = AuthService(
      firebaseAuth: auth,
      verificacionCorreo: servicio,
    );
    final credencial = await registro.registrar(
      nombre: 'Estudiante',
      correo: cuenta.email,
      contrasena: 'Prueba local',
      idioma: 'es',
    );
    expect(credencial.user, same(cuenta));
    await Future<void>.delayed(Duration.zero);
    expect(cuenta.envios, 1);
    expect(servicio.enviando(cuenta.uid), isTrue);
    correoPendiente.completeError(
      FirebaseAuthException(code: 'network-request-failed'),
    );
    await Future<void>.delayed(Duration.zero);
    expect(servicio.estado(cuenta.uid), EstadoEnvioVerificacion.error);
    expect(auth.currentUser, same(cuenta));
  });

  test(
    'el reenvío se limita por cuenta, incluso al recrear el servicio',
    () async {
      await Future.wait([
        servicio.enviar(cuenta.uid),
        servicio.enviar(cuenta.uid),
      ]);
      final restaurado = VerificacionCorreo(
        auth: auth,
        preferencias: preferencias,
        reloj: () => ahora,
      );
      await restaurado.enviar(cuenta.uid);
      expect(cuenta.envios, 1);
      expect(restaurado.estado(cuenta.uid), EstadoEnvioVerificacion.espera);
      ahora = ahora.add(const Duration(minutes: 1));
      cuenta.errorEnvio = 'too-many-requests';
      await restaurado.enviar(cuenta.uid);
      ahora = ahora.add(const Duration(minutes: 2));
      await restaurado.enviar(cuenta.uid);
      expect(cuenta.envios, 2);
      expect(restaurado.estado(cuenta.uid), EstadoEnvioVerificacion.limitado);
      ahora = ahora.add(const Duration(minutes: 13));
      cuenta.errorEnvio = null;
      await restaurado.enviar(cuenta.uid);
      expect(cuenta.envios, 3);
    },
  );

  test(
    'renueva el token solo de la misma cuenta después de verificar',
    () async {
      final recarga = Completer<void>();
      cuenta.recargaPendiente = recarga;
      final revision = servicio.actualizar(cuenta.uid);
      final otra = _Cuenta('otra');
      auth.actual = otra;
      cuenta.verificadoEnServidor = true;
      recarga.complete();
      await revision;
      expect(cuenta.tokensForzados, 0);
      expect(otra.tokensForzados, 0);
      expect(servicio.correoPendiente(otra.uid), otra.email);
    },
  );

  testWidgets(
    'la ruta inicial directa espera la verificación y el aviso de éxito',
    (tester) async {
      const contenido = ValueKey('contenido');
      var aperturas = 0;
      final controller = SessionController(
        currentUserProvider: () => SessionUserIdentity(
          uid: cuenta.uid,
          email: cuenta.email,
          displayName: null,
        ),
        authChanges: const Stream.empty(),
        sessionPreparation: (_, _, _) async {},
        signOutAction: () async {},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/dashboard',
          home: AuthGate(
            sessionController: controller,
            verificacionCorreo: servicio,
            loginBuilder: (_) => const SizedBox.shrink(),
            readyBuilder: (_) {
              aperturas++;
              return const Text('Dashboard', key: contenido);
            },
          ),
        ),
      );
      expect(
        tester.takeException().toString(),
        contains('Could not navigate to initial route'),
      );
      await tester.pump();
      expect(aperturas, 0);
      expect(find.byKey(contenido), findsNothing);
      expect(find.text(cuenta.email), findsOneWidget);
      expect(find.text('Resend email'), findsOneWidget);
      await tester.tap(find.text('Resend email'));
      await tester.pump();
      expect(cuenta.envios, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      cuenta.verificadoEnServidor = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(cuenta.tokensForzados, 1);
      expect(auth.currentUser, same(cuenta));
      expect(find.text('Resend email'), findsNothing);
      expect(find.text('Email verified!'), findsOneWidget);
      expect(aperturas, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(contenido), findsOneWidget);
    },
  );

  testWidgets('comprobación manual, cierre de sesión y cuenta ya verificada', (
    tester,
  ) async {
    var cierres = 0;
    Widget app() => MaterialApp(
      theme: ThemeData.dark(),
      home: VerificacionCorreoEstudiante(
        uid: cuenta.uid,
        verificacion: servicio,
        cerrarSesion: () async {
          cierres++;
        },
        dashboardBuilder: (_) => const Text('Dashboard'),
      ),
    );
    await tester.binding.setSurfaceSize(const Size(320, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.ensureVisible(find.text('I verified my email'));
    await tester.tap(find.text('I verified my email'));
    await tester.pump();
    expect(
      find.text('Verification has not been detected yet.'),
      findsOneWidget,
    );
    expect(find.text('Dashboard'), findsNothing);
    await tester.ensureVisible(find.text('Sign out'));
    await tester.tap(find.text('Sign out'));
    await tester.pump();
    expect(cierres, 1);
    cuenta.verificadoEnServidor = true;
    await tester.ensureVisible(find.text('I verified my email'));
    await tester.tap(find.text('I verified my email'));
    await tester.pump();
    expect(find.text('Email verified!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Dashboard'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    expect(find.text('Email verified!'), findsNothing);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _Cuenta implements User {
  _Cuenta(this.uid);

  @override
  final String uid;

  @override
  String get email => '$uid@example.test';

  @override
  List<UserInfo> get providerData => [_Proveedor()];

  @override
  bool emailVerified = false;
  bool verificadoEnServidor = false;
  int envios = 0;
  int tokensForzados = 0;
  String? errorEnvio;
  Completer<void>? envioPendiente;
  Completer<void>? recargaPendiente;

  @override
  Future<void> reload() async {
    await recargaPendiente?.future;
    emailVerified = verificadoEnServidor;
  }

  @override
  Future<void> updateDisplayName(String? displayName) async {}

  @override
  Future<void> sendEmailVerification([ActionCodeSettings? settings]) async {
    envios++;
    if (errorEnvio case final codigo?) {
      throw FirebaseAuthException(code: codigo);
    }
    await envioPendiente?.future;
  }

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    if (forceRefresh) tokensForzados++;
    return 'token de prueba';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Proveedor implements UserInfo {
  @override
  String get providerId => 'password';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Firebase implements FirebaseAuth {
  _Firebase(this.actual);
  _Cuenta actual;

  @override
  User get currentUser => actual;

  @override
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) async => _Credencial(actual);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Credencial implements UserCredential {
  _Credencial(this.user);
  @override
  final User user;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Preferencias implements SharedPreferencesAsync {
  final _valores = <String, int>{};

  @override
  Future<int?> getInt(String key) async => _valores[key];

  @override
  Future<void> setInt(String key, int value) async => _valores[key] = value;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
