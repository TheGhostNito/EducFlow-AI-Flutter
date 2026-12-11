-- EducFlow AI. Catálogo estructural recuperado de Supabase Testing.
-- Aplicar solo durante la instalación inicial confirmada del esquema.
BEGIN;
SET LOCAL ROLE postgres;

INSERT INTO admin_privado.roles_administrativos (codigo, nombre, descripcion) VALUES
  ('AN', 'Analista', 'Consulta de datos y analisis'),
  ('AP', 'Administrador Principal', 'Administracion de nivel principal'),
  ('AS', 'Administrador Secundario', 'Administracion operativa de la aplicacion');

INSERT INTO admin_privado.permisos_administrativos (codigo, descripcion, solo_titular) VALUES
  ('administradores.asignar_rol', 'Asignar y modificar roles administrativos', true),
  ('administradores.bloquear', 'Bloquear acceso administrativo', true),
  ('administradores.consultar', 'Consultar administradores del sistema', true),
  ('administradores.crear', 'Crear nuevos administradores', true),
  ('administradores.reactivar', 'Reactivar acceso administrativo', true),
  ('administradores.revocar', 'Revocar permisos administrativos', true),
  ('auditoria.consultar', 'Consultar auditoria administrativa completa', true),
  ('ayuda.gestionar', 'Gestionar reportes del Centro de Ayuda', false),
  ('estadisticas.consultar', 'Consultar estadisticas autorizadas', false),
  ('mantenimiento.gestionar', 'Activar o desactivar modo mantenimiento', true),
  ('mensajes.publicar', 'Publicar mensajes importantes', false),
  ('notificaciones.individuales', 'Enviar notificaciones individuales', false),
  ('notificaciones.masivas', 'Enviar notificaciones generales', true),
  ('perfil.ver', 'Consultar perfil administrativo propio', false),
  ('solicitudes.criticas.crear', 'Solicitar autorizacion para acciones criticas', false),
  ('solicitudes.criticas.resolver', 'Aprobar o rechazar acciones criticas', true),
  ('solicitudes.informacion.crear', 'Solicitar informacion a la administracion', false),
  ('solicitudes.informacion.gestionar', 'Gestionar solicitudes de informacion', false),
  ('solicitudes.propias.consultar', 'Consultar solicitudes propias', false),
  ('usuarios.bloquear', 'Bloquear cuentas de usuarios', true),
  ('usuarios.consultar', 'Consultar usuarios de la aplicacion', false),
  ('usuarios.eliminar', 'Eliminar definitivamente cuentas de usuarios', true),
  ('usuarios.reactivar', 'Reactivar cuentas de usuarios', true),
  ('usuarios.recuperacion', 'Iniciar recuperacion segura de contrasena', false);

INSERT INTO admin_privado.roles_permisos (rol, permiso) VALUES
  ('AN', 'estadisticas.consultar'),
  ('AN', 'perfil.ver'),
  ('AN', 'solicitudes.informacion.crear'),
  ('AN', 'solicitudes.propias.consultar'),
  ('AP', 'administradores.asignar_rol'),
  ('AP', 'administradores.bloquear'),
  ('AP', 'administradores.consultar'),
  ('AP', 'administradores.crear'),
  ('AP', 'administradores.reactivar'),
  ('AP', 'administradores.revocar'),
  ('AP', 'auditoria.consultar'),
  ('AP', 'ayuda.gestionar'),
  ('AP', 'estadisticas.consultar'),
  ('AP', 'mantenimiento.gestionar'),
  ('AP', 'mensajes.publicar'),
  ('AP', 'notificaciones.individuales'),
  ('AP', 'notificaciones.masivas'),
  ('AP', 'perfil.ver'),
  ('AP', 'solicitudes.criticas.crear'),
  ('AP', 'solicitudes.criticas.resolver'),
  ('AP', 'solicitudes.informacion.crear'),
  ('AP', 'solicitudes.informacion.gestionar'),
  ('AP', 'solicitudes.propias.consultar'),
  ('AP', 'usuarios.bloquear'),
  ('AP', 'usuarios.consultar'),
  ('AP', 'usuarios.eliminar'),
  ('AP', 'usuarios.reactivar'),
  ('AP', 'usuarios.recuperacion'),
  ('AS', 'ayuda.gestionar'),
  ('AS', 'estadisticas.consultar'),
  ('AS', 'mensajes.publicar'),
  ('AS', 'notificaciones.individuales'),
  ('AS', 'perfil.ver'),
  ('AS', 'solicitudes.criticas.crear'),
  ('AS', 'solicitudes.informacion.crear'),
  ('AS', 'solicitudes.informacion.gestionar'),
  ('AS', 'solicitudes.propias.consultar'),
  ('AS', 'usuarios.consultar'),
  ('AS', 'usuarios.recuperacion');

COMMIT;
