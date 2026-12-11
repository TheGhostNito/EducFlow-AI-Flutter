import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show FunctionException, Supabase;

import '../../models/contexto_administrativo.dart';
import '../../pages/admin/panel_administrativo.dart';
import '../../pages/ayuda/centro_ayuda_page.dart';
import '../../pages/ayuda/formulario_ayuda.dart';
import '../../pages/login/login_page.dart';
import '../../pages/session/cuenta_suspendida_page.dart';
import '../../pages/session/preparing_session_page.dart';
import '../../pages/session/verificacion_correo_estudiante.dart';
import '../../services/repositorio_panel_administrativo.dart';
import '../../services/comunicaciones_estudiantiles_service.dart';
import '../../services/sincronizacion_ayuda.dart';
import '../../services/time_format_service.dart';
import '../navigation/main_navigation.dart';
import 'session_controller.dart';
import 'verificacion_correo.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    this.sessionController,
    this.loginBuilder,
    this.preparingBuilder,
    this.readyBuilder,
    this.errorBuilder,
    this.panelRepository,
    this.suspendedHelpRepository,
    this.verificacionCorreo,
  });

  final SessionController? sessionController;
  final WidgetBuilder? loginBuilder;
  final WidgetBuilder? preparingBuilder;
  final WidgetBuilder? readyBuilder;
  final WidgetBuilder? errorBuilder;
  final RepositorioPanelAdministrativo? panelRepository;
  final RepositorioAyudaEstudiantil? suspendedHelpRepository;
  final VerificacionCorreo? verificacionCorreo;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final SessionController _sessionController =
      widget.sessionController ?? SessionController.instance;
  AppLifecycleListener? _lifecycle;
  Timer? _validationTimer;
  Timer? _ventanaTimer;
  DateTime? _avisoDescartado;
  SessionStatus? _previousStatus;
  Set<String>? _previousPermissions;

  @override
  void initState() {
    super.initState();
    _previousStatus = _sessionController.status;
    _sessionController.addListener(_closeProtectedRoutes);
    if (_sessionController.contextRepository == null) return;
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) setState(() {});
        _programarRevisionVentana();
        _revalidate();
      },
    );
    _validationTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (SincronizacionAyuda.visible) _revalidate();
    });
    _programarRevisionVentana();
  }

  void _revalidate() => unawaited(_sessionController.revalidateAccess());

  void _closeProtectedRoutes() {
    _programarRevisionVentana();
    final previous = _previousStatus;
    final next = _sessionController.status;
    final permisos = _sessionController.contextoAdministrativo?.permisos;
    final cambioPermisos =
        next == SessionStatus.administrative &&
        previous == SessionStatus.administrative &&
        !setEquals(_previousPermissions, permisos);
    _previousStatus = next;
    _previousPermissions = permisos;
    final entroEnMantenimiento =
        next == SessionStatus.maintenance && previous != next;
    if (!cambioPermisos &&
        !entroEnMantenimiento &&
        (previous == next ||
            (previous != SessionStatus.ready &&
                previous != SessionStatus.administrative &&
                previous != SessionStatus.studentBlocked))) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    });
  }

  @override
  void dispose() {
    _validationTimer?.cancel();
    _ventanaTimer?.cancel();
    _lifecycle?.dispose();
    _sessionController.removeListener(_closeProtectedRoutes);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _sessionController,
      builder: (context, _) {
        final status = _sessionController.status;
        if (status == SessionStatus.unauthenticated ||
            status == SessionStatus.preparing) {
          final login =
              widget.loginBuilder?.call(context) ??
              LoginPage(sessionController: _sessionController);
          return Stack(
            fit: StackFit.expand,
            children: [
              Offstage(
                offstage: status == SessionStatus.preparing,
                child: TickerMode(
                  enabled: status == SessionStatus.unauthenticated,
                  child: login,
                ),
              ),
              if (status == SessionStatus.preparing)
                widget.preparingBuilder?.call(context) ??
                    const PreparingSessionPage(),
            ],
          );
        }

        return switch (_sessionController.status) {
          SessionStatus.unauthenticated ||
          SessionStatus.preparing => const SizedBox.shrink(),
          SessionStatus.ready => _conVerificacionDeCorreo(context),
          SessionStatus.administrative => _panelVerificado(),
          SessionStatus.restricted => SessionPreparationErrorPage(
            accessRestricted: true,
            onRetry: _sessionController.retry,
            onSignOut: _sessionController.signOut,
          ),
          SessionStatus.studentBlocked => CuentaSuspendidaPage(
            suspension: _sessionController.contextoAdministrativo?.suspension,
            abrirAyuda: () =>
                _abrirAyudaRestringida(SessionStatus.studentBlocked),
            cerrarSesion: _sessionController.signOut,
            consultarMensajes: widget.suspendedHelpRepository == null
                ? _mensajesAyudaSuspendida
                : null,
          ),
          SessionStatus.studentReauthentication => SessionPreparationErrorPage(
            estadoEstudiante: EstadoAccesoEstudiante.reautenticar,
            onRetry: _sessionController.revalidateAccess,
            onSignOut: _sessionController.signOut,
          ),
          SessionStatus.maintenance => SessionPreparationErrorPage(
            maintenance: true,
            maintenanceTitle: _sessionController.mantenimiento?.titulo,
            maintenanceDescription:
                _sessionController.mantenimiento?.descripcion,
            maintenanceStart: _sessionController.mantenimiento?.inicio,
            maintenanceEnd: _sessionController.mantenimiento?.fin,
            abrirAyuda: () => _abrirAyudaRestringida(SessionStatus.maintenance),
            onRetry: _sessionController.retry,
            onSignOut: _sessionController.signOut,
          ),
          SessionStatus.error =>
            widget.errorBuilder?.call(context) ??
                SessionPreparationErrorPage(
                  onRetry: _sessionController.retry,
                  onSignOut: _sessionController.signOut,
                ),
        };
      },
    );
  }

  Widget _conVerificacionDeCorreo(BuildContext context) {
    Widget crearDashboard(BuildContext context) => _estudianteConAviso(
      widget.readyBuilder?.call(context) ?? const MainNavigation(),
    );

    final verificacion =
        widget.verificacionCorreo ??
        (widget.sessionController == null ? VerificacionCorreo.instance : null);
    if (verificacion == null) return crearDashboard(context);
    final uid = _sessionController.activeUid;
    if (uid == null) return const SizedBox.shrink();
    return VerificacionCorreoEstudiante(
      key: ValueKey(uid),
      uid: uid,
      verificacion: verificacion,
      cerrarSesion: _sessionController.signOut,
      dashboardBuilder: crearDashboard,
    );
  }

  void _programarRevisionVentana() {
    _ventanaTimer?.cancel();
    final ventana = _sessionController.mantenimiento;
    if (ventana == null || !SincronizacionAyuda.visible) return;
    final ahora = DateTime.now();
    final inicio = ventana.inicio;
    final fin = ventana.fin;
    final DateTime proxima;
    if (_sessionController.status == SessionStatus.ready &&
        ventana.programado &&
        inicio != null) {
      final aviso = inicio.subtract(const Duration(minutes: 2));
      proxima = ahora.isBefore(aviso)
          ? aviso
          : ahora.isBefore(inicio)
          ? inicio
          : ahora.add(const Duration(seconds: 10));
    } else if (_sessionController.status == SessionStatus.maintenance &&
        fin != null) {
      proxima = ahora.isBefore(fin)
          ? fin
          : ahora.add(const Duration(seconds: 10));
    } else {
      return;
    }
    _ventanaTimer = Timer(proxima.difference(ahora), () {
      if (!mounted || !SincronizacionAyuda.visible) return;
      setState(() {});
      _programarRevisionVentana();
      _revalidate();
    });
  }

  Widget _estudianteConAviso(Widget contenido) {
    final ventana = _sessionController.mantenimiento;
    final inicio = ventana?.inicio;
    final ahora = DateTime.now();
    final mostrar =
        ventana?.programado == true &&
        inicio != null &&
        inicio != _avisoDescartado &&
        !ahora.isBefore(inicio.subtract(const Duration(minutes: 2))) &&
        (ventana?.fin?.isAfter(ahora) ?? true);
    return Column(
      children: [
        if (mostrar)
          SafeArea(
            bottom: false,
            child: MaterialBanner(
              leading: const Icon(Icons.build_outlined),
              content: Text(
                textoAyuda(
                  'Mantenimiento programado · ${TimeFormatService.instance.formatInstant(context, inicio)}',
                  'Scheduled maintenance · ${TimeFormatService.instance.formatInstant(context, inicio)}',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _avisoDescartado = inicio),
                  child: Text(textoAyuda('Entendido', 'Dismiss')),
                ),
              ],
            ),
          ),
        Expanded(child: contenido),
      ],
    );
  }

  Future<int> _mensajesAyudaSuspendida() async {
    final ticket = _sessionController.captureTicket(requireReady: false);
    if (ticket == null ||
        _sessionController.status != SessionStatus.studentBlocked) {
      return 0;
    }
    final rpc = consultaAyudaSupabase(
      Supabase.instance.client,
      vigente: () =>
          _sessionController.status == SessionStatus.studentBlocked &&
          _sessionController.isCurrentTicket(ticket, requireReady: false),
    );
    final avisos = await ComunicacionesEstudiantiles(rpc).consultarAyuda();
    return avisos['total'] as int? ?? 0;
  }

  void _abrirAyudaRestringida(SessionStatus estado) {
    final ticket = _sessionController.captureTicket(requireReady: false);
    if (ticket == null) return;
    bool vigente() =>
        _sessionController.status == estado &&
        _sessionController.isCurrentTicket(ticket, requireReady: false);
    if (!vigente()) return;
    final simulado = widget.suspendedHelpRepository;
    final cliente = simulado == null ? Supabase.instance.client : null;
    final rpc = cliente == null
        ? null
        : consultaAyudaSupabase(cliente, vigente: vigente);
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CentroAyudaPage(
          repositorio: simulado ?? AyudaEstudiantilRpc(rpc!),
          adjuntos: cliente == null
              ? null
              : AdjuntosAyudaSupabase(cliente, rpc!, vigente: vigente),
          suspension: estado == SessionStatus.studentBlocked,
        ),
      ),
    );
  }

  Widget _panelVerificado() {
    final ticket = _sessionController.captureTicket(requireReady: false);
    if (ticket == null) return const SizedBox.shrink();
    bool vigente() =>
        _sessionController.status == SessionStatus.administrative &&
        _sessionController.isCurrentTicket(ticket, requireReady: false);
    final simulado = widget.panelRepository;
    final cliente = simulado == null ? Supabase.instance.client : null;
    final rpc = cliente == null
        ? null
        : consultaAyudaSupabase(cliente, vigente: vigente);
    Future<Object?> ejecutarIdentidad(DatosRpc datos) async {
      final usuario = FirebaseAuth.instance.currentUser;
      if (!vigente() || usuario?.uid != ticket.uid) {
        throw const OperacionIdentidadException('sesion_invalida');
      }
      final token = await usuario!.getIdToken();
      if (!vigente() || token == null) {
        throw const OperacionIdentidadException('sesion_invalida');
      }
      try {
        final respuesta = await cliente!.functions
            .invoke(
              'admin-identity',
              headers: {'Authorization': 'Bearer $token'},
              body: datos,
            )
            .timeout(const Duration(seconds: 55));
        if (!vigente()) {
          throw const OperacionIdentidadException('sesion_invalida');
        }
        return respuesta.data;
      } on FunctionException catch (error) {
        final datosError = error.details;
        final codigo = datosError is Map ? datosError['codigo'] : null;
        throw OperacionIdentidadException(
          codigo is String
              ? codigo
              : switch (error.status) {
                  401 => 'sesion_invalida',
                  404 => 'ejecutor_no_disponible',
                  429 => 'temporalmente_limitado',
                  _ => 'operacion_no_confirmada',
                },
        );
      } on TimeoutException {
        throw const OperacionIdentidadException('operacion_no_confirmada');
      }
    }

    return PanelAdministrativo(
      key: ValueKey((ticket.uid, ticket.generation)),
      contexto: _sessionController.contextoAdministrativo!,
      uid: cliente == null ? null : ticket.uid,
      correo: cliente == null ? null : FirebaseAuth.instance.currentUser?.email,
      correoVerificado: cliente == null
          ? null
          : FirebaseAuth.instance.currentUser?.emailVerified,
      repositorio:
          simulado ??
          PanelAdministrativoRpc(
            rpc!,
            identidad: ejecutarIdentidad,
            ejecutarMantenimiento: ejecutarIdentidad,
          ),
      adjuntos: cliente == null
          ? null
          : AdjuntosAyudaSupabase(cliente, rpc!, vigente: vigente),
      cerrarSesion: _sessionController.signOut,
    );
  }
}
