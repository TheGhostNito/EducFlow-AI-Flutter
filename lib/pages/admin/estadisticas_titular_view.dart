import 'package:flutter/material.dart';

import '../../services/repositorio_panel_administrativo.dart';
import '../../widgets/app_section_heading.dart';
import '../../widgets/app_surface_card.dart';
import '../ayuda/detalle_reporte_ayuda.dart';
import '../ayuda/formulario_ayuda.dart';

class EstadisticasTitularView extends StatefulWidget {
  const EstadisticasTitularView({super.key, required this.repositorio});

  final ConsultasTitular repositorio;

  @override
  State<EstadisticasTitularView> createState() =>
      _EstadisticasTitularViewState();
}

enum _Seccion { resumen, reportes, usuarios }

class _EstadisticasTitularViewState extends State<EstadisticasTitularView> {
  var _seccion = _Seccion.resumen;
  var _dias = 7;
  late Future<DatosRpc> _datos = widget.repositorio.estadisticasTitular(_dias);

  void _cargar(int dias) => setState(() {
    _dias = dias;
    _datos = widget.repositorio.estadisticasTitular(dias);
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (seccion, etiqueta) in [
              (_Seccion.resumen, textoAyuda('Resumen', 'Overview')),
              (_Seccion.reportes, textoAyuda('Reportes', 'Reports')),
              (_Seccion.usuarios, textoAyuda('Usuarios', 'Users')),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(etiqueta),
                  selected: _seccion == seccion,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _seccion = seccion),
                ),
              ),
          ],
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          avatar: const Icon(Icons.calendar_month_outlined, size: 18),
          label: Text(textoAyuda('Últimos $_dias días', 'Last $_dias days')),
          onPressed: () async {
            final seleccion = await seleccionarOpcionAyuda(
              context,
              titulo: textoAyuda('Período', 'Date range'),
              opciones: {
                for (final dias in [7, 30, 90])
                  '$dias': textoAyuda('Últimos $dias días', 'Last $dias days'),
              },
              actual: '$_dias',
            );
            if (mounted && seleccion != null) _cargar(int.parse(seleccion));
          },
        ),
      ),
      const SizedBox(height: 12),
      FutureBuilder<DatosRpc>(
        future: _datos,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          final datos = snapshot.data;
          if (datos == null) {
            return AppSurfaceCard(
              child: ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text(
                  textoAyuda(
                    'Estadísticas no disponibles',
                    'Statistics unavailable',
                  ),
                ),
                trailing: IconButton(
                  tooltip: textoAyuda('Reintentar', 'Retry'),
                  onPressed: () => _cargar(_dias),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_seccion != _Seccion.reportes) ..._cuentas(datos['cuentas']),
              if (_seccion != _Seccion.usuarios)
                ..._reportes(datos['reportes']),
            ],
          );
        },
      ),
    ],
  );

  List<Widget> _cuentas(Object? datos) => [
    AppSectionHeading(
      title: textoAyuda('Cuentas estudiantiles', 'Student accounts'),
    ),
    const SizedBox(height: 8),
    if (datos case final Map cuentas)
      _indicadores([
        (
          Icons.groups_outlined,
          textoAyuda('Registradas', 'Registered'),
          cuentas['total'],
        ),
        (
          Icons.person_add_alt_outlined,
          textoAyuda('Nuevos registros', 'New registrations'),
          cuentas['nuevas'],
        ),
        (
          Icons.verified_user_outlined,
          textoAyuda('Habilitadas', 'Enabled'),
          cuentas['habilitadas'],
        ),
        (
          Icons.person_off_outlined,
          textoAyuda('Suspendidas', 'Suspended'),
          cuentas['suspendidas'],
        ),
        (
          Icons.sync_rounded,
          textoAyuda('En transición', 'In transition'),
          cuentas['transicion'],
        ),
      ])
    else
      _restringido(),
    const SizedBox(height: 18),
  ];

  List<Widget> _reportes(Object? datos) => [
    AppSectionHeading(
      title: textoAyuda(
        'Reportes recibidos en el período',
        'Reports received in this period',
      ),
    ),
    const SizedBox(height: 8),
    if (datos case final Map reportes) ...[
      _indicadores([
        (
          Icons.description_outlined,
          textoAyuda('Recibidos', 'Received'),
          reportes['total'],
        ),
        (
          Icons.pending_actions_outlined,
          textoAyuda('Pendientes', 'Pending'),
          reportes['pendientes'],
        ),
        (
          Icons.task_alt_rounded,
          textoAyuda('Resueltos', 'Resolved'),
          reportes['resueltos'],
        ),
        if (reportes['minutos_resolucion'] case final num minutos)
          (
            Icons.schedule_outlined,
            textoAyuda('Resolución media', 'Average resolution'),
            minutos < 60
                ? '${minutos.round()} min'
                : '${(minutos / 60).toStringAsFixed(1)} h',
          ),
      ]),
      if (reportes['minutos_resolucion'] is num)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            textoAyuda(
              'Promedio desde la creación hasta la última solución de cada reporte resuelto o cerrado. Los reportes reabiertos vuelven a contar al resolverse.',
              'Average from creation to the latest solution for each resolved or closed report. Reopened reports count again once resolved.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      const SizedBox(height: 16),
      if (reportes['actividad'] case final List actividad
          when actividad.isNotEmpty)
        _actividad(filasRpc(actividad)),
      if (_seccion == _Seccion.reportes) ...[
        const SizedBox(height: 12),
        _distribucion(
          textoAyuda('Por estado', 'By status'),
          objetoRpc(reportes['por_estado']),
          {
            for (final estado in EstadoReporte.values)
              estado.codigo: etiquetaEstadoReporte(estado),
          },
        ),
        const SizedBox(height: 12),
        _distribucion(
          textoAyuda('Por categoría', 'By category'),
          objetoRpc(reportes['por_categoria']),
          categoriasAyuda(),
        ),
      ],
    ] else
      _restringido(),
  ];

  Widget _restringido() => Text(
    textoAyuda(
      'Acceso restringido a estas cifras',
      'Access to these figures is restricted',
    ),
  );

  Widget _indicadores(List<(IconData, String, Object?)> datos) => LayoutBuilder(
    builder: (context, constraints) => Wrap(
      runSpacing: 8,
      spacing: 8,
      children: [
        for (final (icono, etiqueta, valor) in datos)
          SizedBox(
            width: (constraints.maxWidth - 8) / 2,
            child: AppSurfaceCard(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      icono,
                      color: Theme.of(context).colorScheme.primary,
                      size: 21,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${valor ?? '—'}',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    Text(etiqueta),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _actividad(List<DatosRpc> dias) {
    final periodo = (dias.length / 7).ceil();
    final grupos = [
      for (var i = 0; i < dias.length; i += periodo)
        dias.skip(i).take(periodo).toList(),
    ];
    final totales = grupos
        .map(
          (grupo) => grupo.fold<int>(
            0,
            (suma, dia) => suma + (dia['cantidad'] as int),
          ),
        )
        .toList();
    final maximo = totales.fold<int>(
      1,
      (maximo, valor) => valor > maximo ? valor : maximo,
    );
    final colores = Theme.of(context).colorScheme;
    return AppSurfaceCard(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              textoAyuda('Evolución de reportes', 'Report activity'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              periodo == 1
                  ? textoAyuda(
                      'Reportes recibidos por día',
                      'Reports received per day',
                    )
                  : textoAyuda(
                      'Reportes recibidos en intervalos de hasta $periodo días',
                      'Reports received in intervals of up to $periodo days',
                    ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (final (indice, grupo) in grupos.indexed)
                  Expanded(
                    child: _barra(
                      context,
                      grupo,
                      totales[indice],
                      maximo,
                      colores.primary,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _barra(
    BuildContext context,
    List<DatosRpc> dias,
    int total,
    int maximo,
    Color color,
  ) {
    final inicio = DateTime.parse(dias.first['dia'] as String);
    final fin = DateTime.parse(dias.last['dia'] as String);
    final local = MaterialLocalizations.of(context);
    final rango = dias.length == 1
        ? local.formatMediumDate(inicio)
        : '${local.formatMediumDate(inicio)} – ${local.formatMediumDate(fin)}';
    final cantidad = total == 1
        ? textoAyuda('1 reporte', '1 report')
        : textoAyuda('$total reportes', '$total reports');
    return Tooltip(
      triggerMode: TooltipTriggerMode.tap,
      message: '$rango · $cantidad',
      child: Column(
        children: [
          Text('$total'),
          SizedBox(
            height: 68,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                width: 15,
                height: 2 + 58 * total / maximo,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '${inicio.day}/${inicio.month}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _distribucion(
    String titulo,
    DatosRpc datos,
    Map<String, String> etiquetas,
  ) => AppSurfaceCard(
    child: Column(
      children: [
        ListTile(
          title: Text(titulo, style: Theme.of(context).textTheme.titleMedium),
        ),
        if (datos.isEmpty)
          ListTile(
            dense: true,
            title: Text(
              textoAyuda(
                'Sin reportes en el período',
                'No reports in this period',
              ),
            ),
          ),
        for (final entrada in datos.entries)
          ListTile(
            dense: true,
            title: Text(etiquetas[entrada.key] ?? entrada.key),
            trailing: Text('${entrada.value}'),
          ),
      ],
    ),
  );
}
