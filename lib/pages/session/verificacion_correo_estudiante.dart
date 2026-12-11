import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/auth/verificacion_correo.dart';
import '../../widgets/app_surface_card.dart';

class VerificacionCorreoEstudiante extends StatefulWidget {
  const VerificacionCorreoEstudiante({
    super.key,
    required this.uid,
    required this.verificacion,
    required this.cerrarSesion,
    required this.dashboardBuilder,
  });

  final String uid;
  final VerificacionCorreo verificacion;
  final Future<void> Function() cerrarSesion;
  final WidgetBuilder dashboardBuilder;

  @override
  State<VerificacionCorreoEstudiante> createState() =>
      _VerificacionCorreoEstudianteState();
}

class _VerificacionCorreoEstudianteState
    extends State<VerificacionCorreoEstudiante> {
  late final AppLifecycleListener _lifecycle;
  Timer? _revision;
  Timer? _confirmacion;
  late bool _requiereVerificacion;
  bool _comprobando = false;
  bool _sinConfirmar = false;
  bool _cerrando = false;
  bool _errorCierre = false;

  @override
  void initState() {
    super.initState();
    _requiereVerificacion = !widget.verificacion.puedeContinuar(widget.uid);
    widget.verificacion.addListener(_cambio);
    _lifecycle = AppLifecycleListener(
      onResume: _programarRevision,
      onInactive: _detenerRevision,
      onHide: _detenerRevision,
      onDetach: _detenerRevision,
    );
    _programarRevision();
  }

  void _programarRevision() {
    _detenerRevision();
    if (widget.verificacion.correoPendiente(widget.uid) == null) return;
    unawaited(widget.verificacion.actualizar(widget.uid));
    _revision = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(widget.verificacion.actualizar(widget.uid));
    });
  }

  void _detenerRevision() {
    _revision?.cancel();
    _revision = null;
  }

  void _cambio() {
    if (!mounted) return;
    if (widget.verificacion.puedeContinuar(widget.uid) && !_cerrando) {
      _detenerRevision();
      if (_requiereVerificacion && _confirmacion == null) {
        _confirmacion = Timer(const Duration(seconds: 1), () {
          _confirmacion = null;
          if (mounted && widget.verificacion.puedeContinuar(widget.uid)) {
            setState(() => _requiereVerificacion = false);
          }
        });
      }
    }
    setState(() {});
  }

  Future<void> _comprobar() async {
    if (_comprobando || _cerrando) return;
    setState(() {
      _comprobando = true;
      _sinConfirmar = false;
    });
    try {
      await widget.verificacion.actualizar(widget.uid);
    } finally {
      if (mounted) {
        setState(() {
          _comprobando = false;
          _sinConfirmar = !widget.verificacion.puedeContinuar(widget.uid);
        });
      }
    }
  }

  Future<void> _cerrarSesion() async {
    if (_cerrando) return;
    _detenerRevision();
    _confirmacion?.cancel();
    _confirmacion = null;
    setState(() {
      _cerrando = true;
      _errorCierre = false;
    });
    try {
      await widget.cerrarSesion();
    } catch (_) {
      if (mounted) setState(() => _errorCierre = true);
    } finally {
      if (mounted) {
        setState(() => _cerrando = false);
        _cambio();
        _programarRevision();
      }
    }
  }

  @override
  void dispose() {
    _detenerRevision();
    _confirmacion?.cancel();
    _lifecycle.dispose();
    widget.verificacion.removeListener(_cambio);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final servicio = widget.verificacion;
    final uid = widget.uid;
    final verificado = servicio.puedeContinuar(uid) && !_cerrando;
    if (verificado && !_requiereVerificacion) {
      return widget.dashboardBuilder(context);
    }
    final correo = servicio.correoPendiente(uid);
    final es = Localizations.localeOf(context).languageCode == 'es';
    String t(String espanol, String ingles) => es ? espanol : ingles;
    final tema = Theme.of(context);
    final estadoEnvio = switch (servicio.estado(uid)) {
      EstadoEnvioVerificacion.enviado => t(
        'Enlace enviado a',
        'Verification link sent to',
      ),
      EstadoEnvioVerificacion.espera => t(
        'Espera un minuto entre envíos.',
        'Wait one minute between emails.',
      ),
      EstadoEnvioVerificacion.limitado => t(
        'El reenvío está limitado temporalmente.',
        'Resending is temporarily limited.',
      ),
      EstadoEnvioVerificacion.error => t(
        'No pudimos enviar el enlace.',
        'We could not send the verification link.',
      ),
      null => t('Correo de tu cuenta', 'Your account email'),
    };
    final titulo = verificado
        ? t('¡Correo verificado!', 'Email verified!')
        : t('Verifica tu correo', 'Verify your email');
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: AppSurfaceCard(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        verificado
                            ? Icons.check_circle_outline
                            : Icons.mark_email_unread_outlined,
                        size: 54,
                        color: tema.colorScheme.primary,
                      ),
                      const SizedBox(height: 16),
                      Semantics(
                        liveRegion: verificado,
                        header: true,
                        child: Text(
                          titulo,
                          textAlign: TextAlign.center,
                          style: tema.textTheme.headlineSmall,
                        ),
                      ),
                      if (!verificado) ...[
                        const SizedBox(height: 12),
                        if (correo != null) ...[
                          Text(
                            servicio.enviando(uid)
                                ? t(
                                    'Enviando enlace a',
                                    'Sending verification link to',
                                  )
                                : estadoEnvio,
                            textAlign: TextAlign.center,
                          ),
                          Text(
                            correo,
                            textAlign: TextAlign.center,
                            style: tema.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            t(
                              'Abre el enlace de verificación en tu correo y vuelve a EducFlow AI.',
                              'Open the verification link in your email and return to EducFlow AI.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _comprobando
                                  ? t(
                                      'Comprobando la verificación…',
                                      'Checking verification…',
                                    )
                                  : _sinConfirmar
                                  ? t(
                                      'Todavía no detectamos la verificación.',
                                      'Verification has not been detected yet.',
                                    )
                                  : t(
                                      'Esperando confirmación…',
                                      'Waiting for confirmation…',
                                    ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _comprobando || _cerrando
                                ? null
                                : _comprobar,
                            child: Text(
                              t(
                                'Ya verifiqué mi correo',
                                'I verified my email',
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: servicio.enviando(uid) || _cerrando
                                ? null
                                : () => unawaited(servicio.enviar(uid)),
                            child: Text(t('Reenviar correo', 'Resend email')),
                          ),
                        ] else
                          Text(
                            t(
                              'No pudimos consultar el correo de esta sesión.',
                              'Could not read the email for this session.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        if (_errorCierre)
                          Text(
                            t(
                              'No pudimos cerrar la sesión.',
                              'Could not sign out.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        TextButton(
                          onPressed: _cerrando ? null : _cerrarSesion,
                          child: Text(t('Cerrar sesión', 'Sign out')),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
