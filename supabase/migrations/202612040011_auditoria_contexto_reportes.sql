BEGIN;

-- Registra el estado de confirmación en el instante de la transición.
DO $ciclo$
DECLARE
  ddl text := pg_get_functiondef('admin_privado.ayuda_cambiar_ciclo(uuid,text,text,boolean)'::regprocedure);
  ancla constant text := $a$jsonb_build_object('estado',anterior.estado),jsonb_build_object('estado',nuevo_estado));$a$;
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de auditoría del ciclo'; END IF;
  EXECUTE replace(ddl,ancla,$a$jsonb_build_object('estado',anterior.estado,
        'confirmacion_solucion',anterior.confirmacion_solucion),
      jsonb_build_object('estado',nuevo_estado,'confirmacion_solucion',confirmacion,
        'reporte_numero',anterior.numero));$a$);
END
$ciclo$;

CREATE FUNCTION admin_privado.origen_responsable_auditoria(p_actor text,p_rol text,p_accion text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT CASE
    WHEN p_rol IS NOT NULL THEN 'administrador'
    WHEN p_actor IN ('sistema','system','pg_cron') THEN 'sistema'
    WHEN p_actor IN ('postgres','service_role','supabase_admin','supabase_functions_admin')
      OR p_accion IN ('configurar_ejecutor','configurar_panel','mantenimiento.revertir','configurar_purga')
      THEN 'interno'
    ELSE 'historico'
  END;
$$;
REVOKE ALL ON FUNCTION admin_privado.origen_responsable_auditoria(text,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

DO $consulta$
DECLARE
  ddl text;
  contrato regprocedure;
  anterior constant text := $a$SELECT a.*, CASE$a$;
  actores constant text := $a$SELECT DISTINCT r.actor_uid AS uid,a.nombre FROM registros r
            LEFT JOIN admin_privado.administradores a ON a.usuario_uid=r.actor_uid$a$;
  objetivo constant text := $a$coalesce(objetivo.nombre, nullif(btrim(u.nombre),'')) AS objetivo_nombre$a$;
  enlace constant text := $a$LEFT JOIN public.usuarios u ON u.uid=r.objetivo_uid$a$;
  ultima constant text := $a$WHERE (p_desde IS NULL OR a.creado_en>=p_desde)$a$;
  busqueda constant text := $a$AND strpos(lower(concat_ws(' ',r.accion,r.motivo,actor.nombre,objetivo.nombre,u.nombre)),lower(btrim(p_consulta)))>0$a$;
BEGIN
  FOREACH contrato IN ARRAY ARRAY[
    'public.admin_filtrar_auditoria(text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid)'::regprocedure,
    'public.admin_buscar_auditoria(text,text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid)'::regprocedure
  ] LOOP
    -- El editor SQL de Testing conservó saltos CRLF en definiciones anteriores.
    ddl := replace(pg_get_functiondef(contrato),chr(13)||chr(10),chr(10));
    IF strpos(ddl,anterior)=0 OR strpos(ddl,actores)=0 OR strpos(ddl,objetivo)=0
      OR strpos(ddl,enlace)=0 OR strpos(ddl,ultima)=0 THEN
      RAISE EXCEPTION 'Contrato inesperado de auditoría: %',contrato;
    END IF;
    ddl := replace(ddl,anterior,$a$SELECT a.*, a.xmin::text AS transaccion, CASE
        WHEN a.datos_nuevos->>'resultado' IN ('solicitado','bloqueado','no_confirmado','error')
          THEN a.datos_nuevos->>'resultado'
        WHEN a.accion='identidad.envio_iniciado' THEN 'no_confirmado'
        WHEN a.accion LIKE 'identidad.%' AND a.datos_nuevos->>'fase'='completada'
          THEN 'confirmado'$a$);
    -- Expone la fecha global del registro más antiguo, incluso con filtros activos.
    ddl := replace(ddl,$a$'siguiente_cursor',CASE$a$,$a$
      'fecha_mas_antigua',(SELECT min(creado_en) FROM admin_privado.auditoria_administrativa),
      'siguiente_cursor',CASE$a$);
    ddl := replace(ddl,actores,$a$SELECT r.actor_uid AS uid,a.nombre,a.rol,a.es_titular,
              admin_privado.origen_responsable_auditoria(r.actor_uid,a.rol,min(r.accion)
                FILTER (WHERE r.accion IN ('configurar_ejecutor','configurar_panel','mantenimiento.revertir','configurar_purga'))) AS origen
            FROM registros r LEFT JOIN admin_privado.administradores a ON a.usuario_uid=r.actor_uid
            GROUP BY r.actor_uid,a.nombre,a.rol,a.es_titular$a$);
    ddl := replace(ddl,objetivo,objetivo||$a$,
        actor.es_titular AS actor_es_titular,
        admin_privado.origen_responsable_auditoria(r.actor_uid,actor.rol,r.accion) AS actor_origen,
        coalesce(r.datos_nuevos->>'reporte_numero',reporte.numero::text) AS reporte_numero$a$);
    ddl := replace(ddl,enlace,enlace||$a$
      LEFT JOIN admin_privado.ayuda_reportes reporte
        ON r.accion LIKE 'ayuda.%' AND r.objetivo_uid=reporte.id::text$a$);
    IF strpos(ddl,busqueda)>0 THEN
      ddl := replace(ddl,busqueda,$a$AND (
          (btrim(p_consulta) ~ '^#?[0-9]+$' AND
            coalesce(r.datos_nuevos->>'reporte_numero',reporte.numero::text)=ltrim(btrim(p_consulta),'#0'))
          OR strpos(lower(concat_ws(' ',r.accion,r.motivo,actor.nombre,objetivo.nombre,
            u.nombre,r.actor_uid,r.objetivo_uid,reporte.titulo,r.id,r.datos_nuevos->>'operacion',
            r.datos_nuevos->>'solicitud_id')),lower(btrim(p_consulta)))>0
        )$a$);
    ELSIF contrato::text LIKE '%admin_buscar_auditoria%' THEN
      RAISE EXCEPTION 'Contrato inesperado de búsqueda de auditoría';
    END IF;
    -- Contrasta cierres históricos únicamente con un evento inequívoco de la misma
    -- transacción. Devuelve los datos guardados sin añadirles inferencias.
    ddl := replace(ddl,$a$jsonb_agg(to_jsonb(p) ORDER BY creado_en DESC,id DESC) FROM pagina p$a$,$a$
        jsonb_agg((to_jsonb(p)-'transaccion') ||
          jsonb_build_object('confirmacion_historica', CASE WHEN p.accion='ayuda.cierre'
             AND NOT (p.datos_anteriores ? 'confirmacion_solucion')
             AND p.transaccion NOT IN ('0','1','2') THEN (
              SELECT CASE WHEN count(*)=1 THEN bool_and(ciclo.evento='confirmacion_solucion') END
              FROM admin_privado.ayuda_eventos cierre
              JOIN LATERAL (
                SELECT e.evento FROM admin_privado.ayuda_eventos e
                WHERE e.reporte_id=cierre.reporte_id AND e.creado_en<cierre.creado_en
                  AND e.evento IN ('resolucion','confirmacion_solucion','solucion_rechazada','reapertura')
                ORDER BY e.creado_en DESC,e.id DESC LIMIT 1
              ) ciclo ON true
              WHERE cierre.reporte_id::text=p.objetivo_uid AND cierre.actor_uid=p.actor_uid
                AND cierre.evento='cierre' AND cierre.xmin::text=p.transaccion
            ) END) ORDER BY creado_en DESC,id DESC) FROM pagina p$a$);
    EXECUTE ddl;
  END LOOP;
END
$consulta$;

DO $estadisticas$
DECLARE
  ddl text := pg_get_functiondef('public.admin_estadisticas_titular(integer)'::regprocedure);
  ancla constant text := 'FILTER (WHERE resuelto_en>=creado_en)';
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de estadísticas'; END IF;
  EXECUTE replace(ddl,ancla,$a$FILTER (WHERE estado IN ('resuelto','cerrado') AND resuelto_en>=creado_en)$a$);
END
$estadisticas$;

DO $inicio$
DECLARE
  ddl text := pg_get_functiondef('public.admin_inicio_titular()'::regprocedure);
  ancla constant text := $a$'alertas',admin_privado.alertas_ap_titular(actor),$a$;
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado del inicio titular'; END IF;
  EXECUTE replace(ddl,ancla,ancla||$a$
    'reportes_con_mensajes_sin_leer', CASE WHEN admin_privado.tiene_permiso('ayuda.gestionar') THEN (
      SELECT count(*) FROM admin_privado.ayuda_reportes r
      CROSS JOIN LATERAL admin_privado.ayuda_pendientes_lectura(r.id,actor,true) p
      WHERE p.cantidad>0
    ) END,$a$);
END
$inicio$;

NOTIFY pgrst,'reload schema';
COMMIT;
