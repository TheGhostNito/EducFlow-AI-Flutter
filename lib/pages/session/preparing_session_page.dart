import 'mantenimiento_page.dart';

import 'package:flutter/material.dart';

import '../../models/contexto_administrativo.dart';

class PreparingSessionPage extends StatelessWidget {
  const PreparingSessionPage({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: const Color(0xFF5B5FEF),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Icon(
                    Icons.school_outlined,
                    color: Colors.white,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 26),
                const CircularProgressIndicator(color: Color(0xFF5B5FEF)),
                const SizedBox(height: 22),
                Text(
                  'Preparando tu espacio…',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: dark
                        ? const Color(0xFFF8FAFC)
                        : const Color(0xFF111827),
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Estamos cargando tu perfil y preferencias.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: dark
                        ? const Color(0xFFA9B1BF)
                        : const Color(0xFF6B7280),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SessionPreparationErrorPage extends StatefulWidget {
  const SessionPreparationErrorPage({
    super.key,
    required this.onRetry,
    required this.onSignOut,
    this.accessRestricted = false,
    this.estadoEstudiante,
    this.maintenance = false,
    this.maintenanceTitle,
    this.maintenanceDescription,
    this.maintenanceStart,
    this.maintenanceEnd,
    this.abrirAyuda,
  });

  final Future<void> Function() onRetry;
  final Future<void> Function() onSignOut;
  final bool accessRestricted;
  final EstadoAccesoEstudiante? estadoEstudiante;
  final bool maintenance;
  final String? maintenanceTitle;
  final String? maintenanceDescription;
  final DateTime? maintenanceStart;
  final DateTime? maintenanceEnd;
  final VoidCallback? abrirAyuda;

  @override
  State<SessionPreparationErrorPage> createState() =>
      _SessionPreparationErrorPageState();
}

class _SessionPreparationErrorPageState
    extends State<SessionPreparationErrorPage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      // La pantalla puede continuar en mantenimiento después de un reintento.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.maintenance) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 470),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: MantenimientoEstudiantil(
                  titulo: widget.maintenanceTitle,
                  descripcion: widget.maintenanceDescription,
                  inicio: widget.maintenanceStart,
                  fin: widget.maintenanceEnd,
                  reintentar: widget.onRetry,
                  cerrarSesion: widget.onSignOut,
                  abrirAyuda: widget.abrirAyuda,
                ),
              ),
            ),
          ),
        ),
      );
    }
    final english = Localizations.localeOf(context).languageCode == 'en';
    final (studentTitle, studentMessage) = switch (widget.estadoEstudiante) {
      EstadoAccesoEstudiante.bloqueado =>
        english
            ? (
                'Student account blocked',
                'Access to EducFlow AI is blocked for this account.',
              )
            : (
                'Cuenta de estudiante bloqueada',
                'El acceso a EducFlow AI está bloqueado para esta cuenta.',
              ),
      EstadoAccesoEstudiante.reautenticar =>
        english
            ? (
                'Sign in again',
                'Your account is active. Sign out and sign in again to continue.',
              )
            : (
                'Vuelve a iniciar sesión',
                'Tu cuenta está activa. Cierra sesión y vuelve a entrar para continuar.',
              ),
      null => (null, null),
    };
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.accessRestricted || studentTitle != null
                        ? Icons.lock_outline
                        : Icons.cloud_off_outlined,
                    size: 54,
                    color: const Color(0xFF5B5FEF),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    studentTitle ??
                        (widget.accessRestricted
                            ? 'Acceso administrativo restringido'
                            : 'No pudimos preparar tu sesión'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    studentMessage ??
                        (widget.accessRestricted
                            ? 'Tu cuenta administrativa no puede abrir el panel en este momento.'
                            : 'Revisa tu conexión e inténtalo nuevamente. No necesitas volver a escribir tus credenciales.'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  if (widget.estadoEstudiante !=
                      EstadoAccesoEstudiante.reautenticar)
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _busy ? null : () => _run(widget.onRetry),
                        child: Text(
                          studentTitle != null && english
                              ? 'Retry'
                              : 'Reintentar',
                        ),
                      ),
                    ),
                  TextButton(
                    onPressed: _busy ? null : () => _run(widget.onSignOut),
                    child: Text(
                      studentTitle != null && english
                          ? 'Sign out'
                          : 'Cerrar sesión',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
