import 'dart:async';

import 'package:flutter/widgets.dart';

/// Reconcilia las vistas con los RPC autorizados mientras la app esté visible.
/// Las tablas privadas de Ayuda permanecen fuera de la publicación Realtime.
class SincronizacionAyuda extends ChangeNotifier with WidgetsBindingObserver {
  SincronizacionAyuda._();

  static final instance = SincronizacionAyuda._();
  static const intervalo = Duration(seconds: 5);

  Timer? _periodico;
  Timer? _pendiente;

  static bool get visible => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      WidgetsBinding.instance.addObserver(this);
      _programar();
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    WidgetsBinding.instance.removeObserver(this);
    _periodico?.cancel();
    _periodico = null;
    _pendiente?.cancel();
    _pendiente = null;
  }

  void _programar() {
    if (visible) {
      _periodico ??= Timer.periodic(intervalo, (_) => invalidar());
    } else {
      _periodico?.cancel();
      _periodico = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _programar();
    invalidar();
  }

  void invalidar() {
    if (!hasListeners || !visible) return;
    _pendiente ??= Timer(Duration.zero, () {
      _pendiente = null;
      if (visible) notifyListeners();
    });
  }
}
