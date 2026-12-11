import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../core/auth/session_controller.dart';
import '../models/asignatura.dart';
import '../models/evaluacion.dart';
import '../models/notificacion_app.dart';
import '../models/tarea.dart';
import 'asignaturas_service.dart';
import 'comunicaciones_estudiantiles_service.dart';
import 'evaluaciones_service.dart';
import 'notification_feed_service.dart';
import 'notification_state_service.dart';
import 'repositorio_panel_administrativo.dart';
import 'sincronizacion_ayuda.dart';
import 'tareas_service.dart';
import 'translation_service.dart';

class NotificationBadgeService extends ChangeNotifier
    with WidgetsBindingObserver {
  NotificationBadgeService._();

  static final NotificationBadgeService instance = NotificationBadgeService._();

  final FirebaseAuth _auth = FirebaseAuth.instance;

  final AsignaturasService _asignaturasService = AsignaturasService.instance;
  final TareasService _tareasService = TareasService.instance;
  final EvaluacionesService _evaluacionesService = EvaluacionesService.instance;
  final NotificationFeedService _feedService = NotificationFeedService.instance;
  final NotificationStateService _stateService =
      NotificationStateService.instance;

  StreamSubscription<void>? _subjectsSubscription;
  StreamSubscription<void>? _tasksSubscription;
  StreamSubscription<void>? _evaluationsSubscription;

  Timer? _debounce;

  bool _started = false;
  bool _refreshing = false;
  bool _refreshPending = false;
  String? _watchedUid;

  int _academicasSinLeer = 0;
  int _actividadesAyudaSinLeer = 0;
  bool _consultandoComunicaciones = false;
  final _comunicacionesVistas = <String, DateTime>{};
  bool _comunicacionesCargadas = false;
  List<NotificacionApp> _comunicaciones = const [];
  NotificacionApp? _avisoNuevo;

  List<NotificacionApp> get comunicaciones => _comunicaciones;
  int get actividadesAyudaSinLeer => _actividadesAyudaSinLeer;
  NotificacionApp? get avisoNuevo => _avisoNuevo;
  int get unreadCount =>
      _academicasSinLeer +
      ComunicacionesEstudiantiles.contarNoLeidas(
        _comunicaciones,
        _actividadesAyudaSinLeer,
      );

  bool get hasUnread => unreadCount > 0;

  void start() {
    if (_started) {
      return;
    }

    _started = true;

    WidgetsBinding.instance.addObserver(this);
    _stateService.addListener(_alCambiarLectura);
    TranslationService.instance.addListener(_actualizarComunicaciones);
    SessionController.instance.addListener(_onSessionChanged);
    _onSessionChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _started) {
      unawaited(refresh());
    }
  }

  void _onSessionChanged() {
    final session = SessionController.instance;
    final user = session.isReady ? _auth.currentUser : null;
    if (_watchedUid == user?.uid) return;
    _watchedUid = user?.uid;
    SincronizacionAyuda.instance.removeListener(_actualizarComunicaciones);
    _comunicaciones = const [];
    _actividadesAyudaSinLeer = 0;
    _avisoNuevo = null;
    _comunicacionesCargadas = false;
    _comunicacionesVistas.clear();
    _academicasSinLeer = 0;
    notifyListeners();
    if (user != null && SessionController.differentiatedSession) {
      SincronizacionAyuda.instance.addListener(_actualizarComunicaciones);
      unawaited(_actualizarComunicaciones());
    }
    _watchUser(user);
  }

  void _alCambiarLectura() {
    _scheduleRefresh();
    SincronizacionAyuda.instance.invalidar();
  }

  Future<void> _actualizarComunicaciones() async {
    final session = SessionController.instance;
    final ticket = session.captureTicket();
    if (!SessionController.differentiatedSession ||
        ticket == null ||
        ticket.uid != _watchedUid ||
        _consultandoComunicaciones) {
      return;
    }
    _consultandoComunicaciones = true;
    bool vigente() => session.isCurrentTicket(ticket);
    try {
      final rpc = consultaAyudaSupabase(
        Supabase.instance.client,
        vigente: vigente,
      );
      final resultado = await ComunicacionesEstudiantiles(
        rpc,
      ).consultarConConteoAyuda(espanol: TranslationService.instance.isSpanish);
      final estados = await _stateService.obtenerEstados();
      if (!vigente()) return;
      final lista = [
        for (final aviso in resultado.avisos)
          if (ComunicacionesEstudiantiles.esAvisoAyuda(aviso))
            aviso
          else if (estados[aviso.id]?.ocultada != true)
            aviso.copyWith(leida: estados[aviso.id]?.leida ?? false),
      ];
      NotificacionApp? nuevo;
      for (final aviso in lista) {
        final anterior = _comunicacionesVistas[aviso.id];
        _comunicacionesVistas[aviso.id] = aviso.fechaEvento;
        if (_comunicacionesCargadas &&
            !aviso.leida &&
            (anterior == null || aviso.fechaEvento.isAfter(anterior)) &&
            (nuevo == null || aviso.fechaEvento.isAfter(nuevo.fechaEvento))) {
          nuevo = aviso;
        }
      }
      _comunicacionesCargadas = true;
      if (nuevo == null &&
          _actividadesAyudaSinLeer == resultado.actividadesAyuda &&
          _mismasComunicaciones(lista)) {
        return;
      }
      _comunicaciones = List.unmodifiable(lista);
      _actividadesAyudaSinLeer = resultado.actividadesAyuda;
      if (nuevo != null) _avisoNuevo = nuevo;
      notifyListeners();
    } catch (_) {
      // Una interrupción mantiene la última lista confirmada.
    } finally {
      _consultandoComunicaciones = false;
    }
  }

  bool _mismasComunicaciones(List<NotificacionApp> lista) {
    if (lista.length != _comunicaciones.length) return false;
    return lista.indexed.every((entrada) {
      final (indice, actual) = entrada;
      final anterior = _comunicaciones[indice];
      return anterior.id == actual.id &&
          anterior.leida == actual.leida &&
          anterior.grupo == actual.grupo &&
          anterior.fechaEvento == actual.fechaEvento &&
          anterior.titulo == actual.titulo &&
          anterior.mensaje == actual.mensaje;
    });
  }

  Future<void> refresh() async {
    final User? user = _auth.currentUser;
    final session = SessionController.instance;
    final ticket = session.captureTicket();

    if (user == null || ticket == null || ticket.uid != user.uid) {
      _setUnreadCount(0);
      return;
    }

    if (_refreshing) {
      _refreshPending = true;
      return;
    }

    _refreshing = true;

    try {
      final List<dynamic> resultados = await Future.wait([
        _asignaturasService.obtenerTodas(),
        _tareasService.obtenerTodas(),
        _evaluacionesService.obtenerTodas(),
        _stateService.obtenerEstados(),
      ]);
      if (!session.isCurrentTicket(ticket)) {
        return;
      }

      final List<Asignatura> asignaturas = resultados[0] as List<Asignatura>;

      final List<Tarea> tareas = resultados[1] as List<Tarea>;

      final List<Evaluacion> evaluaciones = resultados[2] as List<Evaluacion>;

      final Map<String, EstadoNotificacionApp> estados =
          resultados[3] as Map<String, EstadoNotificacionApp>;

      // El idioma no cambia los IDs ni el estado de lectura.
      // Solo necesitamos generar exactamente el mismo feed académico.
      final List<NotificacionApp> generadas = _feedService.generar(
        asignaturas: asignaturas,
        tareas: tareas,
        evaluaciones: evaluaciones,
        spanish: true,
      );

      final List<NotificacionApp> visibles = _stateService.aplicarEstados(
        notificaciones: generadas,
        estados: estados,
      );

      final int cantidad = visibles.where((n) => !n.leida).length;

      if (session.isCurrentTicket(ticket)) {
        _setUnreadCount(cantidad);
      }
    } catch (_) {
      // Si hay un error temporal de red conservamos el último
      // contador conocido para evitar que el badge parpadee.
    } finally {
      _refreshing = false;

      if (_refreshPending) {
        _refreshPending = false;
        unawaited(refresh());
      }
    }
  }

  void _watchUser(User? user) {
    _debounce?.cancel();

    unawaited(_subjectsSubscription?.cancel());
    _subjectsSubscription = null;
    unawaited(_tasksSubscription?.cancel());
    _tasksSubscription = null;
    unawaited(_evaluationsSubscription?.cancel());
    _evaluationsSubscription = null;

    if (user == null) {
      _setUnreadCount(0);
      return;
    }

    _subjectsSubscription = _asignaturasService.observarCambios().listen(
      (_) => _scheduleRefresh(),
      onError: (_) {
        // Realtime puede reconectarse sin borrar el último contador visible.
      },
    );
    _tasksSubscription = _tareasService.observarCambios().listen(
      (_) => _scheduleRefresh(),
      onError: (_) {
        // Realtime puede reconectarse sin borrar el último contador visible.
      },
    );
    _evaluationsSubscription = _evaluacionesService.observarCambios().listen(
      (_) => _scheduleRefresh(),
      onError: (_) {
        // Realtime puede reconectarse sin borrar el último contador visible.
      },
    );
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _debounce?.cancel();

    _debounce = Timer(const Duration(milliseconds: 180), () {
      unawaited(refresh());
    });
  }

  void _setUnreadCount(int value) {
    final int limpio = value < 0 ? 0 : value;

    if (_academicasSinLeer == limpio) {
      return;
    }

    _academicasSinLeer = limpio;
    notifyListeners();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _stateService.removeListener(_alCambiarLectura);
    TranslationService.instance.removeListener(_actualizarComunicaciones);
    SincronizacionAyuda.instance.removeListener(_actualizarComunicaciones);
    SessionController.instance.removeListener(_onSessionChanged);
    unawaited(_subjectsSubscription?.cancel());
    _subjectsSubscription = null;
    unawaited(_tasksSubscription?.cancel());
    _tasksSubscription = null;
    unawaited(_evaluationsSubscription?.cancel());
    _evaluationsSubscription = null;

    super.dispose();
  }
}
