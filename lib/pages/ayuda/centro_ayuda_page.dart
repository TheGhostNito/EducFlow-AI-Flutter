import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../../core/auth/session_controller.dart';
import '../../services/repositorio_panel_administrativo.dart';
import '../../services/sincronizacion_ayuda.dart';
import '../../widgets/app_status_snackbar.dart';
import '../../widgets/app_surface_card.dart';
import '../../widgets/app_section_heading.dart';
import '../../widgets/app_search_field.dart';
import '../../widgets/app_transparent_app_bar.dart';
import 'adjuntos_reporte_ayuda.dart';
import 'detalle_reporte_ayuda.dart';
import 'formulario_ayuda.dart';
import 'lectura_chat_ayuda.dart';

class CentroAyudaPage extends StatefulWidget {
  const CentroAyudaPage({
    super.key,
    required this.repositorio,
    this.adjuntos,
    this.suspension = false,
  });

  final RepositorioAyudaEstudiantil repositorio;
  final AdjuntosAyudaSupabase? adjuntos;
  final bool suspension;

  static Future<void> abrir(BuildContext context) async {
    final sesion = SessionController.instance;
    final ticket = sesion.captureTicket();
    if (ticket == null) return;
    final cliente = Supabase.instance.client;
    bool vigente() => sesion.isCurrentTicket(ticket);
    final rpc = consultaAyudaSupabase(cliente, vigente: vigente);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CentroAyudaPage(
          repositorio: AyudaEstudiantilRpc(rpc),
          adjuntos: AdjuntosAyudaSupabase(cliente, rpc, vigente: vigente),
        ),
      ),
    );
    SincronizacionAyuda.instance.invalidar();
  }

  @override
  State<CentroAyudaPage> createState() => _CentroAyudaPageState();
}

class _CentroAyudaPageState extends State<CentroAyudaPage> {
  final _busqueda = TextEditingController();
  final _cursores = <DatosRpc?>[];
  DatosRpc? _cursor;
  String? _filtro;
  Timer? _debounce;
  bool _sincronizando = false;
  late Future<PaginaReportesAyuda> _pagina = _consultar();
  bool _creando = false;

  @override
  void initState() {
    super.initState();
    if (widget.repositorio is! LecturaConversacionAyuda) return;
    SincronizacionAyuda.instance.addListener(_sincronizar);
  }

  Future<void> _sincronizar() async {
    if (!mounted ||
        _sincronizando ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _sincronizando = true;
    final consulta = _pagina;
    try {
      final actual = await _consultar(cursor: _cursor);
      if (mounted && identical(consulta, _pagina)) {
        setState(() {
          _pagina = Future.value(actual);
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
    _debounce?.cancel();
    SincronizacionAyuda.instance.removeListener(_sincronizar);
    _busqueda.dispose();
    super.dispose();
  }

  Future<PaginaReportesAyuda> _consultar({DatosRpc? cursor}) {
    final repo = widget.repositorio;
    if (repo is ConsultasAyudaEstudiantil) {
      final consulta = _busqueda.text.trim();
      return (repo as ConsultasAyudaEstudiantil).buscarMisReportes(
        cursor: cursor,
        consulta: consulta.isEmpty ? null : consulta,
        filtro: _filtro,
      );
    }
    return repo.misReportes(cursor: cursor);
  }

  Future<void> _recargar({DatosRpc? cursor}) async {
    _debounce?.cancel();
    final pagina = _consultar(cursor: cursor);
    setState(() {
      _cursor = cursor;
      _pagina = pagina;
    });
    try {
      await pagina;
    } catch (_) {
      // FutureBuilder muestra el error con su opción de reintento.
    }
  }

  void _buscar() {
    _cursores.clear();
    unawaited(_recargar());
  }

  Future<void> _abrir(String id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppTransparentAppBar(
            title: textoAyuda('Detalle del reporte', 'Report details'),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: DetalleReporteAyudaView(
                      id: id,
                      repositorio: widget.repositorio,
                      adjuntos: widget.adjuntos,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted) await _recargar(cursor: _cursor);
  }

  Future<void> _crear() async {
    if (_creando) return;
    setState(() => _creando = true);
    try {
      final archivos = <ArchivoAyudaLocal>[];
      final adjuntos = widget.adjuntos;
      final valores = await formularioAyuda(
        context,
        titulo: textoAyuda('Nuevo reporte', 'New report'),
        confirmar: textoAyuda('Crear reporte', 'Create report'),
        descripcion: textoAyuda(
          'Cuéntanos qué ocurrió y agrega archivos si ayudan a entender el problema.',
          'Tell us what happened and add any files that help explain the issue.',
        ),
        adaptable: true,
        contenidoAdicional: adjuntos == null
            ? null
            : SelectorAdjuntosReporte(archivos: archivos),
        campos: [
          CampoAyuda(
            textoAyuda('Categoría', 'Category'),
            opciones: widget.suspension
                ? categoriasSuspensionAyuda()
                : categoriasAyuda(estudiante: true),
            iconos: iconosCategoriasAyuda,
          ),
          CampoAyuda(textoAyuda('Título', 'Title'), minimo: 5, maximo: 150),
          CampoAyuda(
            textoAyuda('Descripción', 'Description'),
            minimo: 10,
            maximo: 5000,
            lineas: 3,
          ),
        ],
      );
      if (valores == null || !mounted) return;
      final id = await widget.repositorio.crearReporte(
        valores[0],
        valores[1],
        valores[2],
      );
      var pendientes = 0;
      if (adjuntos != null) {
        for (final archivo in archivos) {
          if (!mounted) return;
          try {
            await adjuntos.subir(id, archivo.datos, archivo.mime);
          } catch (_) {
            pendientes++;
          }
        }
      }
      if (!mounted) return;
      showAppStatusSnackBar(
        context,
        type: pendientes == 0 ? AppStatusType.success : AppStatusType.error,
        message: pendientes == 0
            ? textoAyuda('Reporte creado.', 'Report created.')
            : textoAyuda(
                'Reporte creado. Quedaron $pendientes archivos por adjuntar desde la conversación.',
                'Report created. $pendientes files remain to be attached from the conversation.',
              ),
      );
      await _abrir(id);
    } catch (_) {
      if (mounted) {
        showAppStatusSnackBar(
          context,
          type: AppStatusType.error,
          message: textoAyuda(
            'No se pudo confirmar el nuevo reporte. Revisa Mis reportes antes de reenviarlo.',
            'The new report could not be confirmed. Check My reports before resending.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creando = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTransparentAppBar(
      title: textoAyuda('Centro de Ayuda', 'Help Center'),
      actions: [
        IconButton(
          onPressed: () => _recargar(cursor: _cursor),
          icon: const Icon(Icons.refresh),
          tooltip: textoAyuda('Actualizar', 'Refresh'),
        ),
      ],
    ),
    body: SafeArea(
      child: RefreshIndicator(
        onRefresh: () => _recargar(cursor: _cursor),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppSectionHeading(
                      title: textoAyuda('Mis reportes', 'My reports'),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed: _creando ? null : _crear,
                        icon: const Icon(Icons.add),
                        label: Text(
                          textoAyuda('Crear reporte', 'Create report'),
                        ),
                      ),
                    ),
                    if (widget.repositorio is ConsultasAyudaEstudiantil) ...[
                      const SizedBox(height: 12),
                      AppSearchField(
                        controller: _busqueda,
                        label: textoAyuda(
                          'Buscar reporte por número o título',
                          'Search by report number or title',
                        ),
                        clearLabel: textoAyuda(
                          'Limpiar búsqueda',
                          'Clear search',
                        ),
                        onChanged: (_) {
                          _debounce?.cancel();
                          _debounce = Timer(
                            const Duration(milliseconds: 280),
                            _buscar,
                          );
                        },
                        onSubmitted: (_) => _buscar(),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final (codigo, etiqueta) in [
                              (null, textoAyuda('Todos', 'All')),
                              (
                                'en_curso',
                                textoAyuda('En curso', 'In progress'),
                              ),
                              ('cerrado', textoAyuda('Cerrados', 'Closed')),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(etiqueta),
                                  selected: _filtro == codigo,
                                  showCheckmark: false,
                                  onSelected: (_) {
                                    _filtro = codigo;
                                    _buscar();
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FutureBuilder<PaginaReportesAyuda>(
                      future: _pagina,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        final pagina = snapshot.data;
                        if (pagina == null) {
                          return TextButton(
                            onPressed: () => _recargar(cursor: _cursor),
                            child: Text(
                              textoAyuda(
                                'No se cargaron los reportes. Reintentar',
                                'Reports unavailable. Retry',
                              ),
                            ),
                          );
                        }
                        if (pagina.reportes.isEmpty) {
                          return AppSurfaceCard(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.description_outlined,
                                    size: 36,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _filtro != null ||
                                            _busqueda.text.trim().isNotEmpty
                                        ? textoAyuda(
                                            'Sin reportes para estos filtros',
                                            'No reports match these filters',
                                          )
                                        : textoAyuda(
                                            'Aquí verás tus reportes',
                                            'Your reports will appear here',
                                          ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 6),
                                  if (_filtro == null &&
                                      _busqueda.text.trim().isEmpty)
                                    Text(
                                      textoAyuda(
                                        'Consulta el estado de tus solicitudes y conversa con Soporte.',
                                        'Check the status of your requests and chat with Support.',
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                ],
                              ),
                            ),
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (pagina.total case final total?)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Text(
                                  total == 1
                                      ? textoAyuda('1 reporte', '1 report')
                                      : textoAyuda(
                                          '$total reportes en total',
                                          '$total total reports',
                                        ),
                                ),
                              ),
                            for (final reporte in pagina.reportes)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: AppSurfaceCard(
                                  child: ListTile(
                                    leading: const CircleAvatar(
                                      child: Icon(Icons.description_outlined),
                                    ),
                                    title: Text(reporte.titulo),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (reporte.numeroVisible
                                            case final String numero)
                                          Text(numero),
                                        if (reporte.categoria
                                            case final String categoria)
                                          Text(
                                            categoriasAyuda()[categoria] ??
                                                categoria,
                                          ),
                                        if (reporte.creadoEn != null)
                                          Text(
                                            fechaAyuda(
                                              context,
                                              reporte.creadoEn,
                                            ),
                                          ),
                                        const SizedBox(height: 6),
                                        EtiquetaEstadoAyuda(
                                          estado: reporte.estado,
                                          confirmado:
                                              reporte.confirmacionSolucion,
                                        ),
                                      ],
                                    ),
                                    trailing:
                                        reporte.ultimoMensajeSoporte == null
                                        ? const Icon(Icons.chevron_right)
                                        : FutureBuilder<bool>(
                                            future: hayMensajeNuevo(reporte),
                                            builder: (context, snapshot) {
                                              if (snapshot.data != true) {
                                                return const Icon(
                                                  Icons.chevron_right,
                                                );
                                              }
                                              return Tooltip(
                                                message: textoAyuda(
                                                  'Nuevo mensaje de Soporte',
                                                  'New Support message',
                                                ),
                                                child: Icon(
                                                  Icons.circle,
                                                  size: 9,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .primary,
                                                ),
                                              );
                                            },
                                          ),
                                    onTap: () => _abrir(reporte.id),
                                  ),
                                ),
                              ),
                            if (pagina.siguienteCursor != null)
                              TextButton(
                                onPressed: () {
                                  _cursores.add(_cursor);
                                  _recargar(cursor: pagina.siguienteCursor);
                                },
                                child: Text(
                                  textoAyuda('Siguiente página', 'Next page'),
                                ),
                              ),
                            if (_cursores.isNotEmpty)
                              TextButton(
                                onPressed: () =>
                                    _recargar(cursor: _cursores.removeLast()),
                                child: Text(
                                  textoAyuda(
                                    'Página anterior',
                                    'Previous page',
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
