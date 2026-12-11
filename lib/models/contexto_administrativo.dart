enum RolAdministrativo { principal, secundario, analista }

enum EstadoAdministrativo { activo, pendiente, bloqueado, revocado }

enum EstadoAccesoEstudiante { bloqueado, reautenticar }

class SuspensionEstudiante {
  const SuspensionEstudiante({
    required this.motivo,
    required this.mensaje,
    this.fecha,
  });

  factory SuspensionEstudiante.desdeRpc(Object datos) {
    if (datos is Map &&
        datos['motivo'] is String &&
        datos['mensaje'] is String &&
        datos['fecha'] is String) {
      final fecha = DateTime.tryParse(datos['fecha'] as String);
      if (fecha != null) {
        return SuspensionEstudiante(
          motivo: datos['motivo'] as String,
          mensaje: datos['mensaje'] as String,
          fecha: fecha,
        );
      }
    }
    throw const FormatException('Información de suspensión inválida.');
  }

  final String motivo;
  final String mensaje;
  final DateTime? fecha;

  (String, String, DateTime?) get datosVisibles => (motivo, mensaje, fecha);
}

class ContextoAdministrativo {
  const ContextoAdministrativo._({
    required this.esEstudiante,
    required this.puedeEntrar,
    required this.rol,
    required this.estado,
    required this.esTitular,
    required this.permisos,
    this.nombre,
    this.estadoEstudiante,
    this.suspension,
  });

  factory ContextoAdministrativo.desdeRpc(
    Object? respuesta, {
    required String uid,
  }) {
    if (respuesta is! Map<Object?, Object?>) {
      throw const FormatException('Contexto de cuenta inválido.');
    }
    final acceso = respuesta['acceso_administrativo'];
    final titular = respuesta['es_titular'];
    final permisos = respuesta['permisos'];
    if (acceso is! bool ||
        titular is! bool ||
        permisos is! List ||
        !respuesta.containsKey('rol') ||
        permisos.any((permiso) => permiso is! String || permiso.isEmpty)) {
      throw const FormatException('Permisos o acceso inválidos.');
    }

    final rol = switch (respuesta['rol']) {
      'AP' => RolAdministrativo.principal,
      'AS' => RolAdministrativo.secundario,
      'AN' => RolAdministrativo.analista,
      null => null,
      _ => throw const FormatException('Rol administrativo desconocido.'),
    };
    final estado = switch (respuesta['estado']) {
      'activo' => EstadoAdministrativo.activo,
      'pendiente' => EstadoAdministrativo.pendiente,
      'bloqueado' => EstadoAdministrativo.bloqueado,
      'revocado' => EstadoAdministrativo.revocado,
      null => null,
      _ => throw const FormatException('Estado administrativo desconocido.'),
    };
    final esEstudiante = respuesta['tipo_cuenta'] == 'estudiante';
    final estadoEstudiante = switch (respuesta['estado_estudiante']) {
      'bloqueado' => EstadoAccesoEstudiante.bloqueado,
      'reautenticar' => EstadoAccesoEstudiante.reautenticar,
      null => null,
      _ => throw const FormatException('Estado estudiantil desconocido.'),
    };
    final nombre = respuesta['nombre'];
    final suspension = respuesta['suspension'];
    if (suspension != null &&
        (!esEstudiante ||
            estadoEstudiante != EstadoAccesoEstudiante.bloqueado)) {
      throw const FormatException('Suspensión fuera de la sesión estudiantil.');
    }
    if (esEstudiante) {
      if (respuesta['es_administrador'] != false ||
          acceso ||
          titular ||
          permisos.isNotEmpty ||
          rol != null ||
          estado != null ||
          respuesta['usuario_uid'] != null) {
        throw const FormatException('Contexto estudiantil inconsistente.');
      }
    } else if (respuesta['tipo_cuenta'] != 'administrativa' ||
        estadoEstudiante != null ||
        respuesta['es_administrador'] != true ||
        estado == null ||
        (respuesta['usuario_uid'] != uid &&
            !(respuesta['usuario_uid'] == null &&
                estado == EstadoAdministrativo.pendiente &&
                rol == null)) ||
        (acceso && (rol == null || estado != EstadoAdministrativo.activo)) ||
        (titular &&
            (rol != RolAdministrativo.principal ||
                estado != EstadoAdministrativo.activo)) ||
        (!acceso && permisos.isNotEmpty) ||
        (nombre != null && nombre is! String)) {
      throw const FormatException('Contexto administrativo inconsistente.');
    }

    return ContextoAdministrativo._(
      esEstudiante: esEstudiante,
      puedeEntrar: acceso,
      rol: rol,
      estado: estado,
      esTitular: titular,
      permisos: Set<String>.unmodifiable(permisos.cast<String>()),
      nombre: nombre as String?,
      estadoEstudiante: estadoEstudiante,
      suspension: suspension == null
          ? null
          : SuspensionEstudiante.desdeRpc(suspension),
    );
  }

  final bool esEstudiante;
  final bool puedeEntrar;
  final RolAdministrativo? rol;
  final EstadoAdministrativo? estado;
  final bool esTitular;
  final Set<String> permisos;
  final String? nombre;
  final EstadoAccesoEstudiante? estadoEstudiante;
  final SuspensionEstudiante? suspension;

  bool permite(String permiso) => puedeEntrar && permisos.contains(permiso);
}
