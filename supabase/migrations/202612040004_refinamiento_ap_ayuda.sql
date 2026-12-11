BEGIN;

-- La respuesta se vincula a la propuesta que leyó el estudiante. La misma
-- transacción conserva el bloqueo de la fila durante la transición existente.
CREATE FUNCTION public.ayuda_responder_propuesta(
  p_reporte_id uuid, p_propuesta_en timestamptz, p_confirmada boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  estudiante text := admin_privado.exigir_identidad_soporte();
  reporte admin_privado.ayuda_reportes%ROWTYPE;
BEGIN
  SELECT * INTO reporte FROM admin_privado.ayuda_reportes
  WHERE id=p_reporte_id AND estudiante_uid=estudiante
    AND admin_privado.ayuda_categoria_visible(categoria) FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reporte no encontrado' USING ERRCODE='P0002'; END IF;
  IF p_propuesta_en IS NULL OR p_confirmada IS NULL OR reporte.estado<>'resuelto'
    OR reporte.resuelto_en IS DISTINCT FROM p_propuesta_en
    OR reporte.confirmacion_solucion IS NOT NULL THEN
    RAISE EXCEPTION 'La propuesta ya cambió' USING ERRCODE='22023';
  END IF;
  RETURN admin_privado.ayuda_cambiar_ciclo(p_reporte_id,
    CASE WHEN p_confirmada THEN 'confirmar_solucion' ELSE 'rechazar_solucion' END,
    NULL, false);
END;
$$;

DO $propuesta$
DECLARE
  ddl text := pg_get_functiondef('admin_privado.ayuda_cambiar_ciclo(uuid,text,text,boolean)'::regprocedure);
  envio constant text := 'PERFORM admin_privado.ayuda_registrar_mensaje(p_reporte_id,detalle,true,false,NULL);';
  evento constant text := 'jsonb_build_object(''estado'',anterior.estado),jsonb_build_object(''estado'',nuevo_estado),';
BEGIN
  IF strpos(ddl,envio)=0 OR strpos(ddl,evento)=0 OR strpos(ddl,'  ahora timestamptz;')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado del ciclo de Ayuda';
  END IF;
  ddl := replace(ddl,'  ahora timestamptz;','  ahora timestamptz; mensaje_solucion uuid;');
  ddl := replace(ddl,envio,
    'mensaje_solucion := (admin_privado.ayuda_registrar_mensaje(p_reporte_id,detalle,true,false,NULL)->>''mensaje_id'')::uuid;');
  EXECUTE replace(ddl,evento,
    'jsonb_build_object(''estado'',anterior.estado),'
    'jsonb_strip_nulls(jsonb_build_object(''estado'',nuevo_estado,''mensaje_solucion_id'',mensaje_solucion)),');
END
$propuesta$;

CREATE OR REPLACE FUNCTION admin_privado.ayuda_estado_ciclo(p_reporte admin_privado.ayuda_reportes)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object(
    'confirmacion_solucion',p_reporte.confirmacion_solucion,
    'solucion_propuesta', (
      SELECT m.contenido FROM admin_privado.ayuda_eventos r
      JOIN LATERAL (
        SELECT m.contenido FROM admin_privado.ayuda_mensajes m
        WHERE m.reporte_id=p_reporte.id AND m.tipo_autor='administrador'
          AND (r.datos_nuevos->>'mensaje_solucion_id'=m.id::text
            OR (r.datos_nuevos->>'mensaje_solucion_id' IS NULL AND EXISTS (
              SELECT FROM admin_privado.ayuda_eventos e
              WHERE e.reporte_id=r.reporte_id AND e.evento='mensaje_enviado'
                AND e.actor_uid=r.actor_uid AND e.xmin=r.xmin
                AND e.creado_en <= r.creado_en AND e.datos_nuevos->>'mensaje_id'=m.id::text)))
        ORDER BY m.creado_en DESC,m.id DESC LIMIT 1
      ) m ON true
      WHERE r.reporte_id=p_reporte.id AND r.evento='resolucion'
        AND r.creado_en=p_reporte.resuelto_en LIMIT 1),
    'puede_cerrar',p_reporte.estado='resuelto' AND
      (p_reporte.confirmacion_solucion IS TRUE OR statement_timestamp() >= p_reporte.resuelto_en + p.cerrar),
    'puede_solicitar_reapertura',p_reporte.estado='cerrado'
      AND statement_timestamp() < p_reporte.cerrado_en + p.reabrir AND a.id IS NULL,
    'reapertura_hasta',CASE WHEN p_reporte.estado='cerrado' THEN p_reporte.cerrado_en+p.reabrir END,
    'reapertura_pendiente',a.id IS NOT NULL,
    'reapertura_vencida',p_reporte.estado='cerrado'
      AND statement_timestamp() >= p_reporte.cerrado_en + p.reabrir)
  FROM admin_privado.ayuda_plazos p
  LEFT JOIN admin_privado.ayuda_reaperturas a ON a.reporte_id=p_reporte.id AND a.decision IS NULL
  WHERE p.unica;
$$;

-- Conserva la paginación y las condiciones de acceso de la bandeja instalada.
DO $bandeja$
DECLARE
  ddl text;
  columnas constant text := 'r.numero, r.creado_en,';
  filtro constant text := 'WHERE (';
BEGIN
  ddl := pg_get_functiondef('public.admin_ayuda_consultar_reportes(text,text,text,text,integer,timestamptz,uuid)'::regprocedure);
  IF strpos(ddl,columnas)=0 OR strpos(ddl,filtro)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de la bandeja de Ayuda';
  END IF;
  ddl := replace(ddl,columnas,
    'r.numero, r.confirmacion_solucion, EXISTS (SELECT FROM admin_privado.ayuda_reaperturas ar '
    'WHERE ar.reporte_id=r.id AND ar.decision IS NULL) AS reapertura_pendiente, r.creado_en,');
  EXECUTE ddl;
  ddl := replace(ddl,'admin_ayuda_consultar_reportes(', 'admin_ayuda_buscar_reportes(p_consulta text, ');
  ddl := regexp_replace(ddl, 'WHERE \(', 'WHERE char_length(btrim(p_consulta)) BETWEEN 1 AND 254 '
    'AND (CASE WHEN btrim(p_consulta) ~ ''^#?[0-9]+$'' '
    'THEN r.numero::text=ltrim(ltrim(btrim(p_consulta),''#''),''0'') '
    'ELSE strpos(lower(r.titulo),lower(btrim(p_consulta)))>0 '
    'OR strpos(lower(coalesce(u.nombre,'''')),lower(btrim(p_consulta)))>0 END) AND (');
  EXECUTE ddl;

  ddl := pg_get_functiondef('public.admin_ayuda_buscar_numero(bigint)'::regprocedure);
  IF strpos(ddl,'''asignado_a_nombre'',a.nombre')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de la búsqueda por número';
  END IF;
  EXECUTE replace(ddl,'''asignado_a_nombre'',a.nombre',
    '''asignado_a_nombre'',a.nombre,''confirmacion_solucion'',r.confirmacion_solucion,'
    '''reapertura_pendiente'',EXISTS (SELECT FROM admin_privado.ayuda_reaperturas ar '
    'WHERE ar.reporte_id=r.id AND ar.decision IS NULL)');
END
$bandeja$;

DO $resumen$
DECLARE
  ddl text := pg_get_functiondef('public.admin_ayuda_resumen_operativo()'::regprocedure);
  ancla constant text := $a$'pendientes_atencion',[[:space:]]*count\(\*\)[[:space:]]+FILTER[[:space:]]*\([[:space:]]*WHERE[[:space:]]+estado[[:space:]]+IN[[:space:]]*\($a$;
BEGIN
  IF ddl !~ ancla THEN
    RAISE EXCEPTION 'Contrato inesperado del resumen de Ayuda';
  END IF;
  EXECUTE regexp_replace(ddl,ancla,$b$'pendientes_atencion',
                count(*) FILTER (
                    WHERE EXISTS (SELECT FROM admin_privado.ayuda_reaperturas ar
                      WHERE ar.reporte_id=ayuda_reportes.id AND ar.decision IS NULL)
                        OR estado IN ($b$);
END
$resumen$;

CREATE FUNCTION admin_privado.alertas_ap_titular(p_actor text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path='' AS $$
  WITH casos AS (
    SELECT r.id, r.numero, r.titulo, r.estado, r.categoria, r.prioridad,
      r.confirmacion_solucion, r.creado_en, r.asignado_a_uid, r.resuelto_en,
      a.id AS reapertura_id, a.solicitada_en,
      r.estado='resuelto' AND (r.confirmacion_solucion IS TRUE OR
        statement_timestamp() >= r.resuelto_en + plazos.cerrar) AS puede_cerrar
    FROM admin_privado.ayuda_reportes r
    CROSS JOIN admin_privado.ayuda_plazos plazos
    LEFT JOIN admin_privado.ayuda_reaperturas a ON a.reporte_id=r.id AND a.decision IS NULL
    WHERE plazos.unica AND admin_privado.tiene_permiso('ayuda.gestionar')
  ), avisos AS (
    SELECT v.id, v.tipo, c.titulo, v.fecha, v.pendiente, to_jsonb(c) ||
      jsonb_build_object('reapertura_pendiente',c.reapertura_id IS NOT NULL) AS reporte,
      NULL::uuid AS solicitud_id
    FROM casos c
    LEFT JOIN LATERAL (
      SELECT e.id, e.creado_en
      FROM admin_privado.ayuda_eventos e
      WHERE e.reporte_id=c.id AND e.tipo_actor='estudiante'
        AND e.evento='mensaje_enviado'
        AND e.creado_en >= statement_timestamp()-interval '7 days'
      ORDER BY e.creado_en DESC,e.id DESC LIMIT 1
    ) m ON c.asignado_a_uid=p_actor AND c.estado NOT IN ('abierto','cerrado')
    LEFT JOIN LATERAL (
      SELECT e.id, e.creado_en
      FROM admin_privado.ayuda_eventos e
      WHERE e.reporte_id=c.id AND e.tipo_actor='estudiante'
        AND e.evento='solucion_rechazada'
        AND e.creado_en >= statement_timestamp()-interval '7 days'
      ORDER BY e.creado_en DESC,e.id DESC LIMIT 1
    ) s ON c.estado='en_revision' AND (c.asignado_a_uid=p_actor OR c.asignado_a_uid IS NULL)
    CROSS JOIN LATERAL (VALUES
      ('n:'||c.id,CASE WHEN c.categoria='apelacion' THEN 'apelacion' ELSE 'nuevo' END,
        c.creado_en,c.estado='abierto'),
      ('r:'||c.reapertura_id,'reapertura',c.solicitada_en,c.reapertura_id IS NOT NULL),
      ((CASE WHEN c.confirmacion_solucion IS TRUE THEN 'c:' ELSE 'v:' END)
         ||c.id||':'||extract(epoch FROM c.resuelto_en),
        CASE WHEN c.confirmacion_solucion IS TRUE THEN 'confirmada' ELSE 'cerrar_inactividad' END,
        c.resuelto_en,c.puede_cerrar),
      ('m:'||m.id,'mensaje',m.creado_en,false),
      ('s:'||s.id,'rechazada',s.creado_en,true)
    ) v(id,tipo,fecha,pendiente)
    WHERE v.id IS NOT NULL AND (v.pendiente OR v.tipo IN ('rechazada','mensaje'))
    UNION ALL
    SELECT 's:'||s.id,'solicitud_critica',s.accion,s.creado_en,true,NULL,s.id
    FROM admin_privado.solicitudes_criticas s
    WHERE s.estado='pendiente' AND s.solicitado_por_uid<>p_actor
      AND admin_privado.tiene_permiso('solicitudes.propias.consultar')
      AND admin_privado.tiene_permiso('solicitudes.criticas.resolver')
    UNION ALL
    SELECT 'i:'||s.id,'solicitud_informacion',s.titulo,s.creado_en,true,NULL,s.id
    FROM admin_privado.solicitudes_informacion s
    WHERE s.estado='pendiente' AND s.solicitado_por_uid<>p_actor
      AND admin_privado.tiene_permiso('solicitudes.propias.consultar')
      AND admin_privado.tiene_permiso('solicitudes.informacion.gestionar')
  ) SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY
      (a.tipo='reapertura') DESC,a.pendiente DESC,a.fecha DESC,a.id),'[]'::jsonb)
    FROM (SELECT * FROM avisos ORDER BY
      (tipo='reapertura') DESC,pendiente DESC,fecha DESC,id LIMIT 50) a;
$$;

DO $inicio$
DECLARE ddl text;
BEGIN
  ddl := pg_get_functiondef('public.admin_inicio_titular()'::regprocedure);
  IF strpos(ddl,'''actividad_reportes'',CASE')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado del Inicio del titular';
  END IF;
  ddl := replace(ddl,'''actividad_reportes'',CASE',
    '''alertas'',admin_privado.alertas_ap_titular(actor),''actividad_reportes'',CASE');
  EXECUTE replace(ddl,'''dia'',g.dia,','''dia'',(g.dia AT TIME ZONE ''America/Santiago'')::date,');
END
$inicio$;

DO $datos_admin$
DECLARE ddl text;
BEGIN
  ddl := pg_get_functiondef('public.admin_consultar_auditoria(integer,text,timestamptz,uuid)'::regprocedure);
  IF strpos(ddl,'AS actor_nombre,')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de auditoría';
  END IF;
  EXECUTE replace(ddl,'AS actor_nombre,','AS actor_nombre, actor.rol AS actor_rol,');
  ddl := pg_get_functiondef('public.admin_consultar_operacion(uuid[])'::regprocedure);
  IF strpos(ddl,'c.vigente_hasta, c.retirada_en, c.destinatario_uid')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de comunicados';
  END IF;
  EXECUTE replace(ddl,'c.vigente_hasta, c.retirada_en, c.destinatario_uid',
    'c.vigente_hasta, c.retirada_en, c.destinatario_uid, '
    '(SELECT a.nombre FROM admin_privado.administradores a WHERE a.usuario_uid=c.autor_uid) AS autor_nombre, '
    '(SELECT coalesce(nullif(btrim(u.nombre),''''),u.correo_principal) '
    'FROM public.usuarios u WHERE u.uid=c.destinatario_uid) AS destinatario_nombre');
END
$datos_admin$;

REVOKE ALL ON FUNCTION admin_privado.alertas_ap_titular(text),
  public.ayuda_responder_propuesta(uuid,timestamptz,boolean),
  public.admin_ayuda_buscar_reportes(text,text,text,text,text,integer,timestamptz,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ayuda_responder_propuesta(uuid,timestamptz,boolean),
  public.admin_ayuda_buscar_reportes(text,text,text,text,text,integer,timestamptz,uuid)
  TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
