BEGIN;

CREATE FUNCTION admin_privado.texto_auditoria_visible(p_texto text)
RETURNS text LANGUAGE sql IMMUTABLE STRICT SET search_path='' AS $$
  SELECT CASE WHEN p_texto ~* $pat$(-----BEGIN [^-]*PRIVATE KEY-----|\mBearer[[:space:]]+\S+|\meyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+|\m(sb_secret_|gh[pousr]_|AIza)[A-Za-z0-9_-]{16,}|\m[0-9a-f]{64}\M|(password|contrase[ñn]a|token|secreto|secret|api[ _-]?key|credencial)[[:space:]]*(es[[:space:]]+|[:=]))$pat$
    THEN '[Información reservada]'
    ELSE regexp_replace(p_texto,$pat$https?://[^[:space:]<>"']+$pat$,'[Enlace omitido]','gi') END;
$$;

-- Los campos técnicos se seleccionan individualmente. Ningún objeto, array o
-- cadena de una clave desconocida se devuelve a través de estos RPC.
CREATE OR REPLACE FUNCTION admin_privado.datos_auditoria_visibles(p_datos jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT CASE WHEN jsonb_typeof(p_datos)='object' THEN (
    SELECT coalesce(jsonb_object_agg(c.clave,
      CASE WHEN jsonb_typeof(c.valor)='string'
        THEN to_jsonb(admin_privado.texto_auditoria_visible(c.valor #>> '{}')) ELSE c.valor END),'{}')
    FROM jsonb_each(p_datos) c(clave,valor)
    WHERE c.clave IN (
      'id','operacion','solicitud_id','suspension_id','mensaje_id','mensaje_solucion_id',
      'reporte_numero','estado','estado_administrativo_anterior','estado_administrativo_nuevo',
      'fase','tipo','accion','accion_solicitada','resultado','codigo','correo','rol','categoria',
      'habilitado','ejecutada','ejecutado','exito','cerrado','programado','vencido_en','inicio','fin',
      'mantenimiento_activo','confirmacion_solucion','estado_anterior','estado_actual','aprobaciones_desde',
      'autorizado_por','solicitado_por_uid','resuelto_por_uid','asignado_a_uid')
      AND jsonb_typeof(c.valor) IN ('string','boolean','number','null')
      AND (c.clave<>'correo' OR c.valor IN ('"solicitud_aceptada"'::jsonb,'null'::jsonb))
  ) ELSE '{}'::jsonb END;
$$;

DO $rutas$
DECLARE
  contrato regprocedure;
  ddl text;
  motivo constant text := 'a.motivo,';
  anterior constant text := 'a.datos_anteriores,';
  nuevo constant text := 'a.datos_nuevos,';
BEGIN
  ddl := pg_get_functiondef('public.admin_consultar_auditoria(integer,text,timestamptz,uuid)'::regprocedure);
  IF strpos(ddl,motivo)=0 OR strpos(ddl,anterior)=0 OR strpos(ddl,nuevo)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de auditoría clásica';
  END IF;
  ddl := replace(ddl,motivo,'admin_privado.texto_auditoria_visible(a.motivo) AS motivo,');
  ddl := replace(ddl,anterior,'admin_privado.datos_auditoria_visibles(a.datos_anteriores) AS datos_anteriores,');
  EXECUTE replace(ddl,nuevo,'admin_privado.datos_auditoria_visibles(a.datos_nuevos) AS datos_nuevos,');

  FOREACH contrato IN ARRAY ARRAY[
    'public.admin_filtrar_auditoria(text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid)'::regprocedure,
    'public.admin_buscar_auditoria(text,text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid)'::regprocedure
  ] LOOP
    ddl := pg_get_functiondef(contrato);
    IF strpos(ddl,$a$-'datos_anteriores'-'datos_nuevos') ||$a$)=0 THEN
      RAISE EXCEPTION 'Contrato inesperado de auditoría filtrada: %',contrato;
    END IF;
    ddl := replace(ddl,$a$-'datos_anteriores'-'datos_nuevos') ||$a$,
      $a$-'datos_anteriores'-'datos_nuevos'-'motivo') ||
      jsonb_build_object('motivo',admin_privado.texto_auditoria_visible(p.motivo)) ||$a$);
    ddl := replace(ddl,'r.accion,r.motivo,actor.nombre',
      'r.accion,admin_privado.texto_auditoria_visible(r.motivo),actor.nombre');
    EXECUTE ddl;
  END LOOP;

  ddl := pg_get_functiondef('admin_privado.contexto_auditoria_operativa(jsonb)'::regprocedure);
  IF strpos(ddl,'informativa.respuesta')=0 OR strpos(ddl,'solicitud.motivo')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de motivos de auditoría';
  END IF;
  ddl := replace(ddl,'solicitud.motivo','admin_privado.texto_auditoria_visible(solicitud.motivo)');
  ddl := replace(ddl,'informativa.motivo','admin_privado.texto_auditoria_visible(informativa.motivo)');
  ddl := replace(ddl,'informativa.respuesta','admin_privado.texto_auditoria_visible(informativa.respuesta)');
  ddl := replace(ddl,$a$'mantenimiento.activar','mantenimiento.desactivar','notificaciones.masivas')$a$,
    $a$'mantenimiento.activar','mantenimiento.desactivar','notificaciones.masivas',
      'solicitud_critica_transicion_vencida')$a$);
  EXECUTE replace(ddl,'SELECT s.motivo FROM admin_privado.suspension_solicitudes s',
    'SELECT admin_privado.texto_auditoria_visible(s.motivo) FROM admin_privado.suspension_solicitudes s');

  ddl := pg_get_functiondef('public.admin_historial_suspension(text)'::regprocedure);
  IF strpos(ddl,'h.datos_anteriores,h.datos_nuevos')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de revisiones de suspensión';
  END IF;
  ddl := replace(ddl,'p.motivo FROM admin_privado.',
    'admin_privado.texto_auditoria_visible(p.motivo) FROM admin_privado.');
  ddl := replace(ddl,$a$h.datos_anteriores->>'motivo' FROM$a$,
    $a$admin_privado.texto_auditoria_visible(h.datos_anteriores->>'motivo') FROM$a$);
  ddl := replace(ddl,'s.motivo) AS motivo_original',
    'admin_privado.texto_auditoria_visible(s.motivo)) AS motivo_original');
  ddl := regexp_replace(ddl,
    $a$s[.](motivo|mensaje|observaciones),$a$,
    $a$admin_privado.texto_auditoria_visible(s.\1) AS \1,$a$,'g');
  EXECUTE replace(ddl,'h.datos_anteriores,h.datos_nuevos',$a$
    (SELECT jsonb_object_agg(t.clave,admin_privado.texto_auditoria_visible(t.valor))
      FROM jsonb_each_text(h.datos_anteriores) t(clave,valor)
      WHERE t.clave IN ('motivo','mensaje','observaciones')) AS datos_anteriores,
    (SELECT jsonb_object_agg(t.clave,admin_privado.texto_auditoria_visible(t.valor))
      FROM jsonb_each_text(h.datos_nuevos) t(clave,valor)
      WHERE t.clave IN ('motivo','mensaje','observaciones')) AS datos_nuevos$a$);

  -- El formulario de edición se alimenta del historial saneado. Reenviar
  -- un valor saneado sin editar no debe sobrescribir el texto almacenado.
  ddl := pg_get_functiondef('public.admin_editar_suspension(text,uuid,text,text,text)'::regprocedure);
  IF strpos(ddl,$a$SET motivo=btrim(p_motivo),mensaje=btrim(p_mensaje),observaciones=nullif(btrim(p_observaciones),'')$a$)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de edición de suspensión';
  END IF;
  EXECUTE replace(ddl,$a$SET motivo=btrim(p_motivo),mensaje=btrim(p_mensaje),observaciones=nullif(btrim(p_observaciones),'')$a$,$a$
    SET motivo=CASE WHEN btrim(p_motivo) IS NOT DISTINCT FROM
        admin_privado.texto_auditoria_visible(anterior.motivo) THEN anterior.motivo ELSE btrim(p_motivo) END,
      mensaje=CASE WHEN btrim(p_mensaje) IS NOT DISTINCT FROM
        admin_privado.texto_auditoria_visible(anterior.mensaje) THEN anterior.mensaje ELSE btrim(p_mensaje) END,
      observaciones=CASE WHEN nullif(btrim(p_observaciones),'') IS NOT DISTINCT FROM
        admin_privado.texto_auditoria_visible(anterior.observaciones)
        THEN anterior.observaciones ELSE nullif(btrim(p_observaciones),'') END$a$);

  ddl := pg_get_functiondef('public.admin_ayuda_obtener_reporte(uuid,integer,timestamptz,uuid,integer,timestamptz,uuid)'::regprocedure);
  IF strpos(ddl,'e.datos_anteriores,')=0 OR strpos(ddl,'e.datos_nuevos,')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de historial de Ayuda';
  END IF;
  ddl := replace(ddl,'e.datos_anteriores,','admin_privado.datos_auditoria_visibles(e.datos_anteriores) AS datos_anteriores,');
  EXECUTE replace(ddl,'e.datos_nuevos,','admin_privado.datos_auditoria_visibles(e.datos_nuevos) AS datos_nuevos,');
END
$rutas$;

REVOKE ALL ON FUNCTION admin_privado.texto_auditoria_visible(text)
  FROM PUBLIC,anon,authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
