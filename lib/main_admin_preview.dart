import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'models/contexto_administrativo.dart';
import 'pages/admin/panel_administrativo.dart';
import 'pages/ayuda/centro_ayuda_page.dart';
import 'pages/session/cuenta_suspendida_page.dart';
import 'pages/session/preparing_session_page.dart';
import 'services/repositorio_panel_administrativo.dart';

void main() {
  if (!kDebugMode ||
      const String.fromEnvironment('EDUFLOW_APP_ENVIRONMENT') == 'production') {
    throw UnsupportedError(
      'La vista administrativa local requiere modo debug.',
    );
  }

  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'EducFlow AI',
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFFF5F7FB),
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF5B5FEF)),
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0D0D10),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF6C70FF),
          surface: Color(0xFF191F29),
        ),
      ),
      home: const _SelectorRevision(),
    ),
  );
}

class _SelectorRevision extends StatelessWidget {
  const _SelectorRevision();

  static void _abrirAyuda(BuildContext context, {bool suspension = false}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CentroAyudaPage(
          repositorio: const AyudaEstudiantilRpc(_rpcSimulada),
          suspension: suspension,
        ),
      ),
    );
  }

  static const _basicos = [
    'perfil.ver',
    'solicitudes.propias.consultar',
    'solicitudes.informacion.crear',
    'estadisticas.consultar',
  ];
  static const _soporte = [
    'ayuda.gestionar',
    'usuarios.consultar',
    'solicitudes.criticas.crear',
    'notificaciones.individuales',
  ];
  static const _principal = [
    'administradores.consultar',
    'mantenimiento.gestionar',
    'usuarios.bloquear',
    'mensajes.publicar',
  ];

  Future<void> _abrir(
    BuildContext context,
    String rol, {
    bool titular = false,
  }) async {
    final permisos = [
      ..._basicos,
      if (rol != 'AN') ..._soporte,
      if (rol == 'AP') ..._principal,
      if (titular) ...['auditoria.consultar', 'solicitudes.criticas.resolver'],
    ];
    final perfil = ContextoAdministrativo.desdeRpc({
      'tipo_cuenta': 'administrativa',
      'es_administrador': true,
      'acceso_administrativo': true,
      'usuario_uid': 'perfil-local',
      'nombre': 'Cuenta de muestra',
      'rol': rol,
      'estado': 'activo',
      'es_titular': titular,
      'permisos': permisos,
    }, uid: 'perfil-local');
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (ruta) => PanelAdministrativo(
          contexto: perfil,
          repositorio: const PanelAdministrativoRpc(_rpcSimulada),
          datosSimulados: true,
          cerrarSesion: () async => Navigator.of(ruta).pop(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('EducFlow AI · Revisión local')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            ListTile(
              title: const Text('AP titular'),
              onTap: () => _abrir(context, 'AP', titular: true),
            ),
            for (final rol in ['AP', 'AS', 'AN'])
              ListTile(
                title: Text(rol == 'AP' ? 'AP no titular' : rol),
                onTap: () => _abrir(context, rol),
              ),
            ListTile(
              title: const Text('Centro de Ayuda estudiantil'),
              onTap: () => _abrirAyuda(context),
            ),
            ListTile(
              title: const Text('Estudiante suspendido'),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (ruta) => CuentaSuspendidaPage(
                    suspension: SuspensionEstudiante(
                      motivo: 'Revisión de acceso',
                      mensaje:
                          'Puedes aportar antecedentes en el Centro de Ayuda.',
                      fecha: DateTime(2026, 12, 3),
                    ),
                    abrirAyuda: () => _abrirAyuda(ruta, suspension: true),
                    cerrarSesion: () async => Navigator.of(ruta).pop(),
                  ),
                ),
              ),
            ),
            ListTile(
              title: const Text('Mantenimiento'),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (ruta) => SessionPreparationErrorPage(
                    maintenance: true,
                    maintenanceDescription:
                        'Estamos actualizando los servicios académicos.',
                    maintenanceEnd: DateTime(2026, 12, 8, 18),
                    onRetry: () async {},
                    onSignOut: () async => Navigator.of(ruta).pop(),
                    abrirAyuda: () => _abrirAyuda(ruta),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

const _reporteApelacion = {
  'id': 'apelacion-local',
  'titulo': 'Apelación de muestra',
  'estado': 'esperando_respuesta',
  'categoria': 'apelacion',
  'descripcion': 'Solicito revisar la decisión.',
  'creado_en': '2026-12-03T16:00:00Z',
};
final _mensajesEstudiante = <DatosRpc>[];

const _reportesSoporte = <DatosRpc>[
  {
    'id': 'demo-1',
    'titulo': 'Duda al importar un horario',
    'estado': 'abierto',
    'prioridad': 'alta',
    'categoria': 'horario_academico',
    'creado_en': '2026-12-02T16:00:00Z',
  },
  {
    'id': 'demo-2',
    'titulo': 'Consulta sobre el cálculo de notas',
    'estado': 'en_revision',
    'prioridad': 'media',
    'categoria': 'otros',
    'creado_en': '2026-12-01T18:30:00Z',
    'asignado_a_nombre': 'Cuenta de muestra',
  },
  {
    'id': 'demo-3',
    'titulo': 'Preferencias de notificaciones',
    'estado': 'esperando_respuesta',
    'prioridad': 'baja',
    'categoria': 'notificaciones',
    'creado_en': '2026-11-30T19:50:00Z',
    'asignado_a_nombre': 'Soporte de muestra',
  },
];

Future<Object?> _rpcSimulada(
  String nombre,
  Map<String, Object?> parametros,
) async => switch (nombre) {
  'admin_ayuda_resumen_operativo' => const {
    'total_reportes': 3,
    'pendientes_atencion': 2,
    'sin_asignar': 1,
    'asignados_a_mi': 1,
  },
  'admin_ayuda_consultar_reportes' => {
    'reportes': _reportesSoporte.where((reporte) {
      for (final campo in ['estado', 'categoria', 'prioridad']) {
        final filtro = parametros['p_$campo'];
        if (filtro != null && reporte[campo] != filtro) return false;
      }
      return switch (parametros['p_asignacion']) {
        'mios' => reporte['asignado_a_nombre'] == 'Cuenta de muestra',
        'sin_asignar' => reporte['asignado_a_nombre'] == null,
        _ => true,
      };
    }).toList(),
    'hay_mas': false,
    'siguiente_cursor': null,
  },
  'ayuda_consultar_mis_reportes' || 'ayuda_buscar_mis_reportes' => {
    'reportes': [
      if (parametros['p_filtro'] != 'cerrado' &&
          _reporteApelacion['titulo'].toString().toLowerCase().contains(
            parametros['p_consulta']?.toString().toLowerCase() ?? '',
          ))
        _reporteApelacion,
    ],
    'total': 1,
  },
  'admin_ayuda_obtener_reporte' => {
    'reporte': _reportesSoporte.firstWhere(
      (reporte) => reporte['id'] == parametros['p_reporte_id'],
    ),
    'conversacion': const {'mensajes': []},
  },
  'ayuda_obtener_mi_reporte' => {
    'reporte': _reporteApelacion,
    'conversacion': {
      'mensajes': [
        {
          'tipo_autor': 'administrador',
          'autor_nombre': 'Soporte',
          'contenido':
              'Recibimos tu apelación. Puedes responder en este reporte.',
        },
        ..._mensajesEstudiante,
      ],
    },
  },
  'ayuda_crear_reporte' => const {
    'exito': true,
    'reporte_id': 'apelacion-local',
  },
  'ayuda_enviar_mensaje' => _responderSimulado(parametros),
  'admin_consultar_usuarios' => const [
    {
      'uid': 'estudiante-local',
      'nombre': 'Estudiante de muestra',
      'correo_principal': 'estudiante@example.invalid',
    },
  ],
  'admin_historial_suspension' => const {
    'estado': 'bloqueado',
    'suspensiones': [
      {
        'id': 'suspension-local',
        'motivo': 'Revisión de acceso',
        'mensaje': 'Puedes aportar antecedentes en el Centro de Ayuda.',
        'responsable': 'AP de muestra',
        'suspendido_en': '2026-12-03T16:00:00Z',
        'revisiones': [],
      },
    ],
  },
  'admin_solicitar_suspension' ||
  'admin_editar_suspension' => const {'exito': true},
  'ayuda_consultar_estadisticas' => const {
    'mes': '2026-11-01',
    'reportes_recibidos': 7,
    'por_categoria': [
      {'categoria': 'apelacion', 'cantidad': 2},
    ],
  },
  'admin_consultar_mantenimiento' => const {'mantenimiento_activo': false},
  'admin_consultar_operacion' => const <String, Object?>{},
  'admin_listar_administradores' ||
  'admin_consultar_altas' ||
  'admin_ayuda_listar_responsables' => const [],
  'admin_consultar_auditoria' => const {'registros': []},
  'admin_consultar_solicitudes_informacion' ||
  'admin_consultar_solicitudes_criticas' => const {'solicitudes': []},
  _ => throw UnsupportedError('RPC ajena a la vista local.'),
};

DatosRpc _responderSimulado(DatosRpc datos) {
  _mensajesEstudiante.add({
    'tipo_autor': 'estudiante',
    'contenido': datos['p_contenido'],
  });
  return const {'exito': true};
}
