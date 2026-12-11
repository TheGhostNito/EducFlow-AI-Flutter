import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'sincronizacion_ayuda.dart';

typedef DatosRpc = Map<String, Object?>;
typedef ConsultarRpcAyuda = Future<Object?> Function(
  String nombre,
  DatosRpc parametros,
);

DatosRpc objetoRpc(Object? valor) => (valor as Map).cast<String, Object?>();
List<DatosRpc> filasRpc(Object? valor) =>
    List.unmodifiable((valor as List).map(objetoRpc));

class ResumenOperativo {
  ResumenOperativo.desdeRpc(Object? respuesta)
    : total = _contador(respuesta, 'total_reportes'),
      pendientes = _contador(respuesta, 'pendientes_atencion'),
      sinAsignar = _contador(respuesta, 'sin_asignar'),
      asignados = objetoRpc(respuesta)['asignados'] as int?,
      asignadosAMi = _contador(respuesta, 'asignados_a_mi') {
    final estados = objetoRpc(respuesta)['por_estado'];
    porEstado = estados is Map
        ? Map<String, int>.unmodifiable(estados.cast<String, int>())
        : const {};
  }

  final int total;
  final int pendientes;
  final int sinAsignar;
  final int? asignados;
  final int asignadosAMi;
  late final Map<String, int> porEstado;

  static int _contador(Object? respuesta, String campo) {
    final valor = objetoRpc(respuesta)[campo];
    if (valor is int && valor >= 0) return valor;
    throw FormatException('Contador de reportes inválido ($campo).');
  }
}

enum EstadoReporte {
  abierto('abierto'),
  enRevision('en_revision'),
  esperandoRespuesta('esperando_respuesta'),
  resuelto('resuelto'),
  cerrado('cerrado');

  const EstadoReporte(this.codigo);
  final String codigo;
}

class ReporteAyuda {
  ReporteAyuda.desdeRpc(Map<Object?, Object?> respuesta)
    : id = respuesta['id'] as String,
      numero = respuesta['numero'] as int?,
      titulo = respuesta['titulo'] as String,
      estado = EstadoReporte.values.firstWhere(
        (estado) => estado.codigo == respuesta['estado'],
        orElse: () =>
            throw const FormatException('Estado de reporte desconocido.'),
      ),
      prioridad = respuesta['prioridad'] as String?,
      categoria = respuesta['categoria'] as String?,
      responsable = respuesta['asignado_a_nombre'] as String?,
      confirmacionSolucion = respuesta['confirmacion_solucion'] == true,
      reaperturaPendiente = respuesta['reapertura_pendiente'] == true,
      mensajesSinLeer = respuesta['mensajes_sin_leer'] as int?,
      ultimoAvisoAyudaId = respuesta['ultimo_aviso_ayuda_id'] as String?,
      ultimoMensajeSoporte = DateTime.tryParse(
        '${respuesta['ultimo_mensaje_soporte']}',
      ),
      creadoEn = DateTime.tryParse(respuesta['creado_en'] as String? ?? '');

  final String id;
  final int? numero;
  String? get numeroVisible =>
      numero == null ? null : '#${numero.toString().padLeft(6, '0')}';

  final String titulo;
  final EstadoReporte estado;
  final String? prioridad;
  final String? categoria;
  final String? responsable;
  final bool confirmacionSolucion;
  final bool reaperturaPendiente;
  final int? mensajesSinLeer;
  final String? ultimoAvisoAyudaId;
  final DateTime? ultimoMensajeSoporte;
  final DateTime? creadoEn;
}

class FiltrosReportes {
  const FiltrosReportes({
    this.estado,
    this.categoria,
    this.numero,
    this.consulta,
    this.prioridad,
    this.asignacion = 'todos',
  });

  final String? estado;
  final int? numero;
  final String? consulta;
  final String? categoria;
  final String? prioridad;
  final String asignacion;

  DatosRpc get parametros => {
    'p_estado': ?estado,
    'p_categoria': ?categoria,
    'p_prioridad': ?prioridad,
    'p_asignacion': asignacion,
  };
}

class OperacionIdentidadException implements Exception {
  const OperacionIdentidadException(this.codigo);
  final String codigo;
}

class PaginaReportesAyuda {
  PaginaReportesAyuda.desdeRpc(Object? respuesta)
    : reportes = List.unmodifiable(
        filasRpc(objetoRpc(respuesta)['reportes']).map(ReporteAyuda.desdeRpc),
      ),
      total = objetoRpc(respuesta)['total'] as int?,
      siguienteCursor = cursorRpc(objetoRpc(respuesta));

  final List<ReporteAyuda> reportes;
  final int? total;
  final DatosRpc? siguienteCursor;
}

typedef MensajeAyuda = ({
  String autor,
  String contenido,
  String? id,
  DateTime? fecha,
  bool propio,
  bool automatico,
});

class DetalleReporteAyuda {
  DetalleReporteAyuda.desdeRpc(DatosRpc respuesta, {required bool soporte})
    : reporte = ReporteAyuda.desdeRpc(objetoRpc(respuesta['reporte'])),
      datos = objetoRpc(respuesta['reporte']),
      mensajes = filasRpc(objetoRpc(respuesta['conversacion'])['mensajes'])
          .map((fila) {
            final esSoporte = fila['tipo_autor'] == 'administrador';
            final automatico = fila['tipo_autor'] == 'sistema';
            return (
              autor: automatico
                  ? 'Soporte'
                  : soporte
                  ? fila['autor_nombre'] as String
                  : esSoporte
                  ? 'Soporte'
                  : 'Tú',
              contenido: fila['contenido'] as String,
              id: fila['id'] as String?,
              fecha: DateTime.tryParse(fila['creado_en'] as String? ?? ''),
              propio: !automatico && (soporte ? esSoporte : !esSoporte),
              automatico: automatico,
            );
          })
          .toList(growable: false),
      eventos = switch (respuesta['historial']) {
        final Map historial => filasRpc(historial['eventos'] ?? const []),
        _ => const [],
      },
      mensajesAnteriores = cursorRpc(objetoRpc(respuesta['conversacion']));

  final ReporteAyuda reporte;
  final DatosRpc datos;
  final List<MensajeAyuda> mensajes;
  final List<DatosRpc> eventos;
  final DatosRpc? mensajesAnteriores;
}

DatosRpc? cursorRpc(DatosRpc datos) => switch (datos['siguiente_cursor']) {
  final Map valor => objetoRpc(valor),
  _ => null,
};

abstract interface class RepositorioConversacionAyuda {
  Future<DetalleReporteAyuda> detalle(String id, {DatosRpc? cursor});
  Future<void> enviarMensaje(
    String id,
    String contenido,
    String mensajeId, {
    bool solicitaRespuesta,
  });
  Future<void> cambiarEstado(String id, String accion, {String? detalle});
}

abstract interface class RepositorioPropuestaAyuda {
  Future<void> responderPropuesta(
    String id,
    DateTime propuesta,
    bool confirmada,
  );
}

abstract interface class LecturaConversacionAyuda {
  Future<void> registrarLectura(String reporte, String mensaje);
  Future<bool> estadoEscritura(String reporte, {bool? escribiendo});
}

Future<bool> _estadoEscritura(
  ConsultarRpcAyuda rpc,
  String reporte, {
  required bool soporte,
  bool? escribiendo,
}) async =>
    objetoRpc(
      await rpc('ayuda_estado_escritura', {
        'p_reporte_id': reporte,
        'p_soporte': soporte,
        'p_escribiendo': ?escribiendo,
      }),
    )['interlocutor'] ==
    true;

Future<void> _registrarLectura(
  ConsultarRpcAyuda rpc,
  String reporte,
  String mensaje, {
  required bool soporte,
}) async {
  await _confirmar(rpc, 'ayuda_marcar_conversacion_leida', {
    'p_reporte_id': reporte,
    'p_mensaje_id': mensaje,
    'p_soporte': soporte,
  });
  SincronizacionAyuda.instance.invalidar();
}

abstract interface class RepositorioPanelAdministrativo
    implements RepositorioConversacionAyuda {
  Future<ResumenOperativo> resumen();
  Future<PaginaReportesAyuda> reportes({
    DatosRpc? cursor,
    FiltrosReportes filtros = const FiltrosReportes(),
  });
  Future<DatosRpc> estadisticas();
  Future<List<DatosRpc>> responsables();
  Future<void> gestionarReporte(
    String id,
    String accion,
    String motivo, {
    String? valor,
  });
  Future<List<DatosRpc>> administradores();
  Future<void> gestionarAdministrador(
    String uid,
    String accion,
    String motivo, {
    String? rol,
  });
  Future<void> solicitarAlta(String nombre, String correo, String rol);
  Future<List<DatosRpc>> altas();
  Future<List<DatosRpc>> permisosCuenta(String uid);
  Future<void> configurarPermiso(
    String uid,
    String codigo,
    bool habilitado,
    String motivo,
  );
  Future<void> ejecutarIdentidad(
    String id,
    String tipo, {
    String? uid,
    String? confirmacion,
  });
  Future<DatosRpc> mantenimiento();
  Future<void> solicitarMantenimiento(
    String descripcion,
    DateTime inicio,
    DateTime fin,
    String motivo,
  );
  Future<DatosRpc> solicitudes({required bool criticas, DatosRpc? cursor});
  Future<void> solicitarInformacion(
    String titulo,
    String descripcion,
    String motivo,
  );
  Future<void> solicitarAccion(
    String accion,
    String motivo, {
    String? uid,
    String? titulo,
    String? mensaje,
  });
  Future<DatosRpc> resolverSolicitud(
    String id,
    String decision,
    String respuesta, {
    required bool critica,
  });
  Future<DatosRpc> auditoria({DatosRpc? cursor});
  Future<List<DatosRpc>> usuarios(String consulta);
  Future<DatosRpc> operaciones({List<String>? solicitudes});
  Future<void> publicar(
    String id,
    String titulo,
    String cuerpo, {
    String? destinatario,
  });
  Future<DatosRpc> ejecutarSolicitud(String id);
}

abstract interface class RepositorioAyudaEstudiantil
    implements RepositorioConversacionAyuda {
  Future<PaginaReportesAyuda> misReportes({DatosRpc? cursor});
  Future<String> crearReporte(
    String categoria,
    String titulo,
    String descripcion,
  );
}

abstract interface class ConsultasAyudaEstudiantil {
  Future<PaginaReportesAyuda> buscarMisReportes({
    DatosRpc? cursor,
    String? consulta,
    String? filtro,
  });
}

abstract interface class ConsultasTitular {
  Future<DatosRpc> estadisticasTitular(int dias);
  Future<int> alcanceNotificacionMasiva();
  Future<DatosRpc> filtrarAuditoria({
    DatosRpc? cursor,
    String? consulta,
    String? accion,
    String? actor,
    String? resultado,
    DateTime? desde,
    DateTime? hasta,
  });
}

abstract interface class RepositorioSuspensionAdministrativa {
  Future<void> solicitarSuspension(
    String uid,
    String motivo,
    String mensaje,
    String observaciones,
  );
  Future<DatosRpc> historialSuspension(String uid);
  Future<void> editarSuspension(
    String uid,
    String id,
    String motivo,
    String mensaje,
    String observaciones,
  );
}

abstract interface class RepositorioOperacionesTitular {
  Future<DatosRpc> inicioTitular();
  Future<void> ejecutarComoTitular(String id, String accion, DatosRpc datos);
  Future<void> publicarMensajeVigente(
    String id,
    String titulo,
    String cuerpo,
    DateTime? fin,
  );
  Future<void> retirarMensaje(String id);
}

class PanelAdministrativoRpc
    implements
        RepositorioPanelAdministrativo,
        RepositorioSuspensionAdministrativa,
        RepositorioOperacionesTitular,
        LecturaConversacionAyuda,
        ConsultasTitular {
  const PanelAdministrativoRpc(
    this._rpc, {
    this.identidad,
    this.ejecutarMantenimiento,
  });

  final ConsultarRpcAyuda _rpc;
  final Future<Object?> Function(DatosRpc)? identidad;
  final Future<Object?> Function(DatosRpc)? ejecutarMantenimiento;

  @override
  Future<void> registrarLectura(String reporte, String mensaje) =>
      _registrarLectura(_rpc, reporte, mensaje, soporte: true);

  @override
  Future<bool> estadoEscritura(String reporte, {bool? escribiendo}) =>
      _estadoEscritura(_rpc, reporte, soporte: true, escribiendo: escribiendo);

  @override
  Future<DatosRpc> inicioTitular() async =>
      objetoRpc(await _rpc('admin_inicio_titular', const {}));

  @override
  Future<void> ejecutarComoTitular(
    String id,
    String accion,
    DatosRpc datos,
  ) async {
    if (accion.startsWith('mantenimiento.')) {
      final coordinar = ejecutarMantenimiento;
      if (coordinar == null) {
        throw const OperacionIdentidadException('ejecutor_no_disponible');
      }
      final respuesta = objetoRpc(
        await coordinar({
          'tipo': 'mantenimiento',
          'id': id,
          'accion': accion,
          'datos': datos,
        }),
      );
      if (respuesta['exito'] != true) {
        throw const OperacionIdentidadException('operacion_no_confirmada');
      }
      return;
    }
    final DatosRpc resultado;
    try {
      resultado = objetoRpc(
        await _rpc('admin_ejecutar_como_titular', {
          'p_id': id,
          'p_accion': accion,
          'p_datos': datos,
        }),
      );
    } on PostgrestException catch (error) {
      if (error.code == 'PT503') {
        throw const OperacionIdentidadException('ejecutor_cerrado');
      }
      rethrow;
    }
    if (resultado['codigo'] == 'ejecutor_cerrado') {
      throw const OperacionIdentidadException('ejecutor_cerrado');
    }
    if (resultado['exito'] != true) {
      throw StateError('Ejecución sin confirmar.');
    }
    final tipo = resultado['tipo'];
    if (tipo == 'alta' || tipo == 'critica') {
      await ejecutarIdentidad(
        resultado['solicitud_id'] as String,
        tipo as String,
      );
    } else if (tipo != 'operativa') {
      throw StateError('Ejecución sin confirmar.');
    }
  }

  @override
  Future<void> publicarMensajeVigente(
    String id,
    String titulo,
    String cuerpo,
    DateTime? fin,
  ) async {
    await _confirmar(_rpc, 'admin_publicar_mensaje_vigente', {
      'p_id': id,
      'p_titulo': titulo,
      'p_cuerpo': cuerpo,
      'p_fin': fin?.toUtc().toIso8601String(),
    });
  }

  @override
  Future<void> retirarMensaje(String id) async {
    await _confirmar(_rpc, 'admin_retirar_mensaje', {'p_id': id});
  }

  @override
  Future<void> solicitarSuspension(
    String uid,
    String motivo,
    String mensaje,
    String observaciones,
  ) async {
    await _confirmar(_rpc, 'admin_solicitar_suspension', {
      'p_uid': uid,
      'p_motivo': motivo,
      'p_mensaje': mensaje,
      'p_observaciones': observaciones,
    });
  }

  @override
  Future<DatosRpc> historialSuspension(String uid) async =>
      objetoRpc(await _rpc('admin_historial_suspension', {'p_uid': uid}));

  @override
  Future<void> editarSuspension(
    String uid,
    String id,
    String motivo,
    String mensaje,
    String observaciones,
  ) async {
    await _confirmar(_rpc, 'admin_editar_suspension', {
      'p_uid': uid,
      'p_id': id,
      'p_motivo': motivo,
      'p_mensaje': mensaje,
      'p_observaciones': observaciones,
    });
  }

  @override
  Future<ResumenOperativo> resumen() async => ResumenOperativo.desdeRpc(
    await _rpc('admin_ayuda_resumen_operativo', const {}),
  );

  @override
  Future<PaginaReportesAyuda> reportes({
    DatosRpc? cursor,
    FiltrosReportes filtros = const FiltrosReportes(),
  }) async {
    final numero = filtros.numero;
    final consulta = filtros.consulta ?? numero?.toString();
    return PaginaReportesAyuda.desdeRpc(
      await _rpc(
        consulta == null
            ? 'admin_ayuda_consultar_reportes'
            : 'admin_ayuda_buscar_reportes',
        {
          'p_consulta': ?consulta,
          ...parametrosPagina(cursor),
          ...filtros.parametros,
        },
      ),
    );
  }

  @override
  Future<DatosRpc> estadisticas() async =>
      objetoRpc(await _rpc('ayuda_consultar_estadisticas', const {}));

  @override
  Future<DetalleReporteAyuda> detalle(String id, {DatosRpc? cursor}) =>
      _detalle(_rpc, id, soporte: true, cursor: cursor);

  @override
  Future<void> enviarMensaje(
    String id,
    String contenido,
    String mensajeId, {
    bool solicitaRespuesta = false,
  }) => _mensaje(
    _rpc,
    id,
    contenido,
    mensajeId,
    soporte: true,
    solicitaRespuesta: solicitaRespuesta,
  );

  @override
  Future<void> cambiarEstado(String id, String accion, {String? detalle}) =>
      _ciclo(_rpc, id, accion, detalle, soporte: true);

  @override
  Future<List<DatosRpc>> responsables() async =>
      filasRpc(await _rpc('admin_ayuda_listar_responsables', const {}));

  @override
  Future<void> gestionarReporte(
    String id,
    String accion,
    String motivo, {
    String? valor,
  }) async {
    final toma = accion == 'tomar' || accion == 'iniciar_revision';
    await _confirmar(
      _rpc,
      toma ? 'admin_ayuda_atender' : 'admin_ayuda_gestionar_reporte',
      {
        'p_reporte_id': id,
        'p_accion': accion,
        'p_motivo': motivo,
        'p_valor': ?valor,
      },
    );
  }

  @override
  Future<List<DatosRpc>> administradores() async =>
      filasRpc(await _rpc('admin_listar_administradores', const {}));

  @override
  Future<void> gestionarAdministrador(
    String uid,
    String accion,
    String motivo, {
    String? rol,
  }) async {
    await _confirmar(_rpc, 'admin_gestionar_administrador', {
      'p_usuario_uid': uid,
      'p_accion': accion,
      'p_motivo': motivo,
      'p_rol_nuevo': ?rol,
    });
  }

  @override
  Future<void> solicitarAlta(String nombre, String correo, String rol) async {
    await _confirmar(_rpc, 'admin_solicitar_creacion', {
      'p_nombre': nombre,
      'p_correo': correo,
      'p_rol': rol,
    });
  }

  @override
  Future<List<DatosRpc>> altas() async =>
      filasRpc(await _rpc('admin_consultar_altas', const {}));

  @override
  Future<List<DatosRpc>> permisosCuenta(String uid) async =>
      filasRpc(await _rpc('admin_consultar_permisos_cuenta', {'p_uid': uid}));

  @override
  Future<void> configurarPermiso(
    String uid,
    String codigo,
    bool habilitado,
    String motivo,
  ) async {
    await _confirmar(_rpc, 'admin_configurar_permiso_cuenta', {
      'p_uid': uid,
      'p_codigo': codigo,
      'p_habilitado': habilitado,
      'p_motivo': motivo,
    });
  }

  @override
  Future<void> ejecutarIdentidad(
    String id,
    String tipo, {
    String? uid,
    String? confirmacion,
  }) async {
    var operacion = id;
    if (tipo == 'recuperar') {
      try {
        final inicio = objetoRpc(
          await _rpc('admin_iniciar_recuperacion_cuenta', {
            'p_id': id,
            'p_uid': uid,
          }),
        );
        if (inicio['exito'] != true) {
          throw OperacionIdentidadException(
            inicio['codigo'] as String? ?? 'operacion_no_confirmada',
          );
        }
        operacion = inicio['id'] as String;
      } on PostgrestException catch (error) {
        // Los clientes Testing pueden actualizarse antes que el contrato SQL.
        if (error.code != 'PGRST202') rethrow;
      }
    }
    final invocar = identidad;
    if (invocar == null) {
      throw const OperacionIdentidadException('ejecutor_cerrado');
    }
    final respuesta = objetoRpc(
      await invocar({
        'id': operacion,
        'tipo': tipo,
        'uid': ?uid,
        'confirmacion': ?confirmacion,
      }),
    );
    if (respuesta['exito'] != true ||
        respuesta['ejecutada'] != true ||
        respuesta['id'] != operacion ||
        ((tipo == 'alta' || tipo == 'recuperar') &&
            respuesta['correo'] != 'solicitud_aceptada')) {
      throw OperacionIdentidadException(
        respuesta['codigo'] as String? ?? 'operacion_no_confirmada',
      );
    }
  }

  @override
  Future<DatosRpc> mantenimiento() async =>
      objetoRpc(await _rpc('admin_consultar_mantenimiento', const {}));

  @override
  Future<void> solicitarMantenimiento(
    String descripcion,
    DateTime inicio,
    DateTime fin,
    String motivo,
  ) async {
    await _confirmar(_rpc, 'admin_solicitar_mantenimiento', {
      'p_descripcion': descripcion,
      'p_inicio': inicio.toUtc().toIso8601String(),
      'p_fin': fin.toUtc().toIso8601String(),
      'p_motivo': motivo,
    });
  }

  @override
  Future<DatosRpc> solicitudes({
    required bool criticas,
    DatosRpc? cursor,
  }) async => objetoRpc(
    await _rpc(
      criticas
          ? 'admin_consultar_solicitudes_criticas'
          : 'admin_consultar_solicitudes_informacion',
      parametrosPagina(cursor),
    ),
  );

  @override
  Future<void> solicitarInformacion(
    String titulo,
    String descripcion,
    String motivo,
  ) async {
    await _confirmar(_rpc, 'admin_solicitar_informacion', {
      'p_titulo': titulo,
      'p_descripcion': descripcion,
      'p_motivo': motivo,
    });
  }

  @override
  Future<void> solicitarAccion(
    String accion,
    String motivo, {
    String? uid,
    String? titulo,
    String? mensaje,
  }) async {
    await _confirmar(_rpc, 'admin_solicitar_accion_critica', {
      'p_accion': accion,
      'p_motivo': motivo,
      'p_objetivo_uid': ?uid,
      'p_titulo_notificacion': ?titulo,
      'p_mensaje_notificacion': ?mensaje,
    });
  }

  @override
  Future<DatosRpc> resolverSolicitud(
    String id,
    String decision,
    String respuesta, {
    required bool critica,
  }) => _confirmar(
    _rpc,
    critica
        ? 'admin_resolver_solicitud_critica'
        : 'admin_resolver_solicitud_informacion',
    {
      'p_solicitud_id': id,
      'p_decision': decision,
      (critica ? 'p_motivo_resolucion' : 'p_respuesta'): respuesta,
    },
  );

  @override
  Future<DatosRpc> auditoria({DatosRpc? cursor}) async => objetoRpc(
    await _rpc('admin_consultar_auditoria', parametrosPagina(cursor)),
  );

  @override
  Future<DatosRpc> estadisticasTitular(int dias) async =>
      objetoRpc(await _rpc('admin_estadisticas_titular', {'p_dias': dias}));

  @override
  Future<int> alcanceNotificacionMasiva() async =>
      objetoRpc(
            await _rpc('admin_alcance_notificacion_masiva', const {}),
          )['cuentas_registradas']
          as int;

  @override
  Future<DatosRpc> filtrarAuditoria({
    DatosRpc? cursor,
    String? consulta,
    String? accion,
    String? actor,
    String? resultado,
    DateTime? desde,
    DateTime? hasta,
  }) async {
    try {
      return objetoRpc(
        await _rpc(
          consulta == null
              ? 'admin_filtrar_auditoria'
              : 'admin_buscar_auditoria',
          {
            ...parametrosPagina(cursor),
            'p_consulta': ?consulta,
            'p_accion': ?accion,
            'p_actor_uid': ?actor,
            'p_resultado': ?resultado,
            'p_desde': ?desde?.toUtc().toIso8601String(),
            'p_hasta': ?hasta?.toUtc().toIso8601String(),
          },
        ),
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202' ||
          consulta != null ||
          accion != null ||
          actor != null ||
          resultado != null ||
          desde != null ||
          hasta != null) {
        rethrow;
      }
      return auditoria(cursor: cursor);
    }
  }

  @override
  Future<List<DatosRpc>> usuarios(String consulta) async => filasRpc(
    await _rpc('admin_consultar_usuarios', {'p_busqueda': consulta}),
  );

  @override
  Future<DatosRpc> operaciones({List<String>? solicitudes}) async => objetoRpc(
    await _rpc('admin_consultar_operacion', {'p_solicitudes': ?solicitudes}),
  );

  @override
  Future<void> publicar(
    String id,
    String titulo,
    String cuerpo, {
    String? destinatario,
  }) async {
    await _confirmar(_rpc, 'admin_publicar_comunicacion', {
      'p_id': id,
      'p_titulo': titulo,
      'p_cuerpo': cuerpo,
      'p_destinatario': ?destinatario,
    });
  }

  @override
  Future<DatosRpc> ejecutarSolicitud(String id) => _confirmar(
    _rpc,
    'admin_ejecutar_solicitud_operativa',
    {'p_solicitud_id': id},
  );
}

class AyudaEstudiantilRpc
    implements
        RepositorioAyudaEstudiantil,
        RepositorioPropuestaAyuda,
        LecturaConversacionAyuda,
        ConsultasAyudaEstudiantil {
  const AyudaEstudiantilRpc(this._rpc);
  final ConsultarRpcAyuda _rpc;

  @override
  Future<void> registrarLectura(String reporte, String mensaje) =>
      _registrarLectura(_rpc, reporte, mensaje, soporte: false);

  @override
  Future<bool> estadoEscritura(String reporte, {bool? escribiendo}) =>
      _estadoEscritura(_rpc, reporte, soporte: false, escribiendo: escribiendo);

  @override
  Future<void> responderPropuesta(
    String id,
    DateTime propuesta,
    bool confirmada,
  ) async {
    await _confirmar(_rpc, 'ayuda_responder_propuesta', {
      'p_reporte_id': id,
      'p_propuesta_en': propuesta.toUtc().toIso8601String(),
      'p_confirmada': confirmada,
    });
  }

  @override
  Future<PaginaReportesAyuda> misReportes({DatosRpc? cursor}) async =>
      PaginaReportesAyuda.desdeRpc(
        await _rpc('ayuda_consultar_mis_reportes', parametrosPagina(cursor)),
      );

  @override
  Future<PaginaReportesAyuda> buscarMisReportes({
    DatosRpc? cursor,
    String? consulta,
    String? filtro,
  }) async {
    try {
      return PaginaReportesAyuda.desdeRpc(
        await _rpc('ayuda_buscar_mis_reportes', {
          ...parametrosPagina(cursor),
          'p_consulta': ?consulta,
          'p_filtro': ?filtro,
        }),
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202' || consulta != null || filtro != null) {
        rethrow;
      }
      return misReportes(cursor: cursor);
    }
  }

  @override
  Future<String> crearReporte(
    String categoria,
    String titulo,
    String descripcion,
  ) async =>
      (await _confirmar(_rpc, 'ayuda_crear_reporte', {
            'p_categoria': categoria,
            'p_titulo': titulo,
            'p_descripcion': descripcion,
          }))['reporte_id']
          as String;

  @override
  Future<DetalleReporteAyuda> detalle(String id, {DatosRpc? cursor}) =>
      _detalle(_rpc, id, soporte: false, cursor: cursor);

  @override
  Future<void> enviarMensaje(
    String id,
    String contenido,
    String mensajeId, {
    bool solicitaRespuesta = false,
  }) => _mensaje(_rpc, id, contenido, mensajeId, soporte: false);

  @override
  Future<void> cambiarEstado(String id, String accion, {String? detalle}) =>
      _ciclo(_rpc, id, accion, detalle, soporte: false);
}

class AdjuntoAyuda {
  const AdjuntoAyuda(this.numero, this.mime, {this.fecha});

  final int numero;
  final String mime;
  final DateTime? fecha;

  String get nombre => 'Adjunto $numero.$ext';
  String get ext => switch (mime) {
    'application/pdf' => 'pdf',
    'image/png' => 'png',
    'image/jpeg' => 'jpg',
    _ => 'bin',
  };
}

class AdjuntosAyudaSupabase {
  const AdjuntosAyudaSupabase(this._cliente, this._rpc, {this.vigente});
  final SupabaseClient _cliente;
  final ConsultarRpcAyuda _rpc;
  final bool Function()? vigente;
  static const mimePorExtension = {
    'pdf': 'application/pdf',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
  };
  static const maxBytes = 5 * 1024 * 1024;
  static bool formatoValido(Uint8List datos, String mime) {
    final firma = switch (mime) {
      'application/pdf' => const [0x25, 0x50, 0x44, 0x46, 0x2d],
      'image/png' => const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
      'image/jpeg' => const [0xff, 0xd8, 0xff],
      _ => const <int>[],
    };
    return firma.isNotEmpty &&
        datos.length <= maxBytes &&
        datos.length > firma.length &&
        firma.indexed.every((byte) => datos[byte.$1] == byte.$2);
  }

  StorageFileApi get _bucket => _cliente.storage.from('ayuda-adjuntos');

  Future<List<AdjuntoAyuda>> listar(String id) async =>
      filasRpc(await _rpc('ayuda_listar_adjuntos', {'p_reporte_id': id}))
          .map(
            (fila) => AdjuntoAyuda(
              fila['numero'] as int,
              fila['mime'] as String? ?? '',
              fecha: DateTime.tryParse('${fila['creado_en']}'),
            ),
          )
          .toList(growable: false);

  Future<void> subir(String id, Uint8List datos, String mime) async {
    if (!formatoValido(datos, mime)) {
      throw const FormatException('Archivo de ayuda inválido.');
    }
    final ocupados = (await listar(id))
        .map((adjunto) => adjunto.numero)
        .toSet();
    final numero = [
      1,
      2,
      3,
      4,
      5,
    ].where((n) => !ocupados.contains(n)).firstOrNull;
    if (numero == null) {
      throw StateError('El reporte admite hasta cinco archivos.');
    }
    _verificarSesion();
    await _bucket.uploadBinary(
      '$id/$numero',
      datos,
      fileOptions: FileOptions(contentType: mime, upsert: false),
    );
    _verificarSesion();
  }

  Future<Uint8List> descargar(String id, AdjuntoAyuda adjunto) async {
    _verificarSesion();
    final bytes = await _bucket.download('$id/${adjunto.numero}');
    _verificarSesion();
    return bytes;
  }

  void _verificarSesion() {
    if (vigente?.call() == false) throw StateError('Sesión de ayuda cerrada.');
  }
}

Future<DatosRpc> _confirmar(
  ConsultarRpcAyuda rpc,
  String nombre,
  DatosRpc parametros,
) async {
  final respuesta = objetoRpc(await rpc(nombre, parametros));
  if (respuesta['exito'] != true) {
    throw StateError('La operación no fue confirmada.');
  }
  return respuesta;
}

Future<DetalleReporteAyuda> _detalle(
  ConsultarRpcAyuda rpc,
  String id, {
  required bool soporte,
  DatosRpc? cursor,
}) async => DetalleReporteAyuda.desdeRpc(
  objetoRpc(
    await rpc(
      soporte ? 'admin_ayuda_obtener_reporte' : 'ayuda_obtener_mi_reporte',
      {
        'p_reporte_id': id,
        'p_limite_mensajes': 30,
        if (cursor != null) ...{
          (soporte ? 'p_mensajes_antes_en' : 'p_antes_en'): cursor['antes_en'],
          (soporte ? 'p_mensajes_antes_id' : 'p_antes_id'): cursor['antes_id'],
        },
      },
    ),
  ),
  soporte: soporte,
);

Future<void> _mensaje(
  ConsultarRpcAyuda rpc,
  String id,
  String texto,
  String mensajeId, {
  required bool soporte,
  bool solicitaRespuesta = false,
}) async {
  await _confirmar(
    rpc,
    soporte ? 'admin_ayuda_enviar_mensaje' : 'ayuda_enviar_mensaje',
    {
      'p_reporte_id': id,
      'p_contenido': texto,
      'p_mensaje_id': mensajeId,
      if (soporte) 'p_solicita_respuesta': solicitaRespuesta,
    },
  );
  SincronizacionAyuda.instance.invalidar();
}

Future<void> _ciclo(
  ConsultarRpcAyuda rpc,
  String id,
  String accion,
  String? detalle, {
  required bool soporte,
}) async {
  await _confirmar(
    rpc,
    soporte ? 'admin_ayuda_resolver_reporte' : 'ayuda_gestionar_mi_reporte',
    {'p_reporte_id': id, 'p_accion': accion, 'p_detalle': ?detalle},
  );
  SincronizacionAyuda.instance.invalidar();
}

DatosRpc parametrosPagina(DatosRpc? cursor) => {
  'p_limite': 20,
  if (cursor != null) ...{
    'p_antes_en': cursor['antes_en'],
    'p_antes_id': cursor['antes_id'],
  },
};

ConsultarRpcAyuda consultaAyudaSupabase(
  SupabaseClient cliente, {
  bool Function()? vigente,
}) => (nombre, parametros) async {
  if (vigente?.call() == false) throw StateError('Sesión de ayuda cerrada.');
  final resultado = await cliente
      .rpc<Object?>(nombre, params: parametros)
      .timeout(const Duration(seconds: 12));
  if (vigente?.call() == false) throw StateError('Sesión de ayuda cerrada.');
  return resultado;
};

String idOperacionAdministrativa() {
  final aleatorio = Random.secure();
  final bytes = List<int>.generate(16, (_) => aleatorio.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
