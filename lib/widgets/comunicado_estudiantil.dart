import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/auth/session_controller.dart';
import '../models/notificacion_app.dart';
import '../pages/ayuda/formulario_ayuda.dart';
import '../services/comunicaciones_estudiantiles_service.dart';
import '../services/notification_state_service.dart';
import '../services/repositorio_panel_administrativo.dart';
import 'app_surface_card.dart';

class ComunicadoEstudiantilDialog extends StatelessWidget {
  const ComunicadoEstudiantilDialog({
    super.key,
    required this.titulo,
    required this.contenido,
    this.onEntendido,
    this.onDescartar,
  });

  final String titulo;
  final String contenido;
  final VoidCallback? onEntendido;
  final VoidCallback? onDescartar;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final colores = tema.colorScheme;
    return Dialog(
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: AppSurfaceCard(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: colores.primaryContainer,
                      child: Icon(
                        Icons.campaign_outlined,
                        color: colores.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('EducFlow AI'),
                          Text(
                            textoAyuda(
                              'Comunicado oficial',
                              'Official announcement',
                            ),
                            style: tema.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: textoAyuda('Descartar', 'Dismiss'),
                      onPressed:
                          onDescartar ?? () => Navigator.pop(context, false),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  titulo,
                  style: tema.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                SelectableText(contenido),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: onEntendido ?? () => Navigator.pop(context, true),
                  child: Text(textoAyuda('Entendido', 'Got it')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Consulta con el ticket de la sesión estudiantil, incluso con perfil incompleto.
class ComunicadosEstudiantiles extends StatefulWidget {
  const ComunicadosEstudiantiles({super.key, required this.child});

  final Widget child;

  @override
  State<ComunicadosEstudiantiles> createState() =>
      _ComunicadosEstudiantilesState();
}

class _ComunicadosEstudiantilesState extends State<ComunicadosEstudiantiles> {
  final _almacen = SharedPreferencesAsync();
  final _vistos = <String>{};
  Timer? _timer;
  AppLifecycleListener? _ciclo;
  DialogRoute<bool>? _presentacion;
  String? _visible;
  bool _consultando = false;
  bool _retirado = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _consultar());
    _ciclo = AppLifecycleListener(onResume: _consultar);
    WidgetsBinding.instance.addPostFrameCallback((_) => _consultar());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ciclo?.dispose();
    super.dispose();
  }

  Future<void> _consultar() async {
    if (!mounted || _consultando) {
      return;
    }
    final fase = WidgetsBinding.instance.lifecycleState;
    if (fase != null && fase != AppLifecycleState.resumed) return;
    final sesion = SessionController.instance;
    final ticket = sesion.captureTicket();
    if (ticket == null) return;
    bool vigente() => mounted && sesion.isCurrentTicket(ticket);
    _consultando = true;
    List<NotificacionApp> lista = const [];
    NotificacionApp? siguiente;
    try {
      final servicio = ComunicacionesEstudiantiles(
        consultaAyudaSupabase(Supabase.instance.client, vigente: vigente),
      );
      lista = await servicio.comunicados();
      if (!mounted || !vigente()) return;
      if (_visible case final id?) {
        if (!lista.any((comunicado) => comunicado.id == id)) {
          final ruta = _presentacion;
          if (ruta != null && ruta.isActive) {
            _retirado = true;
            ruta.navigator?.removeRoute(ruta);
          }
        }
        return;
      }
      if (ModalRoute.of(context)?.isCurrent != true) return;
      final clave = 'comunicados.vistos.${ticket.uid}';
      _vistos.addAll(await _almacen.getStringList(clave) ?? const []);
      try {
        final estados = await NotificationStateService.instance
            .obtenerEstados();
        for (final comunicado in lista) {
          if (estados.containsKey('emergente-${comunicado.id}')) {
            _vistos.add(comunicado.id);
          }
        }
      } catch (_) {
        // Si la sincronización falla, el dispositivo conserva sus confirmaciones.
      }
      siguiente = lista
          .where((comunicado) => !_vistos.contains(comunicado.id))
          .firstOrNull;
    } catch (_) {
      return;
    } finally {
      _consultando = false;
    }
    if (!mounted ||
        !vigente() ||
        _visible != null ||
        ModalRoute.of(context)?.isCurrent != true ||
        siguiente == null) {
      return;
    }
    final comunicado = siguiente;
    final ruta = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ComunicadoEstudiantilDialog(
        titulo: comunicado.titulo,
        contenido: comunicado.mensaje,
      ),
    );
    _retirado = false;
    _visible = comunicado.id;
    _presentacion = ruta;
    final resultado = await Navigator.of(context).push(ruta);
    _visible = null;
    _presentacion = null;
    if (!mounted || !vigente() || _retirado) return;
    _vistos.add(comunicado.id);
    try {
      await _almacen.setStringList(
        'comunicados.vistos.${ticket.uid}',
        _vistos.toList(),
      );
    } catch (_) {
      // Se conserva en memoria mientras la sesión siga abierta.
    }
    if (!mounted || !vigente()) return;
    try {
      await NotificationStateService.instance.marcarLeida(
        notificationId: 'emergente-${comunicado.id}',
        leida: resultado == true,
      );
    } catch (_) {
      // La copia local evita repetir el diálogo cuando el servidor no responde.
    }
    if (vigente()) unawaited(_consultar());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
