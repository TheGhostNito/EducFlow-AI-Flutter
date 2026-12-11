import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/time_format_service.dart';
import '../../services/translation_service.dart';
import '../../widgets/app_surface_card.dart';

String tituloMantenimiento(bool espanol) => espanol
    ? 'EducFlow AI se encuentra en mantenimiento'
    : 'EducFlow AI is undergoing maintenance';

String descripcionMantenimiento(bool espanol) => espanol
    ? 'Estamos realizando mejoras para ofrecerte una mejor experiencia. Gracias por tu paciencia'
    : 'We are making improvements to give you a better experience. Thank you for your patience';

class MantenimientoEstudiantil extends StatefulWidget {
  const MantenimientoEstudiantil({
    super.key,
    this.titulo,
    this.descripcion,
    this.inicio,
    this.fin,
    this.reintentar,
    this.cerrarSesion,
    this.abrirAyuda,
  });

  final String? titulo;
  final String? descripcion;
  final DateTime? inicio;
  final DateTime? fin;
  final Future<void> Function()? reintentar;
  final Future<void> Function()? cerrarSesion;
  final VoidCallback? abrirAyuda;

  @override
  State<MantenimientoEstudiantil> createState() =>
      _MantenimientoEstudiantilState();
}

class _MantenimientoEstudiantilState extends State<MantenimientoEstudiantil> {
  Timer? _reloj;
  bool _ocupado = false;

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(seconds: 1), (_) {
      if (widget.fin != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  Future<void> _ejecutar(Future<void> Function() operacion) async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      await operacion();
    } catch (_) {
      // La disponibilidad visible depende de la siguiente validación del servidor.
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final local = MaterialLocalizations.of(context);
    final tema = Theme.of(context);
    final espanol = TranslationService.instance.isSpanish;
    final fin = widget.fin;
    final restante = fin?.difference(DateTime.now());
    final total = restante == null || restante.isNegative
        ? 0
        : restante.inSeconds;
    final horas = total ~/ 3600;
    final minutos = (total ~/ 60) % 60;
    final segundos = total % 60;
    return AppSurfaceCard(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: CircleAvatar(
                radius: 28,
                backgroundColor: tema.colorScheme.primaryContainer,
                child: Icon(
                  Icons.construction_rounded,
                  size: 28,
                  color: tema.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'EducFlow AI',
              textAlign: TextAlign.center,
              style: tema.textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Text(
              widget.titulo?.trim().isNotEmpty == true
                  ? widget.titulo!
                  : tituloMantenimiento(espanol),
              textAlign: TextAlign.center,
              style: tema.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.descripcion?.trim().isNotEmpty == true
                  ? widget.descripcion!
                  : descripcionMantenimiento(espanol),
              textAlign: TextAlign.center,
            ),
            if (widget.inicio case final inicio?) ...[
              const SizedBox(height: 14),
              Text(
                '${espanol ? 'Inicio' : 'Start'} · ${local.formatMediumDate(inicio.toLocal())} · '
                '${TimeFormatService.instance.formatInstant(context, inicio)}',
                textAlign: TextAlign.center,
                style: tema.textTheme.labelLarge,
              ),
            ],
            if (fin != null) ...[
              const SizedBox(height: 14),
              Text(
                '${espanol ? 'Fin previsto' : 'Expected restoration'} · '
                '${local.formatMediumDate(fin.toLocal())} · '
                '${TimeFormatService.instance.formatInstant(context, fin)}',
                textAlign: TextAlign.center,
                style: tema.textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              Text(
                total > 0
                    ? '${horas}h ${minutos}m ${segundos}s'
                    : espanol
                    ? 'Verificando la disponibilidad del servicio'
                    : 'Checking service availability',
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _ocupado || widget.reintentar == null
                  ? null
                  : () => _ejecutar(widget.reintentar!),
              icon: const Icon(Icons.refresh),
              label: Text(espanol ? 'Reintentar acceso' : 'Retry access'),
            ),
            if (widget.abrirAyuda != null)
              TextButton(
                onPressed: _ocupado ? null : widget.abrirAyuda,
                child: Text(espanol ? 'Centro de Ayuda' : 'Help Center'),
              ),
            TextButton(
              onPressed: _ocupado || widget.cerrarSesion == null
                  ? null
                  : () => _ejecutar(widget.cerrarSesion!),
              child: Text(espanol ? 'Cerrar sesión' : 'Sign out'),
            ),
          ],
        ),
      ),
    );
  }
}
