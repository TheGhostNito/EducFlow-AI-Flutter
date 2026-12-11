import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/contexto_administrativo.dart';
import '../../services/sincronizacion_ayuda.dart';
import '../../widgets/app_surface_card.dart';
import '../ayuda/formulario_ayuda.dart';

class DetalleSuspension extends StatelessWidget {
  const DetalleSuspension({super.key, this.suspension});

  final SuspensionEstudiante? suspension;

  @override
  Widget build(BuildContext context) {
    final fecha = suspension?.fecha?.toLocal();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (suspension case final SuspensionEstudiante datos) ...[
          Text(
            textoAyuda('Motivo', 'Reason'),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 4),
          Text(datos.motivo),
          const SizedBox(height: 12),
        ],
        Text(
          suspension?.mensaje ??
              textoAyuda(
                'Tu acceso a las funciones académicas está suspendido.',
                'Your access to academic features is suspended.',
              ),
        ),
        if (fecha != null) ...[
          const SizedBox(height: 12),
          Text(
            '${textoAyuda('Suspendida el', 'Suspended on')} '
            '${MaterialLocalizations.of(context).formatMediumDate(fecha)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class CuentaSuspendidaPage extends StatefulWidget {
  const CuentaSuspendidaPage({
    super.key,
    required this.suspension,
    required this.abrirAyuda,
    required this.cerrarSesion,
    this.encabezado,
    this.acciones,
    this.consultarMensajes,
  });

  final SuspensionEstudiante? suspension;
  final VoidCallback abrirAyuda;
  final Future<void> Function() cerrarSesion;
  final PreferredSizeWidget? encabezado;
  final Widget? acciones;
  final Future<int> Function()? consultarMensajes;

  @override
  State<CuentaSuspendidaPage> createState() => _CuentaSuspendidaPageState();
}

class _CuentaSuspendidaPageState extends State<CuentaSuspendidaPage> {
  bool _cerrando = false;
  bool _consultando = false;
  int _mensajes = 0;

  @override
  void initState() {
    super.initState();
    if (widget.consultarMensajes != null) {
      SincronizacionAyuda.instance.addListener(_actualizarMensajes);
      unawaited(_actualizarMensajes());
    }
  }

  @override
  void dispose() {
    SincronizacionAyuda.instance.removeListener(_actualizarMensajes);
    super.dispose();
  }

  Future<void> _actualizarMensajes() async {
    final consultar = widget.consultarMensajes;
    if (consultar == null || _consultando || _cerrando) return;
    _consultando = true;
    try {
      final mensajes = await consultar();
      if (mounted && mensajes != _mensajes) {
        setState(() => _mensajes = mensajes);
      }
    } catch (_) {
      // Una interrupción transitoria conserva el último contador confirmado.
    } finally {
      _consultando = false;
    }
  }

  Future<void> _salir() async {
    setState(() => _cerrando = true);
    try {
      await widget.cerrarSesion();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            textoAyuda('No se pudo cerrar la sesión.', 'Could not sign out.'),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _cerrando = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: widget.encabezado,
    bottomNavigationBar: widget.acciones,
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.school_outlined,
                  size: 42,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 8),
                Text(
                  'EducFlow AI',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 18),
                Text(
                  textoAyuda(
                    'Cuenta de estudiante suspendida',
                    'Student account suspended',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 16),
                AppSurfaceCard(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: DetalleSuspension(suspension: widget.suspension),
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _cerrando ? null : widget.abrirAyuda,
                  icon: Badge.count(
                    count: _mensajes,
                    isLabelVisible: _mensajes > 0,
                    child: const Icon(Icons.help_outline),
                  ),
                  label: Text(textoAyuda('Centro de Ayuda', 'Help Center')),
                ),
                TextButton(
                  onPressed: _cerrando ? null : _salir,
                  child: Text(textoAyuda('Cerrar sesión', 'Sign out')),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
