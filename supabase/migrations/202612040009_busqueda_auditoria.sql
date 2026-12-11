BEGIN;

DO $busqueda$
DECLARE
  ddl text := pg_get_functiondef('public.admin_filtrar_auditoria(text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid)'::regprocedure);
  ancla constant text := 'WHERE (p_accion IS NULL OR r.accion=p_accion)';
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de auditoría'; END IF;
  ddl := replace(ddl,'admin_filtrar_auditoria(', 'admin_buscar_auditoria(p_consulta text, ');
  EXECUTE replace(ddl,ancla,$a$WHERE char_length(btrim(p_consulta)) BETWEEN 1 AND 254
        AND strpos(lower(concat_ws(' ',r.accion,r.motivo,actor.nombre,objetivo.nombre,u.nombre)),lower(btrim(p_consulta)))>0
        AND (p_accion IS NULL OR r.accion=p_accion)$a$);
END $busqueda$;

REVOKE ALL ON FUNCTION public.admin_buscar_auditoria(text,text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.admin_buscar_auditoria(text,text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
