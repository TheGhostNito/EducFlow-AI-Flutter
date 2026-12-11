BEGIN;

-- Una verificación genérica anterior no acredita la edad.
ALTER TABLE admin_privado.participantes_piloto
  ADD COLUMN mayoria_edad_verificada_en timestamptz;

CREATE OR REPLACE FUNCTION admin_privado.piloto_autorizado(p_uid text)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT EXISTS (SELECT FROM admin_privado.participantes_piloto
    WHERE uid=p_uid AND revocado_en IS NULL AND mayoria_edad_verificada_en<=statement_timestamp());
$$;

CREATE FUNCTION admin_privado.rol_autorizado_piloto(p_rol text,p_titular boolean)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT coalesce((SELECT NOT piloto_restringido OR (p_rol='AP' AND p_titular)
    FROM admin_privado.configuracion_panel WHERE unica),false);
$$;

DO $contexto$
DECLARE
  ddl text;
  condicion constant text := 'admin_privado.rol_autorizado_piloto(v_admin.rol,v_admin.es_titular)';
BEGIN
  ddl := pg_get_functiondef('admin_privado.permiso_uid(text,text)'::regprocedure);
  IF strpos(ddl,'AND (NOT p.solo_titular')=0 THEN
    RAISE EXCEPTION 'Contrato de permisos inesperado';
  END IF;
  EXECUTE replace(ddl,'AND (NOT p.solo_titular',
    'AND admin_privado.rol_autorizado_piloto(a.rol,a.es_titular) AND (NOT p.solo_titular');

  ddl := pg_get_functiondef('public.admin_contexto_actual()'::regprocedure);
  IF strpos(ddl,'IF v_admin.estado = ''activo'' THEN')=0
    OR strpos(ddl,'v_admin.estado = ''activo'' AND admin_privado.panel_habilitado()')=0 THEN
    RAISE EXCEPTION 'Contexto de administración inesperado';
  END IF;
  ddl := replace(ddl,'IF v_admin.estado = ''activo'' THEN',
    'IF v_admin.estado = ''activo'' AND '||condicion||' THEN');
  EXECUTE replace(ddl,'v_admin.estado = ''activo'' AND admin_privado.panel_habilitado()',
    'v_admin.estado = ''activo'' AND admin_privado.panel_habilitado() AND '||condicion);
END
$contexto$;

CREATE OR REPLACE FUNCTION public.gemini_estudiante_actual()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT u.uid FROM public.usuarios u
  WHERE u.uid=public.current_educflow_firebase_uid()
    AND u.nivel_educativo='superior' AND admin_privado.piloto_autorizado(u.uid)
    AND EXISTS (SELECT FROM admin_privado.configuracion_panel c
      WHERE c.unica AND c.piloto_restringido AND c.gemini_directo_cerrado)
    AND admin_privado.estado_mantenimiento()->>'mantenimiento_activo'='false';
$$;

REVOKE ALL ON FUNCTION admin_privado.rol_autorizado_piloto(text,boolean)
  FROM PUBLIC,anon,authenticated,service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
