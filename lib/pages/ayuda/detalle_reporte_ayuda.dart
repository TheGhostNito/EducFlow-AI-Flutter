import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/repositorio_panel_administrativo.dart';
import '../../services/sincronizacion_ayuda.dart';
import '../../widgets/app_status_snackbar.dart';
import '../../widgets/app_surface_card.dart';
import 'adjuntos_reporte_ayuda.dart';
import 'conversacion_reporte_ayuda.dart';
import 'formulario_ayuda.dart';

String etiquetaEstadoReporte(EstadoReporte estado, {bool confirmado = false}) =>
    switch (estado) {
      EstadoReporte.resuelto when confirmado => textoAyuda(
        'Solución confirmada · Pendiente de cierre',
        'Resolution confirmed · Awaiting closure',
      ),
      EstadoReporte.abierto => textoAyuda('Abierto', 'Open'),
      EstadoReporte.enRevision => textoAyuda('En revisión', 'Under review'),
      EstadoReporte.esperandoRespuesta => textoAyuda(
        'Esperando respuesta',
        'Waiting for reply',
      ),
      EstadoReporte.resuelto => textoAyuda(
        'Pendiente de confirmación',
        'Awaiting confirmation',
      ),
      EstadoReporte.cerrado => textoAyuda('Cerrado', 'Closed'),
    };

class DetalleReporteAyudaView extends StatefulWidget {
  const DetalleReporteAyudaView({
    super.key,
    required this.id,
    required this.repositorio,
    this.soporte,
    this.adjuntos,
    this.onCambio,
  });

  final String id;
  final RepositorioConversacionAyuda repositorio;
  final RepositorioPanelAdministrativo? soporte;
  final AdjuntosAyudaSupabase? adjuntos;
  final VoidCallback? onCambio;

  @override
  State<DetalleReporteAyudaView> createState() =>
      _DetalleReporteAyudaViewState();
}

class _DetalleReporteAyudaViewState extends State<DetalleReporteAyudaView> {
  late Future<DetalleReporteAyuda> _detalle = widget.repositorio.detalle(
    widget.id,
  );
  bool _procesando = false;
  bool _sincronizando = false;

  @override
  void initState() {
    super.initState();
    if (widget.repositorio is! LecturaConversacionAyuda) return;
    SincronizacionAyuda.instance.addListener(_sincronizar);
  }

  Future<void> _sincronizar() async {
    if (!mounted ||
        _sincronizando ||
        _procesando ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _sincronizando = true;
    final consulta = _detalle;
    try {
      final actual = await widget.repositorio.detalle(widget.id);
      if (mounted && identical(consulta, _detalle) && !_procesando) {
        setState(() {
          _detalle = Future.value(actual);
        });
      }
    } catch (_) {
      // La vista conserva la última respuesta confirmada.
    } finally {
      _sincronizando = false;
    }
  }

  @override
  void dispose() {
    SincronizacionAyuda.instance.removeListener(_sincronizar);
    super.dispose();
  }

  void _recargar() {
    final detalle = widget.repositorio.detalle(widget.id);
    setState(() {
      _detalle = detalle;
    });
  }

  void _error(String mensaje) => showAppStatusSnackBar(
    context,
    message: mensaje,
    type: AppStatusType.error,
  );

  Future<void> _operar(Future<void> Function() accion) async {
    if (_procesando || !mounted) return;
    setState(() => _procesando = true);
    try {
      await accion();
      if (!mounted) return;
      _recargar();
      widget.onCambio?.call();
    } catch (_) {
      if (mounted) {
        _error(
          textoAyuda(
            'No se pudo confirmar la operación. Revisa el estado e inténtalo nuevamente.',
            'The action could not be confirmed. Check its status and try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  Future<void> _gestionar(
    String accion,
    String titulo, {
    String? responsableActual,
  }) async {
    final soporte = widget.soporte;
    if (soporte == null || _procesando) return;
    List<DatosRpc> responsables = const [];
    if (accion == 'asignar') {
      try {
        responsables = (await soporte.responsables())
            .where((fila) => fila['usuario_uid'] != responsableActual)
            .toList();
      } catch (_) {
        if (mounted) {
          _error(
            textoAyuda(
              'No se pudo consultar el personal de soporte.',
              'Support staff could not be loaded.',
            ),
          );
        }
        return;
      }
    }
    if (!mounted) return;
    if (accion == 'asignar' && responsables.isEmpty) {
      _error(
        textoAyuda(
          'No hay responsables disponibles.',
          'No assignees are available.',
        ),
      );
      return;
    }
    final valores = await formularioAyuda(
      context,
      titulo: titulo,
      campos: [
        if (accion == 'asignar')
          CampoAyuda(
            textoAyuda('Responsable', 'Assignee'),
            opciones: {
              for (final fila in responsables)
                fila['usuario_uid'] as String: fila['nombre'] as String,
            },
          ),
        CampoAyuda(textoAyuda('Motivo', 'Reason'), minimo: 5, lineas: 2),
      ],
    );
    if (valores == null || !mounted) return;
    await _operar(
      () => soporte.gestionarReporte(
        widget.id,
        accion,
        valores.last,
        valor: accion == 'asignar' ? valores.first : null,
      ),
    );
  }

  Future<void> _cambiarEstado(String accion, String titulo) async {
    final pideMotivo = accion == 'solicitar_reapertura';
    final comunicaSolucion = accion == 'resolver';
    final permiteMotivo =
        pideMotivo || comunicaSolucion || accion == 'rechazar_reapertura';
    final valores = await formularioAyuda(
      context,
      titulo: titulo,
      campos: [
        if (permiteMotivo)
          CampoAyuda(
            comunicaSolucion
                ? textoAyuda('Solución', 'Resolution')
                : textoAyuda('Motivo', 'Reason'),
            minimo: 5,
            maximo: comunicaSolucion ? 5000 : 2000,
            lineas: 3,
          ),
      ],
    );
    if (valores == null || !mounted) return;
    await _operar(
      () => widget.repositorio.cambiarEstado(
        widget.id,
        accion,
        detalle: valores.firstOrNull,
      ),
    );
  }

  Future<void> _abrirConversacion() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ConversacionReporteAyuda(
          id: widget.id,
          repositorio: widget.repositorio,
          soporte: widget.soporte != null,
          adjuntos: widget.adjuntos,
        ),
      ),
    );
    if (mounted) {
      _recargar();
      widget.onCambio?.call();
    }
  }

  Widget _accion(String etiqueta, VoidCallback ejecutar) => OutlinedButton(
    onPressed: _procesando ? null : ejecutar,
    child: Text(etiqueta),
  );

  String _evento(DatosRpc evento) => switch (evento['evento']) {
    'creacion' => textoAyuda('Reporte creado', 'Report created'),
    'asignacion' => textoAyuda('Responsable asignado', 'Staff assigned'),
    'reasignacion' => textoAyuda('Responsable reasignado', 'Staff reassigned'),
    'desasignacion' => textoAyuda('Asignación retirada', 'Assignment removed'),
    'cambio_estado'
        when (evento['datos_nuevos'] as Map?)?['estado'] == 'en_revision' =>
      textoAyuda('Revisión iniciada', 'Review started'),
    'cambio_estado' => textoAyuda('Avance en la atención', 'Case progressed'),
    'cambio_prioridad' => textoAyuda(
      'Prioridad actualizada',
      'Priority updated',
    ),
    'cambio_categoria' => textoAyuda(
      'Categoría actualizada',
      'Category updated',
    ),
    'resolucion' => textoAyuda('Solución comunicada', 'Resolution shared'),
    'confirmacion_solucion' => textoAyuda(
      'Solución confirmada',
      'Resolution confirmed',
    ),
    'solucion_rechazada' => textoAyuda(
      'El estudiante solicitó más ayuda',
      'The student asked for more help',
    ),
    'cierre' => textoAyuda('Reporte cerrado', 'Report closed'),
    'reapertura' => textoAyuda('Reporte reabierto', 'Report reopened'),
    'reapertura_rechazada' => textoAyuda(
      'Reapertura rechazada',
      'Reopening declined',
    ),
    'reapertura_solicitada' => textoAyuda(
      'Se solicitó la reapertura',
      'Reopening requested',
    ),
    _ => textoAyuda('Reporte actualizado', 'Report updated'),
  };

  @override
  Widget build(BuildContext context) => FutureBuilder<DetalleReporteAyuda>(
    future: _detalle,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done &&
          !snapshot.hasData) {
        return const LinearProgressIndicator();
      }
      final detalle = snapshot.data;
      if (detalle == null) {
        return TextButton.icon(
          onPressed: _recargar,
          icon: const Icon(Icons.refresh),
          label: Text(
            textoAyuda(
              'No se cargó el reporte. Reintentar',
              'Report could not be loaded. Retry',
            ),
          ),
        );
      }
      final reporte = detalle.reporte;
      final datos = detalle.datos;
      final estado = reporte.estado;
      final esSoporte = widget.soporte != null;
      final enCurso =
          estado != EstadoReporte.cerrado && estado != EstadoReporte.resuelto;
      final asignado = datos['asignado_a_uid'] as String?;
      final pendiente = datos['reapertura_pendiente'] == true;
      final confirmado = datos['confirmacion_solucion'] == true;
      final numero = reporte.numeroVisible;
      final tema = Theme.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSurfaceCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        child: Icon(
                          Icons.description_outlined,
                          color: tema.colorScheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          numero ?? textoAyuda('Reporte', 'Report'),
                          style: tema.textTheme.titleLarge,
                        ),
                      ),
                      if (esSoporte && numero != null)
                        IconButton(
                          tooltip: textoAyuda('Copiar número', 'Copy number'),
                          icon: const Icon(Icons.copy_outlined),
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: numero),
                            );
                            if (context.mounted) {
                              showAppStatusSnackBar(
                                context,
                                type: AppStatusType.success,
                                message: textoAyuda(
                                  'Número copiado',
                                  'Report number copied',
                                ),
                              );
                            }
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(reporte.titulo, style: tema.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  EtiquetaEstadoAyuda(estado: estado, confirmado: confirmado),
                  const SizedBox(height: 12),
                  if (reporte.categoria case final String categoria)
                    Text(categoriasAyuda()[categoria] ?? categoria),
                  if (reporte.creadoEn != null)
                    Text(fechaAyuda(context, reporte.creadoEn)),
                  if (esSoporte) ...[
                    if (reporte.prioridad case final String prioridad)
                      Text(
                        textoAyuda(
                          'Prioridad · $prioridad',
                          'Priority · $prioridad',
                        ),
                      ),
                    if (datos['estudiante_nombre'] case final String nombre)
                      Text(
                        textoAyuda('Estudiante · $nombre', 'Student · $nombre'),
                      ),
                    Text(
                      '${textoAyuda('Responsable', 'Assignee')} · '
                      '${reporte.responsable ?? textoAyuda('Sin asignar', 'Unassigned')}',
                    ),
                  ],
                  if (datos['descripcion'] case final String descripcion) ...[
                    const SizedBox(height: 16),
                    Text(
                      textoAyuda(
                        'Descripción original',
                        'Original description',
                      ),
                      style: tema.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    SelectableText(descripcion),
                  ],
                ],
              ),
            ),
          ),
          if (pendiente || estado == EstadoReporte.resuelto) ...[
            const SizedBox(height: 12),
            AppSurfaceCard(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        pendiente ? Icons.lock_open_outlined : Icons.task_alt,
                      ),
                      title: Text(
                        pendiente
                            ? textoAyuda(
                                'Reapertura pendiente',
                                'Reopening pending',
                              )
                            : etiquetaEstadoReporte(
                                estado,
                                confirmado: confirmado,
                              ),
                      ),
                      subtitle:
                          pendiente &&
                              esSoporte &&
                              datos['solicitud_reapertura'] is String
                          ? SelectableText(
                              datos['solicitud_reapertura'] as String,
                            )
                          : !esSoporte && !confirmado && !pendiente
                          ? Text(
                              textoAyuda(
                                'Puedes responder a la propuesta en la conversación.',
                                'You can respond to the proposal in the conversation.',
                              ),
                            )
                          : null,
                    ),
                    if (esSoporte && pendiente)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _accion(
                            textoAyuda(
                              'Aprobar reapertura',
                              'Approve reopening',
                            ),
                            () => _cambiarEstado(
                              'aprobar_reapertura',
                              textoAyuda(
                                'Aprobar reapertura',
                                'Approve reopening',
                              ),
                            ),
                          ),
                          _accion(
                            textoAyuda(
                              'Rechazar reapertura',
                              'Decline reopening',
                            ),
                            () => _cambiarEstado(
                              'rechazar_reapertura',
                              textoAyuda(
                                'Rechazar reapertura',
                                'Decline reopening',
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _procesando ? null : _abrirConversacion,
            icon: Badge(
              isLabelVisible: (reporte.mensajesSinLeer ?? 0) > 0,
              label: Text('${reporte.mensajesSinLeer ?? 0}'),
              child: const Icon(Icons.chat_bubble_outline),
            ),
            label: Text(textoAyuda('Abrir conversación', 'Open conversation')),
          ),
          if (estado == EstadoReporte.cerrado && !esSoporte) ...[
            const SizedBox(height: 8),
            Text(switch (datos['reapertura_hasta'] ??
                DateTime.tryParse('${datos['cerrado_en']}')
                    ?.add(const Duration(days: 7))) {
              final fecha? => textoAyuda(
                'Plazo de reapertura de 7 días · ${fechaAyuda(context, fecha)}',
                '7-day reopening window · ${fechaAyuda(context, fecha)}',
              ),
              _ => textoAyuda(
                'Plazo de reapertura de 7 días',
                '7-day reopening window',
              ),
            }),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (esSoporte && enCurso) ...[
                if (asignado == null && estado != EstadoReporte.abierto)
                  _accion(
                    textoAyuda('Tomar reporte', 'Take report'),
                    () => _gestionar(
                      'tomar',
                      textoAyuda('Tomar reporte', 'Take report'),
                    ),
                  ),
                _accion(
                  asignado == null
                      ? textoAyuda('Asignar', 'Assign')
                      : textoAyuda('Reasignar', 'Reassign'),
                  () => _gestionar(
                    'asignar',
                    textoAyuda('Elegir responsable', 'Choose assignee'),
                    responsableActual: asignado,
                  ),
                ),
                if (estado == EstadoReporte.abierto)
                  _accion(
                    asignado == null
                        ? textoAyuda(
                            'Tomar e iniciar revisión',
                            'Take and start review',
                          )
                        : textoAyuda('Iniciar revisión', 'Start review'),
                    () => _operar(
                      () => widget.soporte!.gestionarReporte(
                        widget.id,
                        'iniciar_revision',
                        asignado == null
                            ? 'Toma e inicio de revisión'
                            : 'Inicio de revisión',
                      ),
                    ),
                  ),
              ],
              if (esSoporte && datos['puede_cerrar'] == true)
                _accion(
                  textoAyuda('Cerrar reporte', 'Close report'),
                  () => _cambiarEstado(
                    'cerrar',
                    confirmado
                        ? textoAyuda(
                            'Cerrar reporte con solución confirmada',
                            'Close report with confirmed resolution',
                          )
                        : textoAyuda(
                            'Cerrar por falta de respuesta',
                            'Close due to no response',
                          ),
                  ),
                ),
              if (!esSoporte && datos['puede_solicitar_reapertura'] == true)
                _accion(
                  textoAyuda('Solicitar reapertura', 'Request reopening'),
                  () => _cambiarEstado(
                    'solicitar_reapertura',
                    textoAyuda('Solicitar reapertura', 'Request reopening'),
                  ),
                ),
              if (!esSoporte &&
                  datos['reapertura_vencida'] == true &&
                  !pendiente)
                Text(
                  textoAyuda(
                    'Venció el plazo de reapertura. Puedes crear un reporte desde Mis reportes.',
                    'The reopening window ended. You can create a new report in My reports.',
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          AppSurfaceCard(
            child: ExpansionTile(
              leading: const Icon(Icons.timeline_outlined),
              title: Text(textoAyuda('Seguimiento del caso', 'Case progress')),
              subtitle: Text(
                etiquetaEstadoReporte(estado, confirmado: confirmado),
              ),
              children: [
                for (final evento in detalle.eventos)
                  if (evento['evento'] != 'mensaje_enviado')
                    ListTile(
                      dense: true,
                      title: Text(_evento(evento)),
                      subtitle: Text(fechaAyuda(context, evento['creado_en'])),
                    ),
              ],
            ),
          ),
          if (widget.adjuntos case final AdjuntosAyudaSupabase adjuntos) ...[
            const SizedBox(height: 16),
            Text(
              textoAyuda('Adjuntos', 'Attachments'),
              style: tema.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ArchivosReporteAyuda(
              key: ValueKey(widget.id),
              id: widget.id,
              adjuntos: adjuntos,
            ),
          ],
        ],
      );
    },
  );
}

class EtiquetaEstadoAyuda extends StatelessWidget {
  const EtiquetaEstadoAyuda({
    super.key,
    required this.estado,
    this.confirmado = false,
  });
  final EstadoReporte estado;
  final bool confirmado;

  @override
  Widget build(BuildContext context) {
    final esquema = Theme.of(context).colorScheme;
    final (fondo, texto) = switch (estado) {
      EstadoReporte.abierto => (
        esquema.tertiaryContainer,
        esquema.onTertiaryContainer,
      ),
      EstadoReporte.enRevision => (
        esquema.primaryContainer,
        esquema.onPrimaryContainer,
      ),
      EstadoReporte.esperandoRespuesta => (
        esquema.secondaryContainer,
        esquema.onSecondaryContainer,
      ),
      EstadoReporte.resuelto => (
        esquema.surfaceContainerHighest,
        esquema.primary,
      ),
      EstadoReporte.cerrado => (
        esquema.surfaceContainerHigh,
        esquema.onSurfaceVariant,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          etiquetaEstadoReporte(estado, confirmado: confirmado),
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: texto),
        ),
      ),
    );
  }
}

Map<String, String> categoriasSuspensionAyuda() => {
  'suspension': textoAyuda(
    'Consulta o explicación de la suspensión',
    'Suspension inquiry or explanation',
  ),
  'apelacion': textoAyuda('Apelación de la suspensión', 'Suspension appeal'),
};

Map<String, String> categoriasAyuda({bool estudiante = false}) => {
  if (!estudiante) ...categoriasSuspensionAyuda(),
  'cuenta_acceso': textoAyuda('Cuenta y acceso', 'Account and access'),
  'malla_curricular': textoAyuda('Malla curricular', 'Curriculum'),
  'horario_academico': textoAyuda('Horario académico', 'Academic schedule'),
  'calendario_tareas': textoAyuda('Calendario y tareas', 'Calendar and tasks'),
  'inteligencia_artificial': textoAyuda(
    'Inteligencia artificial',
    'Artificial intelligence',
  ),
  'notificaciones': textoAyuda('Notificaciones', 'Notifications'),
  'interfaz_rendimiento': textoAyuda(
    'Interfaz y rendimiento',
    'Interface and performance',
  ),
  'sugerencias': textoAyuda('Sugerencias', 'Suggestions'),
  'otros': textoAyuda('Otros', 'Other'),
};

const iconosCategoriasAyuda = {
  'cuenta_acceso': Icons.manage_accounts_outlined,
  'apelacion': Icons.gavel_outlined,
  'malla_curricular': Icons.account_tree_outlined,
  'horario_academico': Icons.schedule_outlined,
  'calendario_tareas': Icons.event_outlined,
  'inteligencia_artificial': Icons.auto_awesome_outlined,
  'notificaciones': Icons.notifications_outlined,
  'interfaz_rendimiento': Icons.speed_outlined,
  'sugerencias': Icons.lightbulb_outline,
  'otros': Icons.more_horiz,
};
