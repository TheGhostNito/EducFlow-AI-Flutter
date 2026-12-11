BEGIN;

-- Los RPC académicos, las políticas de propiedad y los intermediarios Edge
-- usan esta identidad. Ayuda y el panel usan la clasificación de cuenta.
CREATE OR REPLACE FUNCTION public.current_firebase_uid()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT uid FROM admin_privado.cuenta_actual()
  WHERE tipo='estudiante'
    AND admin_privado.estado_mantenimiento()->>'mantenimiento_activo'='false';
$$;

-- Incluye los buckets académicos aunque exista una política permisiva previa.
CREATE POLICY almacenamiento_academico_vigente ON storage.objects
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (bucket_id NOT IN ('ocr-temp','horarios-originales')
    OR (SELECT public.is_educflow_firebase_user()))
  WITH CHECK (bucket_id NOT IN ('ocr-temp','horarios-originales')
    OR (SELECT public.is_educflow_firebase_user()));
CREATE POLICY almacenamiento_academico_anon_cerrado ON storage.objects
  AS RESTRICTIVE FOR ALL TO anon
  USING (bucket_id NOT IN ('ocr-temp','horarios-originales'))
  WITH CHECK (bucket_id NOT IN ('ocr-temp','horarios-originales'));

ALTER TABLE admin_privado.configuracion_panel
  ADD CONSTRAINT piloto_sin_purga CHECK (NOT piloto_restringido OR NOT purga_identidad_habilitada),
  ADD COLUMN mantenimiento_firestore tstzrange,
  ADD CONSTRAINT intervalo_mantenimiento_firestore CHECK (mantenimiento_firestore IS NULL OR
    (NOT isempty(mantenimiento_firestore) AND NOT lower_inf(mantenimiento_firestore)
      AND NOT upper_inf(mantenimiento_firestore) AND lower_inc(mantenimiento_firestore)
      AND NOT upper_inc(mantenimiento_firestore)));

-- El operador publica y lee de vuelta primero la ventana en Firestore.
-- Un registro SQL nunca inicia una ventana del piloto sin el intervalo confirmado.
CREATE FUNCTION admin_privado.exigir_ventana_firestore()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF NEW.mantenimiento_activo AND EXISTS (
    SELECT FROM admin_privado.configuracion_panel c WHERE c.unica AND c.piloto_restringido
      AND (NEW.inicio IS NULL OR NEW.fin IS NULL OR c.mantenimiento_firestore IS NULL
        OR NOT (c.mantenimiento_firestore @> tstzrange(NEW.inicio,NEW.fin,'[)')))
  ) THEN
    RAISE EXCEPTION 'La ventana del piloto requiere cobertura confirmada en Firestore' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER verificar_ventana_firestore BEFORE INSERT OR UPDATE ON admin_privado.estado_operativo
  FOR EACH ROW EXECUTE FUNCTION admin_privado.exigir_ventana_firestore();
REVOKE ALL ON FUNCTION admin_privado.exigir_ventana_firestore() FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION admin_privado.proteger_ventana_firestore_vigente()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF NEW.piloto_restringido AND EXISTS (
    SELECT FROM admin_privado.estado_operativo o WHERE o.unica AND o.mantenimiento_activo
      AND (o.fin IS NULL OR o.fin>statement_timestamp())
      AND (o.inicio IS NULL OR o.fin IS NULL OR NEW.mantenimiento_firestore IS NULL
        OR NOT (NEW.mantenimiento_firestore @> tstzrange(o.inicio,o.fin,'[)')))
  ) THEN
    RAISE EXCEPTION 'El control Firestore debe cubrir la ventana vigente' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER proteger_ventana_firestore_vigente
  BEFORE UPDATE OF piloto_restringido,mantenimiento_firestore ON admin_privado.configuracion_panel
  FOR EACH ROW EXECUTE FUNCTION admin_privado.proteger_ventana_firestore_vigente();
REVOKE ALL ON FUNCTION admin_privado.proteger_ventana_firestore_vigente() FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION admin_privado.administrador_autorizado_piloto(p_uid text,p_rol text,p_titular boolean)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT coalesce((SELECT NOT piloto_restringido OR
    (p_rol='AP' AND p_titular AND admin_privado.piloto_autorizado(p_uid))
    FROM admin_privado.configuracion_panel WHERE unica),false);
$$;
REVOKE ALL ON FUNCTION admin_privado.administrador_autorizado_piloto(text,text,boolean)
  FROM PUBLIC,anon,authenticated,service_role;

-- Un titular administrativo también debe pertenecer a la lista adulta del piloto.
DO $perimetro$
DECLARE
  ddl text;
BEGIN
  ddl := pg_get_functiondef('public.admin_contexto_actual()'::regprocedure);
  IF strpos(ddl,'admin_privado.rol_autorizado_piloto(v_admin.rol,v_admin.es_titular)')=0 THEN
    RAISE EXCEPTION 'Contrato de contexto administrativo inesperado';
  END IF;
  EXECUTE replace(ddl,'admin_privado.rol_autorizado_piloto(v_admin.rol,v_admin.es_titular)',
    'admin_privado.administrador_autorizado_piloto(v_admin.usuario_uid,v_admin.rol,v_admin.es_titular)');
  ddl := pg_get_functiondef('admin_privado.permiso_uid(text,text)'::regprocedure);
  IF strpos(ddl,'admin_privado.rol_autorizado_piloto(a.rol,a.es_titular)')=0 THEN
    RAISE EXCEPTION 'Contrato de permiso administrativo inesperado';
  END IF;
  EXECUTE replace(ddl,'admin_privado.rol_autorizado_piloto(a.rol,a.es_titular)',
    'admin_privado.administrador_autorizado_piloto(a.usuario_uid,a.rol,a.es_titular)');
END
$perimetro$;

NOTIFY pgrst,'reload schema';
COMMIT;
