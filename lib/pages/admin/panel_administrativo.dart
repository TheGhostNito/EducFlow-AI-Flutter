import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:ionicons/ionicons.dart';

import '../../models/contexto_administrativo.dart';
import '../../services/repositorio_panel_administrativo.dart';
import '../../services/sincronizacion_ayuda.dart';
import '../../widgets/app_surface_card.dart';
import '../../widgets/app_home_header.dart';
import '../../widgets/app_pressable.dart';
import '../../widgets/app_search_field.dart';
import '../../widgets/app_scroll_header.dart';
import '../../widgets/main_bottom_nav.dart';
import '../../widgets/app_section_heading.dart';
import '../../widgets/app_transparent_app_bar.dart';
import '../ayuda/adjuntos_reporte_ayuda.dart';
import '../ayuda/conversacion_reporte_ayuda.dart';
import '../ayuda/detalle_reporte_ayuda.dart';
import '../ayuda/formulario_ayuda.dart';
import 'estadisticas_titular_view.dart';
import 'modulo_administrativo_view.dart';
import 'perfil_administrativo_page.dart';

String _t(String es, String en) => textoAyuda(es, en);

class PanelAdministrativo extends StatefulWidget {
  const PanelAdministrativo({
    super.key,
    required this.contexto,
    required this.repositorio,
    this.vistaPrevia = false,
    this.datosSimulados = false,
    this.cerrarSesion,
    this.adjuntos,
    this.uid,
    this.correo,
    this.correoVerificado,
  });

  final ContextoAdministrativo contexto;
  final RepositorioPanelAdministrativo repositorio;
  final bool vistaPrevia;
  final bool datosSimulados;
  final String? uid;
  final String? correo;
  final bool? correoVerificado;
  final AdjuntosAyudaSupabase? adjuntos;
  final Future<void> Function()? cerrarSesion;

  @override
  State<PanelAdministrativo> createState() => _PanelAdministrativoState();
}

class _PanelAdministrativoState extends State<PanelAdministrativo> {
  final _numero = TextEditingController();
  final _inicioTitular = ValueNotifier<Future<DatosRpc>?>(null);
  Future<DatosRpc>? get _datosTitular => _inicioTitular.value;
  set _datosTitular(Future<DatosRpc>? datos) => _inicioTitular.value = datos;
  bool _alertasAbiertas = false;
  int _tab = 0;
  ModuloAdministrativo? _modulo;
  ReporteAyuda? _reporte;
  Future<ResumenOperativo>? _resumen;
  Future<DatosRpc>? _estadisticas;
  Future<PaginaReportesAyuda>? _pagina;
  FiltrosReportes _filtros = const FiltrosReportes();
  final _paginasPrevias = <DatosRpc?>[];
  DatosRpc? _cursor;
  bool _cerrandoSesion = false;
  bool _barraVisible = true;
  final _progresoEncabezado = <int, double>{};
  Future<void>? _actualizando;
  final _leidas = <String>{};
  bool _mostrarInsignia = true;
  PreferenciasAdministrativas? get _preferencias =>
      widget.uid == null ? null : PreferenciasAdministrativas(widget.uid!);
  bool get _nuevoPanel => widget.contexto.esTitular && !widget.vistaPrevia;

  RepositorioOperacionesTitular? get _titular => switch (widget.repositorio) {
    final RepositorioOperacionesTitular repo when widget.contexto.esTitular =>
      repo,
    _ => null,
  };

  @override
  void dispose() {
    SincronizacionAyuda.instance.removeListener(_sincronizarEnSegundoPlano);
    _inicioTitular.dispose();
    _numero.dispose();
    super.dispose();
  }

  bool get _veReportes => widget.contexto.permite('ayuda.gestionar');
  bool get _veEstadisticas =>
      !widget.vistaPrevia && widget.contexto.permite('estadisticas.consultar');

  @override
  void initState() {
    super.initState();
    _datosTitular = _titular?.inicioTitular();
    if (_veReportes) _resumen = _consultarResumen(_datosTitular);
    if (_veEstadisticas) _estadisticas = widget.repositorio.estadisticas();
    if (_nuevoPanel) {
      unawaited(_cargarPreferencias());
    }
    if (!widget.vistaPrevia && !widget.datosSimulados) {
      SincronizacionAyuda.instance.addListener(_sincronizarEnSegundoPlano);
    }
  }

  Future<void> _cargarPreferencias({bool alEntrar = true}) async {
    final preferencias = _preferencias;
    if (preferencias == null) return;
    try {
      if (alEntrar) await preferencias.cargar(vigente: () => mounted);
      final leidas = await preferencias.alertasLeidas();
      final insignia = await preferencias.mostrarInsignia();
      if (!mounted) return;
      setState(() {
        _leidas.addAll(leidas);
        _mostrarInsignia = insignia;
      });
    } catch (_) {
      // Las alertas operativas siguen disponibles con sus valores por defecto.
    }
  }

  List<DatosRpc>? _alertas(DatosRpc? resultado) =>
      switch (resultado?['alertas']) {
        final List alertas => filasRpc(alertas),
        _ => null,
      };

  Future<ResumenOperativo> _consultarResumen(Future<DatosRpc>? inicio) async {
    if (inicio != null) {
      try {
        if ((await inicio)['resumen_operativo'] case final Map resumen) {
          return ResumenOperativo.desdeRpc(resumen);
        }
      } catch (_) {
        // Los reportes siguen disponibles si falla el RPC del titular.
      }
    }
    return widget.repositorio.resumen();
  }

  String _tipoAlerta(Object? tipo) => switch (tipo) {
    'reapertura' => _t('Reapertura pendiente', 'Reopening pending'),
    'mensaje' => _t('Mensaje de estudiante', 'Student message'),
    'confirmada' => _t('Solución confirmada', 'Resolution confirmed'),
    'rechazada' => _t(
      'El estudiante necesita más ayuda',
      'Student needs more help',
    ),
    'cerrar_inactividad' => _t(
      'Disponible para cierre por inactividad',
      'Can close due to inactivity',
    ),
    'solicitud_critica' => _t(
      'Solicitud crítica pendiente',
      'Pending critical request',
    ),
    'solicitud_por_ejecutar' => _t(
      'Solicitud aprobada por ejecutar',
      'Approved request to run',
    ),
    'solicitud_informacion' => _t(
      'Solicitud de información pendiente',
      'Pending information request',
    ),
    'apelacion' => _t('Apelación de suspensión', 'Suspension appeal'),
    _ => _t('Nuevo reporte', 'New report'),
  };

  IconData _iconoAlerta(Object? tipo) => switch (tipo) {
    'reapertura' => Icons.lock_open_outlined,
    'mensaje' => Icons.chat_bubble_outline,
    'confirmada' => Icons.check_circle_outline,
    'cerrar_inactividad' => Icons.schedule_outlined,
    'solicitud_critica' ||
    'solicitud_informacion' ||
    'solicitud_por_ejecutar' => Icons.inbox_outlined,
    'apelacion' || 'rechazada' => Icons.priority_high,
    _ => Icons.assignment_outlined,
  };

  Widget _campana() => FutureBuilder<DatosRpc>(
    future: _datosTitular,
    builder: (context, snapshot) {
      final alertas = snapshot.hasError
          ? const <DatosRpc>[]
          : _alertas(snapshot.data) ?? const <DatosRpc>[];
      final nuevas = alertas
          .where((alerta) => !_leidas.contains(alerta['id']))
          .length;
      return IconButton(
        tooltip: _t('Alertas administrativas', 'Administrative alerts'),
        onPressed: _mostrarAlertas,
        icon: Badge(
          isLabelVisible: _mostrarInsignia && nuevas > 0,
          label: Text('$nuevas'),
          child: const Icon(Ionicons.notificationsOutline),
        ),
      );
    },
  );

  Future<void> _mostrarAlertas({int filtroInicial = 0}) async {
    var filtro = filtroInicial;
    _alertasAbiertas = true;
    final alerta = await showModalBottomSheet<DatosRpc>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (context) => FractionallySizedBox(
        heightFactor: .81,
        child: StatefulBuilder(
          builder: (context, actualizar) => ValueListenableBuilder(
            valueListenable: _inicioTitular,
            builder: (context, consulta, _) => FutureBuilder<DatosRpc>(
              future: consulta,
              builder: (context, snapshot) {
                final alertas = _alertas(snapshot.data);
                final cargando =
                    consulta != null &&
                    snapshot.connectionState != ConnectionState.done &&
                    alertas == null;
                final sinLeer = alertas
                    ?.where((a) => !_leidas.contains(a['id']))
                    .toList();
                final pendientes = alertas
                    ?.where((a) => a['pendiente'] == true)
                    .toList();
                final visibles = [alertas, sinLeer, pendientes][filtro];
                final opciones = [
                  _t('Todas', 'All'),
                  _t('Sin leer', 'Unread'),
                  _t('Por atender', 'Needs attention'),
                ];
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: AppSectionHeading(
                              title: _t(
                                'Alertas administrativas',
                                'Administrative alerts',
                              ),
                            ),
                          ),
                          if (!snapshot.hasError && sinLeer?.isNotEmpty == true)
                            IconButton(
                              icon: const Icon(Icons.done_all_rounded),
                              tooltip: _t(
                                'Marcar todas como leídas',
                                'Mark all as read',
                              ),
                              onPressed: () {
                                _marcarAlertasLeidas(sinLeer!);
                                actualizar(() {});
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final (indice, etiqueta) in opciones.indexed)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(switch (indice) {
                                    1
                                        when !snapshot.hasError &&
                                            sinLeer?.isNotEmpty == true =>
                                      '$etiqueta · ${sinLeer!.length}',
                                    2
                                        when !snapshot.hasError &&
                                            pendientes?.isNotEmpty == true =>
                                      '$etiqueta · ${pendientes!.length}',
                                    _ => etiqueta,
                                  }),
                                  selected: filtro == indice,
                                  showCheckmark: false,
                                  onSelected: (_) =>
                                      actualizar(() => filtro = indice),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: switch (visibles) {
                          _ when cargando => _estadoAlertas(
                            _t('Cargando alertas…', 'Loading alerts…'),
                            cargando: true,
                          ),
                          _ when snapshot.hasError || visibles == null =>
                            _estadoAlertas(
                              _t(
                                'No se pudieron cargar las alertas',
                                'Could not load alerts',
                              ),
                              icono: Icons.error_outline,
                              reintentar: _sincronizar,
                            ),
                          [] => _estadoAlertas(
                            filtro == 2
                                ? _t(
                                    'No hay acciones pendientes',
                                    'No pending actions',
                                  )
                                : _t('No hay alertas nuevas', 'No new alerts'),
                            icono: Ionicons.notificationsOutline,
                          ),
                          final filas? => RefreshIndicator(
                            onRefresh: _sincronizar,
                            child: ListView.separated(
                              physics: const AlwaysScrollableScrollPhysics(),
                              itemCount: filas.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, indice) => AppSurfaceCard(
                                child: _filaAlerta(
                                  filas[indice],
                                  () => Navigator.pop(context, filas[indice]),
                                ),
                              ),
                            ),
                          ),
                          _ => const SizedBox.shrink(),
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    _alertasAbiertas = false;
    if (mounted && alerta != null) _abrirAlerta(alerta);
  }

  Widget _estadoAlertas(
    String mensaje, {
    IconData? icono,
    bool cargando = false,
    Future<void> Function()? reintentar,
  }) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (cargando) const CircularProgressIndicator(),
        if (icono != null) _iconoEnFondo(icono, grande: true),
        const SizedBox(height: 12),
        Text(
          mensaje,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (reintentar != null) ...[
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: reintentar,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(_t('Reintentar', 'Retry')),
          ),
        ],
      ],
    ),
  );

  Widget _iconoEnFondo(IconData icono, {bool grande = false, Color? color}) {
    final tinta = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      width: grande ? 54 : 38,
      height: grande ? 54 : 38,
      decoration: BoxDecoration(
        color: tinta.withValues(alpha: .15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icono, size: grande ? 27 : 20, color: tinta),
    );
  }

  Widget _filaAlerta(DatosRpc alerta, VoidCallback abrir) => ListTile(
    dense: true,
    leading: _iconoEnFondo(_iconoAlerta(alerta['tipo'])),
    title: Text(_tipoAlerta(alerta['tipo'])),
    subtitle: Text(
      [
        if (alerta['reporte'] case final Map reporte)
          if (ReporteAyuda.desdeRpc(reporte).numeroVisible
              case final String numero)
            numero,
        if (alerta['titulo'] case final String titulo)
          switch (titulo) {
            'mantenimiento.activar' => _t(
              'Activación de mantenimiento',
              'Maintenance activation',
            ),
            'mantenimiento.desactivar' => _t(
              'Fin de mantenimiento',
              'Maintenance end',
            ),
            'usuarios.bloquear' => _t(
              'Suspensión estudiantil',
              'Student suspension',
            ),
            'usuarios.reactivar' => _t(
              'Reactivación estudiantil',
              'Student reactivation',
            ),
            'notificaciones.masivas' => _t(
              'Notificación masiva',
              'Mass notification',
            ),
            _ => titulo,
          },
        if (alerta['pendiente'] == true)
          _t('Acción pendiente', 'Action pending'),
        if (DateTime.tryParse('${alerta['fecha']}') case final fecha?)
          fechaAyuda(context, fecha),
      ].join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: !_leidas.contains(alerta['id'])
        ? Tooltip(
            message: _t('Sin leer', 'Unread'),
            child: Icon(
              Icons.circle,
              size: 8,
              color: Theme.of(context).colorScheme.primary,
            ),
          )
        : const Icon(Icons.chevron_right),
    onTap: abrir,
  );

  void _marcarAlertasLeidas(List<DatosRpc> alertas) {
    setState(
      () => _leidas.addAll(alertas.map((alerta) => alerta['id'] as String)),
    );
    final preferencias = _preferencias;
    if (preferencias != null) {
      unawaited(
        preferencias
            .guardarAlertasLeidas(
              _leidas.toList().reversed.take(300).toList().reversed.toList(),
            )
            .catchError((Object _) {}),
      );
    }
  }

  void _abrirAlerta(DatosRpc alerta) {
    _marcarAlertasLeidas([alerta]);
    if (alerta['reporte'] case final Map reporte) {
      if (_veReportes && alerta['tipo'] == 'mensaje') {
        unawaited(_abrirChatAlerta(ReporteAyuda.desdeRpc(reporte).id));
      } else if (_veReportes) {
        _abrirReporte(ReporteAyuda.desdeRpc(reporte));
      }
    } else if (widget.contexto.permite(
      ModuloAdministrativo.solicitudes.permiso,
    )) {
      unawaited(
        _abrirPagina(
          ModuloAdministrativo.solicitudes.titulo,
          ModuloAdministrativoView(
            modulo: ModuloAdministrativo.solicitudes,
            contexto: widget.contexto,
            repositorio: widget.repositorio,
            solicitudDestacada: alerta['solicitud_id'] as String?,
            solicitudCritica: alerta['tipo'] != 'solicitud_informacion',
          ),
        ),
      );
    }
  }

  Future<void> _abrirChatAlerta(String id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ConversacionReporteAyuda(
          id: id,
          repositorio: widget.repositorio,
          adjuntos: widget.adjuntos,
          soporte: true,
        ),
      ),
    );
    if (mounted) await _sincronizar();
  }

  List<Widget> _atencion() => [
    const SizedBox(height: 20),
    Row(
      children: [
        Expanded(
          child: _Seccion(_t('Requiere tu atención', 'Needs your attention')),
        ),
        TextButton(
          onPressed: () => _mostrarAlertas(filtroInicial: 2),
          child: Text(_t('Ver todas', 'View all')),
        ),
      ],
    ),
    const SizedBox(height: 8),
    FutureBuilder<DatosRpc>(
      future: _datosTitular,
      builder: (context, snapshot) {
        final pendientes = _alertas(snapshot.data)
            ?.where((alerta) => alerta['pendiente'] == true)
            .toList();
        if (pendientes == null &&
            _datosTitular != null &&
            snapshot.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator();
        }
        if (snapshot.hasError || pendientes == null) {
          return AppSurfaceCard(
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(_t('Alertas no disponibles', 'Alerts unavailable')),
              trailing: IconButton(
                onPressed: _sincronizar,
                tooltip: _t('Reintentar', 'Retry'),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ),
          );
        }
        return AppSurfaceCard(
          child: pendientes.isEmpty
              ? ListTile(
                  leading: const Icon(Icons.checklist_outlined),
                  title: Text(
                    _t('No hay acciones pendientes', 'No pending actions'),
                  ),
                )
              : Column(
                  children: [
                    for (final alerta in pendientes.take(4))
                      _filaAlerta(alerta, () => _abrirAlerta(alerta)),
                  ],
                ),
        );
      },
    ),
  ];

  void _sincronizarEnSegundoPlano() =>
      unawaited(_sincronizar(silencioso: true));

  Future<void> _sincronizar({bool silencioso = false}) {
    if (_actualizando case final Future<void> activa) return activa;
    return _actualizando = _actualizarDatos(silencioso: silencioso)
        .whenComplete(() => _actualizando = null);
  }

  Future<void> _actualizarDatos({required bool silencioso}) async {
    if (!mounted) return;
    final ruta = ModalRoute.of(context);
    if (ruta?.isCurrent == false && !_alertasAbiertas) return;
    if (silencioso) {
      final pagina = _pagina;
      final inicio = _datosTitular;
      final resumen = _resumen;
      final inicioNuevo = _titular?.inicioTitular();
      await Future.wait([
        if (inicioNuevo != null)
          inicioNuevo.then((datos) {
            if (mounted && identical(_datosTitular, inicio)) {
              _datosTitular = Future.value(datos);
            }
          }),
        if (_veReportes && (_tab == 0 || _tab == 1))
          _consultarResumen(inicioNuevo).then((datos) {
            if (mounted && identical(_resumen, resumen)) {
              setState(() {
                _resumen = Future.value(datos);
              });
            }
          }),
        if (_tab == 1 && _veReportes && _reporte == null)
          _consultarReportes().then((datos) {
            if (mounted && identical(_pagina, pagina)) {
              setState(() {
                _pagina = Future.value(datos);
              });
            }
          }),
      ]).then<void>((_) {}, onError: (Object _) {});
      return;
    }
    final nuevas = <Future<Object?>>[];
    setState(() {
      if (_titular case final titular?) {
        nuevas.add(_datosTitular = titular.inicioTitular());
      }
      if (_tab == 0 || _tab == 3) {
        if (_veReportes && _tab == 0) {
          nuevas.add(_resumen = _consultarResumen(_datosTitular));
        }
        if (_veEstadisticas) {
          nuevas.add(_estadisticas = widget.repositorio.estadisticas());
        }
      }
      if (_tab == 1 && _veReportes) {
        nuevas.add(_resumen = _consultarResumen(_datosTitular));
        nuevas.add(_pagina = _consultarReportes());
      }
    });
    await Future.wait(nuevas).then<void>((_) {}, onError: (Object _) {});
  }

  @override
  void didUpdateWidget(PanelAdministrativo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_titular == null) {
      _datosTitular = null;
    } else {
      _datosTitular ??= _titular!.inicioTitular();
    }
    if (!_veReportes) {
      _resumen = null;
      _pagina = null;
      _cursor = null;
      _paginasPrevias.clear();
      _reporte = null;
      if (_tab == 1) _tab = 0;
    } else if (!oldWidget.contexto.permite('ayuda.gestionar')) {
      _resumen = _consultarResumen(_datosTitular);
    }
    if (!_veEstadisticas) {
      _estadisticas = null;
      if (_tab == 3) _tab = 0;
    } else {
      _estadisticas ??= widget.repositorio.estadisticas();
    }
    final modulo = _modulo;
    if (modulo != null && !widget.contexto.permite(modulo.permiso)) {
      _modulo = null;
    }
  }

  String get _rol => switch (widget.contexto.rol) {
    RolAdministrativo.principal => _t(
      'Administrador Principal',
      'Principal Administrator',
    ),
    RolAdministrativo.secundario => _t(
      'Administrador Secundario',
      'Secondary Administrator',
    ),
    RolAdministrativo.analista => _t('Analista', 'Analyst'),
    null => '',
  };

  void _irATab(int tab) => setState(() {
    _tab = tab;
    _barraVisible = true;
    _modulo = null;
    _reporte = null;
    if (tab == 1 && _veReportes) _pagina ??= _consultarReportes();
    if (tab == 0 && _veReportes) _resumen ??= _consultarResumen(_datosTitular);
    if (tab == 0) _datosTitular ??= _titular?.inicioTitular();
    if (tab == 0 && _veEstadisticas) {
      _estadisticas = widget.repositorio.estadisticas();
    }
  });

  void _abrirModulo(ModuloAdministrativo modulo) {
    if (!widget.contexto.permite(modulo.permiso)) {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.lock_outline),
          title: Text(
            _t(
              'No tienes permisos para esta acción.',
              'You do not have permission for this action.',
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_t('Entendido', 'OK')),
            ),
          ],
        ),
      );
      return;
    }
    if (_nuevoPanel) {
      unawaited(
        _abrirPagina(
          modulo.titulo,
          ModuloAdministrativoView(
            modulo: modulo,
            contexto: widget.contexto,
            repositorio: widget.repositorio,
          ),
        ),
      );
      return;
    }
    setState(() {
      _tab = 2;
      _modulo = modulo;
    });
  }

  Future<void> _abrirPagina(String titulo, Widget contenido) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppTransparentAppBar(title: titulo),
          body: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: [contenido],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (mounted) unawaited(_sincronizar(silencioso: true));
  }

  void _abrirReporte(ReporteAyuda reporte) {
    if (!_nuevoPanel) {
      setState(() => _reporte = reporte);
      return;
    }
    unawaited(
      _abrirPagina(
        _t('Detalle del reporte', 'Report details'),
        DetalleReporteAyudaView(
          id: reporte.id,
          repositorio: widget.repositorio,
          soporte: widget.repositorio,
          adjuntos: widget.adjuntos,
        ),
      ),
    );
  }

  void _abrirPerfil() {
    unawaited(
      Navigator.of(context)
          .push<void>(
            MaterialPageRoute(
              builder: (_) => PerfilAdministrativoPage(
                contexto: widget.contexto,
                rol: _rol,
                uid: widget.uid,
                correo: widget.correo,
                correoVerificado: widget.correoVerificado,
                cerrarSesion: widget.cerrarSesion == null ? null : _salir,
              ),
            ),
          )
          .then((_) {
            if (mounted) return _cargarPreferencias(alEntrar: false);
          }),
    );
  }

  void _volver() => setState(() {
    _modulo = null;
    _reporte = null;
    if (_tab == 1 && _veReportes) _pagina ??= _consultarReportes();
  });

  Future<PaginaReportesAyuda> _consultarReportes() =>
      widget.repositorio.reportes(cursor: _cursor, filtros: _filtros);

  void _buscarNumero() {
    final consulta = _numero.text.trim();
    final entrada = consulta.replaceFirst('#', '');
    final numero = int.tryParse(entrada);
    if (!_nuevoPanel && entrada.isNotEmpty && (numero == null || numero <= 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              'Introduce un número de reporte válido.',
              'Enter a valid report number.',
            ),
          ),
        ),
      );
      return;
    }
    _aplicarFiltros(
      FiltrosReportes(
        numero: numero != null && numero > 0 ? numero : null,
        consulta: _nuevoPanel && numero == null && consulta.isNotEmpty
            ? consulta
            : null,
        estado: _filtros.estado,
        categoria: _filtros.categoria,
        prioridad: _filtros.prioridad,
        asignacion: _filtros.asignacion,
      ),
    );
  }

  void _aplicarFiltros(FiltrosReportes filtros) => setState(() {
    _filtros = filtros;
    _cursor = null;
    _paginasPrevias.clear();
    _pagina = _consultarReportes();
  });

  Widget _filtrosRapidos() => FutureBuilder<ResumenOperativo>(
    future: _resumen,
    builder: (context, snapshot) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final estado in <EstadoReporte?>[null, ...EstadoReporte.values])
            Padding(
              padding: const EdgeInsets.only(right: 7),
              child: ChoiceChip(
                showCheckmark: false,
                label: Text(
                  [
                    if (estado == null)
                      _t('Todos', 'All')
                    else
                      etiquetaEstadoReporte(estado),
                    if ((estado == null
                            ? snapshot.data?.total
                            : snapshot.data?.porEstado[estado.codigo])
                        case final total?)
                      '$total',
                  ].join(' · '),
                ),
                selected: estado?.codigo == _filtros.estado,
                onSelected: (_) => _aplicarFiltros(
                  FiltrosReportes(
                    estado: estado?.codigo,
                    categoria: _filtros.categoria,
                    prioridad: _filtros.prioridad,
                    asignacion: _filtros.asignacion,
                    consulta: _filtros.consulta,
                    numero: _filtros.numero,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Future<void> _configurarFiltros() async {
    final valores = await formularioAyuda(
      context,
      titulo: _t('Filtrar reportes', 'Filter reports'),
      confirmar: _t('Aplicar filtros', 'Apply filters'),
      adaptable: _nuevoPanel,
      contenidoAdicional: _nuevoPanel
          ? TextButton(
              onPressed: () => Navigator.pop(context, ['', '', '', 'todos']),
              child: Text(_t('Limpiar filtros', 'Clear filters')),
            )
          : null,
      campos: [
        CampoAyuda(
          _t('Estado', 'Status'),
          inicial: _filtros.estado ?? '',
          opciones: {
            '': _t('Todos los estados', 'All statuses'),
            for (final estado in EstadoReporte.values)
              estado.codigo: etiquetaEstadoReporte(estado),
          },
        ),
        CampoAyuda(
          _t('Categoría', 'Category'),
          inicial: _filtros.categoria ?? '',
          opciones: {
            '': _t('Todas las categorías', 'All categories'),
            ...categoriasAyuda(),
          },
        ),
        CampoAyuda(
          _t('Prioridad', 'Priority'),
          inicial: _filtros.prioridad ?? '',
          opciones: {
            '': _t('Todas las prioridades', 'All priorities'),
            for (final prioridad in ['baja', 'media', 'alta', 'critica'])
              prioridad: _prioridad(prioridad),
          },
        ),
        CampoAyuda(
          _t('Responsable', 'Assignee'),
          inicial: _filtros.asignacion,
          opciones: {
            'todos': _t('Todos', 'All'),
            'mios': _t('Asignados a mí', 'Assigned to me'),
            'sin_asignar': _t('Sin asignar', 'Unassigned'),
          },
        ),
      ],
    );
    if (!mounted || valores == null || !_veReportes) return;
    String? valor(int posicion) =>
        valores[posicion].isEmpty ? null : valores[posicion];
    _aplicarFiltros(
      FiltrosReportes(
        estado: valor(0),
        categoria: valor(1),
        prioridad: valor(2),
        asignacion: valores[3],
        numero: _filtros.numero,
        consulta: _filtros.consulta,
      ),
    );
  }

  Future<void> _salir() async {
    final cerrar = widget.cerrarSesion;
    if (cerrar == null || _cerrandoSesion) return;
    setState(() => _cerrandoSesion = true);
    try {
      await cerrar();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t('Vuelve a intentar cerrar sesión.', 'Try signing out again.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _cerrandoSesion = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_nuevoPanel) return _panelTitular(context);
    final enDetalle = _modulo != null || _reporte != null;
    final titulo =
        _modulo?.titulo ??
        (_reporte != null
            ? _t('Detalle del reporte', 'Report details')
            : switch (_tab) {
                1 => _t('Reportes', 'Reports'),
                2 => _t('Más', 'More'),
                _ => 'EducFlow AI',
              });
    final tabs = [0, if (_veReportes) 1, 2];
    final colores = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !enDetalle,
      onPopInvokedWithResult: (salio, _) {
        if (!salio && enDetalle) _volver();
      },
      child: Scaffold(
        appBar: AppTransparentAppBar(
          title: titulo,
          leading: enDetalle
              ? BackButton(onPressed: _volver)
              : Icon(
                  Icons.school_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
          actions: [
            if (widget.cerrarSesion != null)
              IconButton(
                tooltip: _t('Cerrar sesión', 'Sign out'),
                onPressed: _cerrandoSesion ? null : _salir,
                icon: const Icon(Icons.logout_outlined),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                key: ValueKey((_tab, _modulo, _reporte?.id)),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  if (widget.vistaPrevia || widget.datosSimulados)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: colores.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: colores.outlineVariant),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.science_outlined,
                                color: colores.primary,
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _t(
                                    'Vista local · Datos simulados',
                                    'Local preview · Sample data',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ..._contenido(context),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: AppSurfaceCard(
                child: NavigationBarTheme(
                  data: NavigationBarThemeData(
                    indicatorColor: colores.primary.withValues(alpha: 0.18),
                    iconTheme: WidgetStateProperty.resolveWith(
                      (states) => IconThemeData(
                        color: states.contains(WidgetState.selected)
                            ? colores.primary
                            : colores.onSurfaceVariant,
                      ),
                    ),
                  ),
                  child: NavigationBar(
                    height: 62,
                    backgroundColor: Colors.transparent,
                    selectedIndex: tabs.indexOf(_tab),
                    onDestinationSelected: (index) => _irATab(tabs[index]),
                    destinations: [
                      NavigationDestination(
                        icon: const Icon(Icons.home_outlined),
                        selectedIcon: const Icon(Icons.home),
                        label: _t('Inicio', 'Home'),
                      ),
                      if (_veReportes)
                        NavigationDestination(
                          icon: const Icon(Icons.assignment_outlined),
                          selectedIcon: const Icon(Icons.assignment),
                          label: _t('Reportes', 'Reports'),
                        ),
                      NavigationDestination(
                        icon: const Icon(Icons.more_horiz),
                        label: _t('Más', 'More'),
                      ),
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

  Widget _panelTitular(BuildContext context) {
    final destinos = <(int, IconData, String)>[
      (0, Ionicons.home, _t('Inicio', 'Home')),
      if (_veReportes)
        (1, Ionicons.documentTextOutline, _t('Reportes', 'Reports')),
      if (_veEstadisticas)
        (3, Ionicons.barChartOutline, _t('Estadísticas', 'Statistics')),
      (2, Ionicons.gridOutline, _t('Gestión', 'Management')),
    ];
    final titulo = destinos.firstWhere((destino) => destino.$1 == _tab).$3;
    final descripcion = switch (_tab) {
      1 => _t(
        'Bandeja operativa del Centro de Ayuda',
        'Help Center report inbox',
      ),
      2 => _t(
        'Administra cuentas, operaciones y comunicaciones',
        'Manage accounts, operations and communications',
      ),
      3 => _t(
        'Actividad de reportes y cuentas estudiantiles',
        'Report and student account activity',
      ),
      _ => null,
    };
    final progreso = _progresoEncabezado[_tab] ?? 0;
    return PopScope(
      canPop: _tab == 0 && !kIsWeb,
      onPopInvokedWithResult: (salio, _) {
        if (!salio && _tab != 0) _irATab(0);
      },
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (notificacion) {
                        if (notificacion.depth != 0 ||
                            notificacion.metrics.axis != Axis.vertical) {
                          return false;
                        }
                        if (descripcion != null) {
                          final nuevo =
                              ((notificacion.metrics.pixels - 18) / 85).clamp(
                                0.0,
                                1.0,
                              );
                          if (nuevo != progreso) {
                            setState(() => _progresoEncabezado[_tab] = nuevo);
                          }
                        }
                        if (notificacion is UserScrollNotification) {
                          final visible =
                              notificacion.metrics.pixels <= 0 ||
                              notificacion.direction ==
                                  ScrollDirection.forward ||
                              notificacion.direction == ScrollDirection.idle;
                          if (visible != _barraVisible) {
                            setState(() => _barraVisible = visible);
                          }
                        }
                        return false;
                      },
                      child: RefreshIndicator(
                        onRefresh: _sincronizar,
                        child: ListView(
                          key: PageStorageKey(_tab),
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(
                            16,
                            18,
                            16,
                            110 + MediaQuery.viewPaddingOf(context).bottom,
                          ),
                          children: [
                            if (widget.datosSimulados)
                              ListTile(
                                dense: true,
                                leading: const Icon(Icons.science_outlined),
                                title: Text(
                                  _t(
                                    'Vista local · Datos simulados',
                                    'Local preview · Sample data',
                                  ),
                                ),
                              ),
                            if (descripcion != null) ...[
                              Opacity(
                                opacity: (1 - progreso * 2).clamp(0.0, 1.0),
                                child: AppSectionHeading(
                                  title: titulo,
                                  subtitle: descripcion,
                                ),
                              ),
                              const SizedBox(height: 20),
                            ],
                            ...(_tab == 3
                                ? switch (widget.repositorio) {
                                    final ConsultasTitular repo => [
                                      EstadisticasTitularView(
                                        repositorio: repo,
                                      ),
                                    ],
                                    _ => _metricasMensuales(),
                                  }
                                : _contenido(context)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (descripcion != null && progreso > 0.5)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AppScrollHeader(
                  progress: progreso * 2 - 1,
                  title: titulo,
                  passThroughBackground: true,
                ),
              ),
            ValueListenableBuilder(
              valueListenable: _inicioTitular,
              builder: (context, datos, _) => FutureBuilder<DatosRpc>(
                future: datos,
                builder: (context, snapshot) =>
                    BarraNavegacionFlotante.destinos(
                      visible:
                          _barraVisible &&
                          MediaQuery.viewInsetsOf(context).bottom == 0,
                      seleccionado: destinos.indexWhere(
                        (destino) => destino.$1 == _tab,
                      ),
                      destinos: [
                        for (final (tab, icono, etiqueta) in destinos)
                          (
                            icono: icono,
                            etiqueta: etiqueta,
                            abrir: () => _irATab(tab),
                          ),
                      ],
                      etiquetaConAvisos: _t('Reportes', 'Reports'),
                      avisos:
                          (snapshot.data?['reportes_con_mensajes_sin_leer']
                              as int?) ??
                          _alertas(snapshot.data)
                              ?.where((a) => a['tipo'] == 'mensaje')
                              .length ??
                          0,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _contenido(BuildContext context) {
    final modulo = _modulo;
    final reporte = _reporte;
    if (modulo != null) {
      if (!widget.vistaPrevia) {
        return [
          ModuloAdministrativoView(
            key: ValueKey(modulo),
            modulo: modulo,
            contexto: widget.contexto,
            repositorio: widget.repositorio,
          ),
        ];
      }
      return [
        AppSectionHeading(
          title: modulo.titulo,
          subtitle: _t('Módulo en preparación', 'Module in development'),
        ),
        const SizedBox(height: 16),
        AppSurfaceCard(
          child: ListTile(
            leading: Icon(modulo.icono),
            title: Text(
              _t(
                'Todavía sin operaciones disponibles',
                'Operations are coming later',
              ),
            ),
          ),
        ),
      ];
    }
    if (reporte != null) {
      if (!widget.vistaPrevia) {
        return [
          DetalleReporteAyudaView(
            key: ValueKey(reporte.id),
            id: reporte.id,
            repositorio: widget.repositorio,
            soporte: widget.repositorio,
            adjuntos: widget.adjuntos,
            onCambio: () => _pagina = null,
          ),
        ];
      }
      return [
        AppSectionHeading(
          title: reporte.titulo,
          subtitle: etiquetaEstadoReporte(reporte.estado),
        ),
        const SizedBox(height: 16),
        AppSurfaceCard(
          child: ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(
              _t(
                'Conversación y gestión en preparación',
                'Conversation and management are coming later',
              ),
            ),
          ),
        ),
      ];
    }
    return switch (_tab) {
      1 => _reportes(),
      2 => _mas(),
      _ => _inicio(context),
    };
  }

  List<Widget> _inicio(BuildContext context) {
    final nombre = widget.contexto.nombre?.trim();
    final accesos =
        [
          ModuloAdministrativo.usuarios,
          ModuloAdministrativo.solicitudes,
          ModuloAdministrativo.administradores,
          ModuloAdministrativo.auditoria,
          ModuloAdministrativo.mantenimiento,
          ModuloAdministrativo.mensajes,
          ModuloAdministrativo.notificaciones,
        ].where(
          (modulo) =>
              widget.contexto.permite(modulo.permiso) &&
              (!_nuevoPanel ||
                  const {
                    ModuloAdministrativo.usuarios,
                    ModuloAdministrativo.mantenimiento,
                    ModuloAdministrativo.mensajes,
                    ModuloAdministrativo.notificaciones,
                  }.contains(modulo)),
        );

    return [
      if (_nuevoPanel)
        AppHomeHeader(
          saludo: nombre == null || nombre.isEmpty
              ? _t('Inicio', 'Home')
              : _t(
                  'Hola, ${nombre.split(RegExp(r'\s+')).first}',
                  'Hi, ${nombre.split(RegExp(r'\s+')).first}',
                ),
          subtitulo: '$_rol · ${_t('Titular', 'Account holder')}',
          acciones: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _campana(),
              if (widget.contexto.permite('perfil.ver'))
                AppPressable(
                  child: Tooltip(
                    message: _t(
                      'Perfil administrativo',
                      'Administrator profile',
                    ),
                    child: InkWell(
                      onTap: _abrirPerfil,
                      borderRadius: BorderRadius.circular(15),
                      child: AppHomeAvatar(
                        iniciales: (nombre ?? '')
                            .split(RegExp(r'\s+'))
                            .where((parte) => parte.isNotEmpty)
                            .take(2)
                            .map(
                              (parte) => parte.characters.first.toUpperCase(),
                            )
                            .join(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        )
      else
        AppSurfaceCard(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 10,
            ),
            leading: CircleAvatar(
              child: nombre == null || nombre.isEmpty
                  ? const Icon(Icons.person_outline)
                  : Text(
                      nombre
                          .trim()
                          .split(RegExp(r'\s+'))
                          .take(2)
                          .map((p) => p.characters.first.toUpperCase())
                          .join(),
                    ),
            ),
            title: Text(
              nombre == null || nombre.isEmpty
                  ? _t('Inicio', 'Home')
                  : _t('Hola, $nombre', 'Hello, $nombre'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_rol),
                if (widget.contexto.esTitular)
                  Text(
                    _t('Titular', 'Account holder'),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
              ],
            ),
            trailing: widget.contexto.permite('perfil.ver')
                ? const Icon(Icons.chevron_right)
                : null,
            onTap: widget.contexto.permite('perfil.ver')
                ? () => _irATab(2)
                : null,
          ),
        ),
      if (_datosTitular != null) ...[
        const SizedBox(height: 12),
        FutureBuilder<DatosRpc>(
          future: _datosTitular,
          builder: (context, snapshot) {
            final datos = snapshot.data;
            final operacion = datos?['operacion'];
            final (icono, tono, estado) = switch (operacion) {
              {'mantenimiento_activo': true} => (
                Icons.build_outlined,
                Colors.orange,
                _t('Mantenimiento activo', 'Maintenance is active'),
              ),
              {'programado': true} => (
                Icons.event_outlined,
                Theme.of(context).colorScheme.primary,
                _t('Mantenimiento programado', 'Scheduled maintenance'),
              ),
              {'mantenimiento_activo': false} => (
                Icons.check_circle_outline,
                Colors.teal,
                _t('Servicio operativo', 'Service available'),
              ),
              _ => (
                Icons.info_outline,
                Theme.of(context).colorScheme.onSurfaceVariant,
                _t('Estado no disponible', 'Status unavailable'),
              ),
            };
            return AppSurfaceCard(
              child: ListTile(
                dense: _nuevoPanel,
                leading: CircleAvatar(
                  backgroundColor: tono.withValues(alpha: .14),
                  foregroundColor: tono,
                  child: Icon(icono, size: 20),
                ),
                title: Text(estado),
                subtitle: Text(switch (datos?['estudiantes']) {
                  final int total => _t(
                    '$total estudiantes registrados',
                    '$total registered students',
                  ),
                  _ => _t(
                    'Cifra de estudiantes no disponible',
                    'Student count unavailable',
                  ),
                }),
              ),
            );
          },
        ),
      ],
      if (_veReportes) ...[
        const SizedBox(height: 28),
        _Seccion(_t('Resumen operativo', 'Operations overview')),
        const SizedBox(height: 10),
        FutureBuilder<ResumenOperativo>(
          future: _resumen,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _error(
                () => setState(() {
                  _resumen = widget.repositorio.resumen();
                }),
              );
            }
            final resumen = snapshot.data;
            if (resumen == null) return const LinearProgressIndicator();
            final indicadores = [
              (
                _t('Reportes totales', 'Total reports'),
                resumen.total,
                Icons.assignment_outlined,
              ),
              (
                _t('Por atender', 'Pending review'),
                resumen.pendientes,
                Icons.schedule,
              ),
              (
                _t('Sin asignar', 'Unassigned'),
                resumen.sinAsignar,
                Icons.person_add_alt_outlined,
              ),
              (
                resumen.asignados == null
                    ? _t('Asignados a mí', 'Assigned to me')
                    : _t('Asignados', 'Assigned'),
                resumen.asignados ?? resumen.asignadosAMi,
                Icons.person_outline,
              ),
            ];
            return LayoutBuilder(
              builder: (context, constraints) {
                final columnas = constraints.maxWidth >= 620 ? 4 : 2;
                final ancho =
                    (constraints.maxWidth - 10 * (columnas - 1)) / columnas;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final (etiqueta, valor, icono) in indicadores)
                      SizedBox(
                        width: ancho,
                        child: AppSurfaceCard(
                          child: Padding(
                            padding: EdgeInsets.all(_nuevoPanel ? 10 : 14),
                            child: Row(
                              children: [
                                _iconoEnFondo(icono),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '$valor',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge,
                                      ),
                                      Text(
                                        etiqueta,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ],
      if (_veEstadisticas && !_nuevoPanel) ..._metricasMensuales(),
      if (_nuevoPanel) ..._atencion(),
      if (_datosTitular != null) ...[
        const SizedBox(height: 24),
        _Seccion(
          _t(
            'Reportes de los últimos siete días',
            'Reports in the last seven days',
          ),
        ),
        const SizedBox(height: 8),
        FutureBuilder<DatosRpc>(
          future: _datosTitular,
          builder: (context, snapshot) {
            final lista = snapshot.data?['actividad_reportes'];
            if (lista == null &&
                snapshot.connectionState == ConnectionState.waiting) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError || lista is! List || lista.isEmpty) {
              return AppSurfaceCard(
                child: ListTile(
                  title: Text(
                    _t('Actividad no disponible', 'Activity unavailable'),
                  ),
                ),
              );
            }
            final filas = filasRpc(lista);
            final cantidades = filas
                .map((fila) => fila['cantidad'] as int)
                .toList();
            final maximo = cantidades.reduce((a, b) => a > b ? a : b);
            final colores = Theme.of(context).colorScheme;
            final local = MaterialLocalizations.of(context);
            return AppSurfaceCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    for (final (i, fila) in filas.indexed)
                      Expanded(
                        child: Column(
                          children: [
                            Text('${cantidades[i]}'),
                            const SizedBox(height: 4),
                            SizedBox(
                              height: 48,
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: Container(
                                  width: 18,
                                  height: maximo == 0
                                      ? 2
                                      : 2 + 46.0 * cantidades[i] / maximo,
                                  decoration: BoxDecoration(
                                    color: colores.primary,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            if (DateTime.tryParse('${fila['dia']}')
                                case final fecha?)
                              Tooltip(
                                message: local.formatFullDate(fecha),
                                child: Text('${fecha.day}/${fecha.month}'),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
      if ((!_nuevoPanel && _veReportes) || accesos.isNotEmpty) ...[
        const SizedBox(height: 26),
        _Seccion(_t('Accesos rápidos', 'Quick links')),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final columnas = _nuevoPanel && constraints.maxWidth < 440 ? 2 : 3;
            final ancho =
                (constraints.maxWidth - 10 * (columnas - 1)) / columnas;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (_veReportes && !_nuevoPanel)
                  _accesoRapido(
                    ancho,
                    _t('Bandeja de reportes', 'Report inbox'),
                    Icons.assignment_outlined,
                    () => _irATab(1),
                  ),
                for (final modulo in accesos)
                  _accesoRapido(
                    ancho,
                    modulo.titulo,
                    modulo.icono,
                    () => _abrirModulo(modulo),
                  ),
              ],
            );
          },
        ),
      ],
    ];
  }

  List<Widget> _metricasMensuales() => [
    const SizedBox(height: 24),
    _Seccion(_t('Estadísticas mensuales', 'Monthly statistics')),
    const SizedBox(height: 10),
    FutureBuilder<DatosRpc>(
      future: _estadisticas,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _error(
            () => setState(() {
              _estadisticas = widget.repositorio.estadisticas();
            }),
          );
        }
        final datos = snapshot.data;
        if (datos == null) return const LinearProgressIndicator();
        final mes = DateTime.tryParse(datos['mes'] as String? ?? '');
        return AppSurfaceCard(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.bar_chart),
                title: Text(
                  mes == null
                      ? _t('Reportes recibidos', 'Reports received')
                      : MaterialLocalizations.of(context).formatMonthYear(mes),
                ),
                subtitle: Text(
                  datos['datos_restringidos'] == true &&
                          datos['reportes_recibidos'] == null
                      ? _t(
                          'Sin muestra suficiente para publicar cifras',
                          'Not enough data to publish figures',
                        )
                      : _t(
                          'Reportes recibidos durante el mes',
                          'Reports received during the month',
                        ),
                ),
                trailing: datos['reportes_recibidos'] == null
                    ? null
                    : Text('${datos['reportes_recibidos']}'),
              ),
              if (datos['por_categoria'] case final List categorias)
                for (final datos in filasRpc(categorias))
                  ListTile(
                    dense: true,
                    title: Text(
                      categoriasAyuda()[datos['categoria']] ??
                          '${datos['categoria']}',
                    ),
                    trailing: Text('${datos['cantidad']}'),
                  ),
            ],
          ),
        );
      },
    ),
  ];

  Widget _accesoRapido(
    double ancho,
    String texto,
    IconData icono,
    VoidCallback abrir,
  ) => SizedBox(
    width: ancho,
    child: AppSurfaceCard(
      child: InkWell(
        onTap: abrir,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              _iconoEnFondo(icono),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  texto,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  List<Widget> _reportes() => [
    if (!_nuevoPanel) ...[
      Row(
        children: [
          Expanded(
            child: AppSectionHeading(
              title: _t('Centro de Ayuda', 'Help Center'),
              subtitle: _t(
                'Bandeja operativa de reportes',
                'Support report inbox',
              ),
            ),
          ),
          if (!widget.vistaPrevia)
            IconButton(
              onPressed: _sincronizar,
              tooltip: _t('Actualizar bandeja', 'Refresh inbox'),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      const SizedBox(height: 20),
    ],
    Row(
      children: [
        if (_nuevoPanel)
          Expanded(
            child: AppSearchField(
              controller: _numero,
              label: _t(
                'Número, título o estudiante',
                'Number, title or student',
              ),
              clearLabel: _t('Limpiar búsqueda', 'Clear search'),
              onSubmitted: (_) => _buscarNumero(),
            ),
          )
        else if (!widget.vistaPrevia)
          Expanded(
            child: TextField(
              controller: _numero,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _buscarNumero(),
              decoration: InputDecoration(
                labelText: _t(
                  'Buscar número de reporte',
                  'Search report number',
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide.none,
                ),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: _buscarNumero,
                  tooltip: _t('Buscar', 'Search'),
                ),
              ),
            ),
          ),
        IconButton(
          tooltip: _t('Filtros', 'Filters'),
          onPressed: _configurarFiltros,
          icon: const Icon(Icons.filter_list),
        ),
        if (_nuevoPanel)
          IconButton(
            onPressed: _sincronizar,
            tooltip: _t('Actualizar bandeja', 'Refresh inbox'),
            icon: const Icon(Icons.refresh_rounded),
          ),
      ],
    ),
    const SizedBox(height: 12),
    if (_nuevoPanel) _filtrosRapidos(),
    const SizedBox(height: 8),
    FutureBuilder<PaginaReportesAyuda>(
      future: _pagina,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _error(
            () => setState(() {
              _pagina = _consultarReportes();
            }),
          );
        }
        final pagina = snapshot.data;
        if (pagina == null) return const LinearProgressIndicator();
        if (pagina.reportes.isEmpty) {
          return Text(_t('No hay reportes', 'No reports'));
        }
        return AppSurfaceCard(
          child: Column(
            children: [
              for (final reporte in pagina.reportes)
                ListTile(
                  leading: Icon(
                    reporte.reaperturaPendiente
                        ? Icons.lock_open_outlined
                        : Icons.description_outlined,
                    color:
                        reporte.reaperturaPendiente ||
                            reporte.prioridad == 'critica'
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                  title: Text(
                    reporte.titulo,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 5),
                      EtiquetaEstadoAyuda(
                        estado: reporte.estado,
                        confirmado: reporte.confirmacionSolucion,
                      ),
                      if (reporte.reaperturaPendiente)
                        Text(
                          _t('Reapertura pendiente', 'Reopening pending'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (reporte.numeroVisible case final String numero)
                            numero,
                          if (reporte.prioridad case final String prioridad)
                            _prioridad(prioridad),
                          if (reporte.categoria case final String categoria)
                            categoriasAyuda()[categoria] ?? categoria,
                          if (reporte.creadoEn case final DateTime fecha)
                            fechaAyuda(context, fecha),
                          reporte.responsable ??
                              _t('Sin asignar', 'Unassigned'),
                        ].join(' · '),
                      ),
                    ],
                  ),
                  trailing: reporte.mensajesSinLeer != null
                      ? Badge(
                          isLabelVisible: reporte.mensajesSinLeer! > 0,
                          label: Text('${reporte.mensajesSinLeer}'),
                          child: const Icon(Icons.chevron_right),
                        )
                      : _nuevoPanel
                      ? FutureBuilder<DatosRpc>(
                          future: _datosTitular,
                          builder: (context, snapshot) {
                            final nuevo =
                                !snapshot.hasError &&
                                (_alertas(snapshot.data)?.any(
                                      (alerta) =>
                                          alerta['tipo'] == 'mensaje' &&
                                          !_leidas.contains(alerta['id']) &&
                                          (alerta['reporte'] as Map?)?['id'] ==
                                              reporte.id,
                                    ) ??
                                    false);
                            if (!nuevo) return const Icon(Icons.chevron_right);
                            return Tooltip(
                              message: _t(
                                'Nuevo mensaje de estudiante',
                                'New student message',
                              ),
                              child: Icon(
                                Icons.circle,
                                size: 9,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            );
                          },
                        )
                      : const Icon(Icons.chevron_right),
                  onTap: () => _abrirReporte(reporte),
                ),
              if (pagina.siguienteCursor != null)
                TextButton(
                  onPressed: () => setState(() {
                    _paginasPrevias.add(_cursor);
                    _cursor = pagina.siguienteCursor;
                    _pagina = _consultarReportes();
                  }),
                  child: Text(_t('Página siguiente', 'Next page')),
                ),
              if (_paginasPrevias.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() {
                    _cursor = _paginasPrevias.removeLast();
                    _pagina = _consultarReportes();
                  }),
                  child: Text(_t('Página anterior', 'Previous page')),
                ),
            ],
          ),
        );
      },
    ),
  ];

  List<Widget> _mas() => [
    if (!_nuevoPanel) ...[
      AppSectionHeading(
        title: _t('Administración', 'Administration'),
        subtitle: _rol,
      ),
      const SizedBox(height: 20),
    ],
    if (!_nuevoPanel && widget.contexto.permite('perfil.ver')) ...[
      AppSurfaceCard(
        child: ListTile(
          leading: const Icon(Icons.account_circle_outlined),
          title: Text(
            widget.contexto.nombre ??
                _t('Perfil administrativo', 'Administrator profile'),
          ),
          subtitle: Text(_rol),
          trailing: widget.cerrarSesion == null
              ? null
              : IconButton(
                  tooltip: _t('Cerrar sesión', 'Sign out'),
                  onPressed: _cerrandoSesion ? null : _salir,
                  icon: const Icon(Icons.logout),
                ),
        ),
      ),
      const SizedBox(height: 12),
    ],
    if (_nuevoPanel) ...[
      for (final (titulo, icono, modulos) in [
        (
          _t('Cuentas y accesos', 'Accounts and access'),
          Icons.people_outline,
          [ModuloAdministrativo.usuarios, ModuloAdministrativo.administradores],
        ),
        (
          _t('Operación del sistema', 'System operations'),
          Icons.build_outlined,
          [
            ModuloAdministrativo.solicitudes,
            ModuloAdministrativo.mantenimiento,
          ],
        ),
        (
          _t('Comunicación', 'Communication'),
          Icons.campaign_outlined,
          [ModuloAdministrativo.mensajes, ModuloAdministrativo.notificaciones],
        ),
        (
          _t('Control y trazabilidad', 'Control and traceability'),
          Icons.shield_outlined,
          [ModuloAdministrativo.auditoria],
        ),
      ])
        if (modulos.any((modulo) => widget.contexto.permite(modulo.permiso)))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppSurfaceCard(
              child: ExpansionTile(
                key: PageStorageKey(titulo),
                initiallyExpanded: true,
                leading: _iconoEnFondo(icono),
                title: Text(titulo),
                children: [
                  for (final modulo in modulos)
                    if (widget.contexto.permite(modulo.permiso))
                      _enlace(
                        modulo.titulo,
                        modulo.icono,
                        () => _abrirModulo(modulo),
                      ),
                ],
              ),
            ),
          ),
    ] else
      AppSurfaceCard(
        child: Column(
          children: [
            for (final modulo in ModuloAdministrativo.values)
              if (widget.contexto.permite(modulo.permiso))
                _enlace(
                  modulo.titulo,
                  modulo.icono,
                  () => _abrirModulo(modulo),
                ),
          ],
        ),
      ),
  ];

  Widget _error(VoidCallback reintentar) => AppSurfaceCard(
    child: ListTile(
      title: Text(_t('No pudimos cargar los datos', 'Could not load data')),
      trailing: TextButton(
        onPressed: reintentar,
        child: Text(_t('Reintentar', 'Retry')),
      ),
    ),
  );

  Widget _enlace(String titulo, IconData icono, VoidCallback abrir) => ListTile(
    leading: Icon(icono),
    title: Text(titulo),
    trailing: const Icon(Icons.chevron_right),
    onTap: abrir,
  );

  String _prioridad(String codigo) => switch (codigo) {
    'baja' => _t('Baja', 'Low'),
    'media' => _t('Media', 'Medium'),
    'alta' => _t('Alta', 'High'),
    'critica' => _t('Crítica', 'Critical'),
    _ => codigo,
  };
}

class _Seccion extends StatelessWidget {
  const _Seccion(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) => Text(
    texto,
    style: Theme.of(context).textTheme.titleMedium
        ?.copyWith(fontWeight: FontWeight.w700),
  );
}
