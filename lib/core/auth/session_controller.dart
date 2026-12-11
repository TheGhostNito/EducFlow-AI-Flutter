import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, Supabase;

import '../../models/contexto_administrativo.dart';
import '../../services/ai_chat_session_store.dart';
import '../../services/repositorio_contexto_administrativo.dart';
import '../../services/session_preparation_service.dart';
import '../../services/home_preferences_service.dart';
import '../../services/theme_service.dart';
import '../../services/time_format_service.dart';
import '../../services/translation_service.dart';
import '../../services/user_preferences_service.dart';
import '../config/app_environment_config.dart';

enum SessionStatus {
  unauthenticated,
  preparing,
  ready,
  administrative,
  restricted,
  studentBlocked,
  studentReauthentication,
  maintenance,
  error,
}

class EstadoMantenimiento {
  const EstadoMantenimiento(
    this.activo, {
    this.titulo,
    this.descripcion,
    this.inicio,
    this.fin,
    this.programado = false,
  });
  final bool activo;
  final bool programado;
  final String? titulo;
  final String? descripcion;
  final DateTime? inicio;
  final DateTime? fin;
}

class SessionUserIdentity {
  const SessionUserIdentity({
    required this.uid,
    required this.email,
    required this.displayName,
  });

  factory SessionUserIdentity.fromFirebase(User user) {
    return SessionUserIdentity(
      uid: user.uid,
      email: user.email,
      displayName: user.displayName,
    );
  }

  final String uid;
  final String? email;
  final String? displayName;
}

class RegistrationSessionData {
  const RegistrationSessionData({
    required this.name,
    required this.email,
    required this.language,
    required this.theme,
  });

  final String name;
  final String email;
  final String language;
  final String theme;
}

@immutable
class SessionTicket {
  const SessionTicket({required this.uid, required this.generation});

  final String uid;
  final int generation;
}

typedef SessionValidityGuard = bool Function();
typedef SessionPreparation = Future<void> Function(
  SessionUserIdentity user,
  RegistrationSessionData? registration,
  SessionValidityGuard isValid,
);

class SessionController extends ChangeNotifier {
  SessionController({
    required this.currentUserProvider,
    required Stream<SessionUserIdentity?> authChanges,
    required this.sessionPreparation,
    required this.signOutAction,
    this.afterSignOut,
    this.contextRepository,
    this.prepareIdentity,
    Stream<SessionUserIdentity?>? tokenChanges,
    this.onAccessLost,
    this.checkMaintenance,
    this.accessChanges,
  }) {
    assert(contextRepository == null || prepareIdentity != null);
    _authSubscription = authChanges.listen(_handleAuthChange);
    _tokenSubscription = tokenChanges?.listen((user) {
      if (user?.uid == _activeUid) unawaited(revalidateAccess());
    });
    scheduleMicrotask(() => _handleAuthChange(currentUserProvider()));
  }

  static const differentiatedSession = bool.fromEnvironment(
    'EDUFLOW_DIFFERENTIATED_SESSION',
  );

  static final SessionController instance = SessionController(
    currentUserProvider: () {
      final user = FirebaseAuth.instance.currentUser;
      return user == null ? null : SessionUserIdentity.fromFirebase(user);
    },
    authChanges: FirebaseAuth.instance.authStateChanges().map(
      (user) => user == null ? null : SessionUserIdentity.fromFirebase(user),
    ),
    sessionPreparation: differentiatedSession
        ? SessionPreparationService.instance.prepareStudent
        : SessionPreparationService.instance.prepare,
    prepareIdentity: differentiatedSession
        ? SessionPreparationService.instance.ensureRole
        : null,
    contextRepository: differentiatedSession
        ? ContextoAdministrativoSupabase(Supabase.instance.client)
        : null,
    tokenChanges: differentiatedSession
        ? FirebaseAuth.instance.idTokenChanges().map(
            (user) =>
                user == null ? null : SessionUserIdentity.fromFirebase(user),
          )
        : null,
    onAccessLost: _clearProtectedState,
    accessChanges: differentiatedSession
        ? (uid) => FirebaseFirestore.instance
              .collection('educflowAccesoEstudiantil')
              .doc(uid)
              .snapshots()
              .where((event) => !event.metadata.isFromCache)
              .map((_) {})
        : null,
    checkMaintenance: differentiatedSession ? _checkBackendMaintenance : null,
    signOutAction: FirebaseAuth.instance.signOut,
    afterSignOut: () async {
      UserPreferencesService.instance.clearMemoryCache();
      HomePreferencesService.instance.clearMemoryCache();
      ThemeService.instance.resetForSignedOutUser();
      TranslationService.instance.resetForSignedOutUser();
      await TimeFormatService.instance.resetForSignedOutUser();
    },
  );

  @visibleForTesting
  final SessionUserIdentity? Function() currentUserProvider;
  @visibleForTesting
  final SessionPreparation sessionPreparation;
  @visibleForTesting
  final Future<void> Function() signOutAction;
  @visibleForTesting
  final Future<void> Function()? afterSignOut;
  final RepositorioContextoAdministrativo? contextRepository;
  final EnsureSessionRole? prepareIdentity;
  final Future<void> Function(String uid)? onAccessLost;
  final Future<EstadoMantenimiento> Function()? checkMaintenance;
  final Stream<void> Function(String uid)? accessChanges;

  StreamSubscription<SessionUserIdentity?>? _authSubscription;
  StreamSubscription<SessionUserIdentity?>? _tokenSubscription;
  StreamSubscription<void>? _accessSubscription;
  SessionStatus _status = SessionStatus.unauthenticated;
  ContextoAdministrativo? _contexto;
  EstadoMantenimiento? _mantenimiento;
  Future<void>? _revalidating;
  Object? _error;
  String? _activeUid;
  int _generation = 0;
  bool _authenticationInProgress = false;
  RegistrationSessionData? _registrationData;
  String? _registrationUid;
  int? _registrationGeneration;
  void Function(bool ready)? _preparationResultAction;
  String? _preparationResultUid;
  int? _preparationResultGeneration;
  Future<void>? _activePreparation;
  String? _activePreparationUid;
  int? _activePreparationGeneration;

  SessionStatus get status => _status;
  Object? get error => _error;
  String? get activeUid => _activeUid;
  bool get isReady => _status == SessionStatus.ready;
  ContextoAdministrativo? get contextoAdministrativo => _contexto;
  EstadoMantenimiento? get mantenimiento => _mantenimiento;

  SessionTicket? captureTicket({bool requireReady = true}) {
    final uid = _activeUid;
    if (uid == null || (requireReady && !isReady)) {
      return null;
    }
    return SessionTicket(uid: uid, generation: _generation);
  }

  bool isCurrentTicket(SessionTicket ticket, {bool requireReady = true}) {
    return _activeUid == ticket.uid &&
        _generation == ticket.generation &&
        currentUserProvider()?.uid == ticket.uid &&
        (!requireReady || isReady);
  }

  Future<T> authenticate<T>({
    required Future<T> Function() operation,
    RegistrationSessionData? registration,
    void Function(bool ready)? onPreparationResult,
  }) async {
    if (_authenticationInProgress) {
      throw StateError('Ya existe una autenticación en curso.');
    }

    _authenticationInProgress = true;

    try {
      final result = await operation();
      final user = currentUserProvider();

      if (user == null) {
        throw StateError('Firebase no entregó el usuario autenticado.');
      }

      _adoptUser(user);
      if (registration != null) {
        _registrationData = registration;
        _registrationUid = user.uid;
        _registrationGeneration = _generation;
      }
      _preparationResultAction = onPreparationResult;
      _preparationResultUid = user.uid;
      _preparationResultGeneration = _generation;
      await requestPreparation();
      return result;
    } catch (_) {
      if (currentUserProvider() == null) {
        _clearRegistrationData();
        _clearPreparationResultAction();
      }
      rethrow;
    } finally {
      _authenticationInProgress = false;

      final user = currentUserProvider();
      if (user != null && _status == SessionStatus.preparing) {
        unawaited(requestPreparation());
      }
    }
  }

  Future<void> requestPreparation() {
    final user = currentUserProvider();

    if (user == null) {
      _setUnauthenticated();
      return Future<void>.value();
    }

    _adoptUser(user);
    final uid = user.uid;
    final generation = _generation;

    final current = _activePreparation;
    if (current != null &&
        _activePreparationUid == uid &&
        _activePreparationGeneration == generation) {
      return current;
    }

    _setState(SessionStatus.preparing);

    final future = _runPreparation(user, generation);
    _activePreparation = future;
    _activePreparationUid = uid;
    _activePreparationGeneration = generation;

    return future.whenComplete(() {
      if (identical(_activePreparation, future)) {
        _activePreparation = null;
        _activePreparationUid = null;
        _activePreparationGeneration = null;
      }
    });
  }

  Future<void> retry() => requestPreparation();

  Future<void> revalidateAccess() async {
    final repository = contextRepository;
    final ticket = captureTicket(requireReady: false);
    if (repository == null ||
        ticket == null ||
        (_status != SessionStatus.ready &&
            _status != SessionStatus.administrative &&
            _status != SessionStatus.maintenance &&
            _status != SessionStatus.studentBlocked &&
            _status != SessionStatus.studentReauthentication) ||
        _authenticationInProgress) {
      return;
    }
    final pending = _revalidating;
    if (pending != null) return pending;

    final future = _refreshContext(repository, ticket);
    _revalidating = future;
    try {
      await future;
    } finally {
      if (identical(_revalidating, future)) _revalidating = null;
    }
  }

  Future<void> _refreshContext(
    RepositorioContextoAdministrativo repository,
    SessionTicket ticket,
  ) async {
    try {
      bool vigente() => isCurrentTicket(ticket, requireReady: false);
      final user = currentUserProvider();
      if (user == null || user.uid != ticket.uid) return;
      final eraAdministrador = _contexto?.esEstudiante == false;
      if (eraAdministrador) {
        await prepareIdentity!(user, vigente);
        if (!vigente()) return;
      }
      final context = await repository.obtener(ticket.uid);
      if (!isCurrentTicket(ticket, requireReady: false)) return;
      if (_contexto?.esEstudiante == false && context.esEstudiante) {
        throw const FormatException('La identidad administrativa cambió.');
      }
      if (context.esEstudiante) {
        final restringido = _estadoRestringidoEstudiante(context);
        if (restringido != null) {
          final cambioSuspension =
              _contexto?.suspension?.datosVisibles !=
              context.suspension?.datosVisibles;
          _contexto = context;
          if (_status != restringido) {
            _invalidateActiveWork();
            _activeUid = ticket.uid;
            _setState(restringido);
            await _discardProtectedState(ticket.uid);
          } else if (cambioSuspension) {
            notifyListeners();
          }
          return;
        }
        if (_status == SessionStatus.studentBlocked ||
            _status == SessionStatus.studentReauthentication) {
          await requestPreparation();
          return;
        }
        final maintenance = await checkMaintenance?.call();
        if (!isCurrentTicket(ticket, requireReady: false)) return;
        if (maintenance?.activo == true && _status == SessionStatus.ready) {
          _invalidateActiveWork();
          _activeUid = ticket.uid;
          _mantenimiento = maintenance;
          _setState(SessionStatus.maintenance);
          await _discardProtectedState(ticket.uid);
        } else if (_status == SessionStatus.maintenance) {
          if (maintenance?.activo != true) {
            await requestPreparation();
          } else if (_mantenimiento?.descripcion != maintenance?.descripcion ||
              _mantenimiento?.fin != maintenance?.fin) {
            _mantenimiento = maintenance;
            notifyListeners();
          }
        } else if (_status == SessionStatus.ready &&
            (_mantenimiento?.programado != maintenance?.programado ||
                _mantenimiento?.inicio != maintenance?.inicio ||
                _mantenimiento?.fin != maintenance?.fin ||
                _mantenimiento?.titulo != maintenance?.titulo ||
                _mantenimiento?.descripcion != maintenance?.descripcion)) {
          _mantenimiento = maintenance;
          notifyListeners();
        }
        return;
      }

      if (!eraAdministrador && context.puedeEntrar) {
        await prepareIdentity!(user, vigente);
        if (!vigente()) return;
      }
      final previous = _status;
      if (previous == SessionStatus.ready || !context.puedeEntrar) {
        _invalidateActiveWork();
        _activeUid = ticket.uid;
      }
      _contexto = context;
      _setState(
        context.puedeEntrar
            ? SessionStatus.administrative
            : SessionStatus.restricted,
      );
      if (previous == _status) notifyListeners();
      if (previous == SessionStatus.ready || !context.puedeEntrar) {
        await _discardProtectedState(ticket.uid);
      }
    } catch (error) {
      if (!isCurrentTicket(ticket, requireReady: false)) return;
      _invalidateActiveWork();
      _activeUid = ticket.uid;
      _error = error;
      _setState(SessionStatus.error, clearError: false);
      await _discardProtectedState(ticket.uid);
    }
  }

  Future<void> _discardProtectedState(String uid) async {
    try {
      await onAccessLost?.call(uid);
    } catch (_) {
      if (kDebugMode) debugPrint('No se pudo limpiar el estado de sesión.');
    }
  }

  static Future<void> _clearProtectedState(String uid) async {
    AiChatSessionStore.instance.clearUser(uid);
    UserPreferencesService.instance.clearMemoryCache();
    HomePreferencesService.instance.clearMemoryCache();
    await Supabase.instance.client.removeAllChannels();
  }

  static Future<EstadoMantenimiento> _checkBackendMaintenance() =>
      consultarEstadoMantenimiento(
        () => Supabase.instance.client
            .rpc<Object?>('app_estado_estudiante')
            .timeout(const Duration(seconds: 8)),
        entorno: AppEnvironmentConfig.environment,
        contratoAnterior: const bool.fromEnvironment(
          'EDUFLOW_TESTING_LEGACY_MAINTENANCE_RPC',
        ),
      );

  @visibleForTesting
  static Future<EstadoMantenimiento> consultarEstadoMantenimiento(
    Future<Object?> Function() consultar, {
    required EducFlowEnvironment entorno,
    bool contratoAnterior = false,
  }) async {
    try {
      final response = await consultar();
      if (response is Map && response['mantenimiento_activo'] is bool) {
        return EstadoMantenimiento(
          response['mantenimiento_activo'] as bool,
          titulo: response['titulo'] as String?,
          descripcion: response['descripcion'] as String?,
          inicio: DateTime.tryParse(response['inicio'] as String? ?? ''),
          fin: DateTime.tryParse(response['fin'] as String? ?? ''),
          programado: response['programado'] == true,
        );
      }
      throw const FormatException('Estado operativo inválido.');
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202' &&
          entorno == EducFlowEnvironment.testing &&
          contratoAnterior) {
        return const EstadoMantenimiento(false);
      }
      rethrow;
    }
  }

  Future<void> signOut() async {
    final previousUser = currentUserProvider();
    final wasReady = _status == SessionStatus.ready;
    _clearPreparationResultAction();
    _invalidateActiveWork();
    if (contextRepository != null) _setState(SessionStatus.preparing);

    try {
      await signOutAction();
      _clearRegistrationData();
      if (contextRepository != null && previousUser != null) {
        await _discardProtectedState(previousUser.uid);
      }
      await afterSignOut?.call();
      _setUnauthenticated();
    } catch (_) {
      final user = currentUserProvider() ?? previousUser;
      if (user != null) {
        if (wasReady && contextRepository == null) {
          _activeUid = user.uid;
          _setState(SessionStatus.ready);
        } else if (contextRepository != null && user.uid == previousUser?.uid) {
          _activeUid = user.uid;
          await requestPreparation();
        } else {
          _adoptUser(user);
          await requestPreparation();
        }
      }
      rethrow;
    }
  }

  Future<void> _runPreparation(SessionUserIdentity user, int generation) async {
    bool isValid() {
      return _generation == generation &&
          _activeUid == user.uid &&
          currentUserProvider()?.uid == user.uid;
    }

    try {
      final repository = contextRepository;
      if (repository != null) {
        await prepareIdentity!(user, isValid);
        if (!isValid()) return;
        final context = await repository.obtener(user.uid);
        if (!isValid()) return;
        if (_contexto?.esEstudiante == false && context.esEstudiante) {
          throw const FormatException('La identidad administrativa cambió.');
        }
        _contexto = context;
        final restringido = _estadoRestringidoEstudiante(context);
        if (restringido != null) {
          _clearRegistrationData();
          _setState(restringido);
          _notifyPreparationResult(user.uid, generation, ready: false);
          return;
        }
        if (!context.esEstudiante) {
          _clearRegistrationData();
          _setState(
            context.puedeEntrar
                ? SessionStatus.administrative
                : SessionStatus.restricted,
          );
          _notifyPreparationResult(
            user.uid,
            generation,
            ready: context.puedeEntrar,
          );
          return;
        }
        final maintenance = await checkMaintenance?.call();
        if (!isValid()) return;
        _mantenimiento = maintenance;
        if (maintenance?.activo == true) {
          _setState(SessionStatus.maintenance);
          _notifyPreparationResult(user.uid, generation, ready: false);
          return;
        }
      }
      final registration =
          _registrationUid == user.uid && _registrationGeneration == generation
          ? _registrationData
          : null;
      await sessionPreparation(user, registration, isValid);

      if (!isValid()) {
        return;
      }

      if (_registrationUid == user.uid &&
          _registrationGeneration == generation) {
        _clearRegistrationData();
      }
      _setState(SessionStatus.ready);
      _notifyPreparationResult(user.uid, generation, ready: true);
    } catch (error) {
      if (!isValid()) {
        return;
      }

      _notifyPreparationResult(user.uid, generation, ready: false);
      _error = error;
      _setState(SessionStatus.error, clearError: false);
    }
  }

  void _handleAuthChange(SessionUserIdentity? user) {
    if (user == null) {
      _setUnauthenticated();
      return;
    }

    _adoptUser(user);

    if (_authenticationInProgress) {
      _setState(SessionStatus.preparing);
      return;
    }

    if (_status != SessionStatus.ready &&
        _status != SessionStatus.administrative &&
        _status != SessionStatus.restricted &&
        _status != SessionStatus.studentBlocked &&
        _status != SessionStatus.studentReauthentication &&
        _status != SessionStatus.maintenance) {
      unawaited(requestPreparation());
    }
  }

  void _adoptUser(SessionUserIdentity user) {
    if (_activeUid == user.uid) {
      return;
    }

    final previousUid = _activeUid;
    _clearRegistrationData();
    _clearPreparationResultAction();
    _invalidateActiveWork();
    _contexto = null;
    _activeUid = user.uid;
    _accessSubscription?.cancel();
    _accessSubscription = accessChanges
        ?.call(user.uid)
        .listen(
          (_) {
            if (_activeUid == user.uid) unawaited(revalidateAccess());
          },
          onError: (Object _) {
            // La revalidación periódica sigue disponible si falla la suscripción.
          },
        );
    _setState(SessionStatus.preparing);
    if (contextRepository != null && previousUid != null) {
      unawaited(_discardProtectedState(previousUid));
    }
  }

  void _invalidateActiveWork() {
    _mantenimiento = null;
    _generation += 1;
    _activeUid = null;
    _activePreparation = null;
    _activePreparationUid = null;
    _activePreparationGeneration = null;
    _revalidating = null;
  }

  void _setUnauthenticated() {
    _accessSubscription?.cancel();
    _accessSubscription = null;
    if (_activeUid != null || _status != SessionStatus.unauthenticated) {
      _invalidateActiveWork();
    }
    _clearRegistrationData();
    _clearPreparationResultAction();
    _contexto = null;
    _setState(SessionStatus.unauthenticated);
  }

  SessionStatus? _estadoRestringidoEstudiante(
    ContextoAdministrativo contexto,
  ) => switch (contexto.estadoEstudiante) {
    EstadoAccesoEstudiante.bloqueado => SessionStatus.studentBlocked,
    EstadoAccesoEstudiante.reautenticar =>
      SessionStatus.studentReauthentication,
    null => null,
  };

  void _clearRegistrationData() {
    _registrationData = null;
    _registrationUid = null;
    _registrationGeneration = null;
  }

  void _notifyPreparationResult(
    String uid,
    int generation, {
    required bool ready,
  }) {
    if (_preparationResultUid != uid ||
        _preparationResultGeneration != generation) {
      return;
    }
    final action = _preparationResultAction;
    _preparationResultAction = null;
    _preparationResultUid = null;
    _preparationResultGeneration = null;
    action?.call(ready);
  }

  void _clearPreparationResultAction() {
    _preparationResultAction = null;
    _preparationResultUid = null;
    _preparationResultGeneration = null;
  }

  void _setState(SessionStatus value, {bool clearError = true}) {
    final changed = _status != value || (clearError && _error != null);
    _status = value;
    if (clearError) {
      _error = null;
    }
    if (changed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _tokenSubscription?.cancel();
    _accessSubscription?.cancel();
    super.dispose();
  }
}
