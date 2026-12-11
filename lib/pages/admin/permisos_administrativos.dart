import 'package:flutter/material.dart';

import '../ayuda/formulario_ayuda.dart';

String nombrePermisoAdministrativo(String codigo) {
  final (es, en) = switch (codigo) {
    'administradores.asignar_rol' => (
      'Asignar roles administrativos',
      'Assign administrator roles',
    ),
    'administradores.bloquear' => (
      'Bloquear acceso administrativo',
      'Block administrator access',
    ),
    'administradores.consultar' => (
      'Consultar administradores',
      'View administrators',
    ),
    'administradores.crear' => (
      'Crear administradores',
      'Create administrators',
    ),
    'administradores.reactivar' => (
      'Reactivar acceso administrativo',
      'Restore administrator access',
    ),
    'administradores.revocar' => (
      'Revocar acceso administrativo',
      'Revoke administrator access',
    ),
    'auditoria.consultar' => ('Consultar auditoría', 'View audit logs'),
    'ayuda.gestionar' => ('Gestionar Centro de Ayuda', 'Manage Help Center'),
    'estadisticas.consultar' => ('Consultar estadísticas', 'View statistics'),
    'mantenimiento.gestionar' => (
      'Gestionar mantenimiento',
      'Manage maintenance',
    ),
    'mensajes.publicar' => ('Publicar comunicados', 'Publish announcements'),
    'notificaciones.individuales' => (
      'Enviar notificaciones individuales',
      'Send individual notifications',
    ),
    'notificaciones.masivas' => (
      'Enviar notificaciones masivas',
      'Send bulk notifications',
    ),
    'perfil.ver' => (
      'Consultar perfil administrativo propio',
      'View own administrator profile',
    ),
    'solicitudes.criticas.crear' => (
      'Crear solicitudes críticas',
      'Create critical requests',
    ),
    'solicitudes.criticas.resolver' => (
      'Resolver solicitudes críticas',
      'Resolve critical requests',
    ),
    'solicitudes.informacion.crear' => (
      'Solicitar información',
      'Request information',
    ),
    'solicitudes.informacion.gestionar' => (
      'Gestionar solicitudes de información',
      'Manage information requests',
    ),
    'solicitudes.propias.consultar' => (
      'Consultar solicitudes propias',
      'View own requests',
    ),
    'usuarios.bloquear' => (
      'Suspender cuentas estudiantiles',
      'Suspend student accounts',
    ),
    'usuarios.consultar' => (
      'Consultar cuentas estudiantiles',
      'View student accounts',
    ),
    'usuarios.eliminar' => (
      'Eliminar cuentas estudiantiles definitivamente',
      'Permanently delete student accounts',
    ),
    'usuarios.reactivar' => (
      'Reactivar cuentas estudiantiles',
      'Restore student accounts',
    ),
    'usuarios.recuperacion' => (
      'Enviar enlaces de recuperación',
      'Send password reset links',
    ),
    _ => (
      'Permiso sin descripción disponible',
      'Permission description unavailable',
    ),
  };
  return textoAyuda(es, en);
}

Map<(IconData, String), List<String>> agruparPermisosAdministrativos(
  Iterable<String> permisos,
) {
  final grupos = <(IconData, String), List<String>>{};
  for (final codigo in permisos.toList()..sort()) {
    final (icono, es, en) = switch (codigo.split('.').first) {
      'administradores' => (
        Icons.admin_panel_settings_outlined,
        'Roles y accesos administrativos',
        'Administrator roles and access',
      ),
      'auditoria' => (Icons.history_outlined, 'Auditoría', 'Audit logs'),
      'ayuda' => (
        Icons.support_agent_outlined,
        'Centro de Ayuda',
        'Help Center',
      ),
      'estadisticas' => (
        Icons.bar_chart_outlined,
        'Estadísticas',
        'Statistics',
      ),
      'mantenimiento' => (
        Icons.build_outlined,
        'Operación del sistema',
        'System operations',
      ),
      'mensajes' || 'notificaciones' => (
        Icons.campaign_outlined,
        'Comunicación',
        'Communications',
      ),
      'perfil' => (Icons.manage_accounts_outlined, 'Perfil', 'Profile'),
      'solicitudes' => (Icons.inbox_outlined, 'Solicitudes', 'Requests'),
      'usuarios' => (
        Icons.people_outline,
        'Cuentas estudiantiles',
        'Student accounts',
      ),
      _ => (Icons.shield_outlined, 'Otros permisos', 'Other permissions'),
    };
    (grupos[(icono, textoAyuda(es, en))] ??= []).add(codigo);
  }
  return grupos;
}
