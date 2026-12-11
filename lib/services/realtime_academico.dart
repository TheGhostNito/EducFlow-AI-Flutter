import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/auth/session_controller.dart';

/// Actualiza vistas académicas con sus lecturas normales cuando la publicación
/// deja de entregar DELETE. Nunca transporta filas ni usa una sesión anterior.
StreamSubscription<void>? observarRecargaAcademica(
  String uid,
  void Function() recargar,
) {
  if (!const bool.fromEnvironment('EDUFLOW_REALTIME_WITHOUT_DELETE')) {
    return null;
  }
  final sesion = SessionController.instance;
  final ticket = sesion.captureTicket();
  if (ticket == null || ticket.uid != uid) return null;
  return Stream<void>.periodic(const Duration(seconds: 45)).listen((_) {
    if (sesion.isCurrentTicket(ticket) &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      recargar();
    }
  });
}
