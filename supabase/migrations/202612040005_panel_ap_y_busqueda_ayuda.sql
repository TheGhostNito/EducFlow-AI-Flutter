BEGIN;

CREATE FUNCTION public.admin_filtrar_auditoria(
  p_accion text DEFAULT NULL, p_actor_uid text DEFAULT NULL,
  p_resultado text DEFAULT NULL, p_desde timestamptz DEFAULT NULL,
  p_hasta timestamptz DEFAULT NULL, p_limite integer DEFAULT 50,
  p_antes_en timestamptz DEFAULT NULL, p_antes_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM admin_privado.exigir_permiso('auditoria.consultar');
  IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100
    OR (p_antes_en IS NULL) <> (p_antes_id IS NULL)
    OR p_desde >= p_hasta THEN
    RAISE EXCEPTION 'Filtros o cursor inválidos' USING ERRCODE='22023';
  END IF;
  RETURN (
    WITH registros AS (
      SELECT a.*, CASE
        WHEN a.datos_nuevos->'exito'='true' OR a.datos_nuevos->'ejecutado'='true'
          THEN 'confirmado'
        WHEN a.datos_nuevos->'exito'='false' OR jsonb_typeof(a.datos_nuevos->'error')='string'
          THEN 'error'
        WHEN a.datos_nuevos->>'estado' IN ('aprobada','rechazada','respondida')
          THEN a.datos_nuevos->>'estado'
      END AS resultado
      FROM admin_privado.auditoria_administrativa a
      WHERE (p_desde IS NULL OR a.creado_en>=p_desde)
        AND (p_hasta IS NULL OR a.creado_en<p_hasta)
    ), candidatos AS (
      SELECT r.*, actor.nombre AS actor_nombre, actor.rol AS actor_rol,
        coalesce(objetivo.nombre, nullif(btrim(u.nombre),'')) AS objetivo_nombre
      FROM registros r
      LEFT JOIN admin_privado.administradores actor ON actor.usuario_uid=r.actor_uid
      LEFT JOIN admin_privado.administradores objetivo ON objetivo.usuario_uid=r.objetivo_uid
      LEFT JOIN public.usuarios u ON u.uid=r.objetivo_uid
      WHERE (p_accion IS NULL OR r.accion=p_accion)
        AND (p_actor_uid IS NULL OR r.actor_uid=p_actor_uid)
        AND (p_resultado IS NULL OR r.resultado=p_resultado)
        AND (p_antes_en IS NULL OR (r.creado_en,r.id)<(p_antes_en,p_antes_id))
      ORDER BY r.creado_en DESC,r.id DESC LIMIT p_limite+1
    ), pagina AS (
      SELECT * FROM candidatos ORDER BY creado_en DESC,id DESC LIMIT p_limite
    )
    SELECT jsonb_build_object(
      'registros',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY creado_en DESC,id DESC) FROM pagina p),'[]'),
      'acciones',coalesce((SELECT jsonb_agg(DISTINCT accion ORDER BY accion) FROM registros),'[]'),
      'responsables',coalesce((
        SELECT jsonb_agg(to_jsonb(responsable) ORDER BY responsable.nombre,responsable.uid)
          FROM (SELECT DISTINCT r.actor_uid AS uid,a.nombre FROM registros r
            LEFT JOIN admin_privado.administradores a ON a.usuario_uid=r.actor_uid) responsable
      ),'[]'),
      'siguiente_cursor',CASE WHEN (SELECT count(*) FROM candidatos)>p_limite THEN (
        SELECT jsonb_build_object('antes_en',creado_en,'antes_id',id)
        FROM pagina ORDER BY creado_en,id LIMIT 1
      ) END
    )
  );
END;
$$;

CREATE FUNCTION public.ayuda_buscar_mis_reportes(
  p_consulta text DEFAULT NULL, p_filtro text DEFAULT NULL,
  p_limite integer DEFAULT 50, p_antes_en timestamptz DEFAULT NULL, p_antes_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  v_uid text := admin_privado.exigir_identidad_soporte();
  consulta text := lower(btrim(coalesce(p_consulta,'')));
  numero_buscado text;
BEGIN
  IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100 OR length(consulta)>150
    OR (p_antes_en IS NULL) <> (p_antes_id IS NULL)
    OR p_filtro NOT IN ('en_curso','cerrado') THEN
    RAISE EXCEPTION 'Filtros o cursor inválidos' USING ERRCODE='22023';
  END IF;
  IF consulta ~ '^#?[0-9]+$' THEN
    numero_buscado := ltrim(consulta,'#0');
  END IF;
  RETURN (
    WITH propios AS (
      SELECT r.id,r.numero,r.titulo,r.categoria,r.estado,r.creado_en,r.confirmacion_solucion
      FROM admin_privado.ayuda_reportes r
      WHERE r.estudiante_uid=v_uid AND admin_privado.ayuda_categoria_visible(r.categoria)
    ), candidatos AS (
      SELECT * FROM propios r
      WHERE (p_filtro IS NULL OR (r.estado='cerrado')=(p_filtro='cerrado'))
        AND (consulta='' OR strpos(lower(r.titulo),consulta)>0 OR r.numero::text=numero_buscado)
        AND (p_antes_en IS NULL OR (r.creado_en,r.id)<(p_antes_en,p_antes_id))
      ORDER BY r.creado_en DESC,r.id DESC LIMIT p_limite+1
    ), pagina AS (
      SELECT c.*, (
        SELECT max(m.creado_en) FROM admin_privado.ayuda_mensajes m
        WHERE m.reporte_id=c.id AND m.tipo_autor='administrador'
      ) AS ultimo_mensaje_soporte
      FROM candidatos c ORDER BY c.creado_en DESC,c.id DESC LIMIT p_limite
    )
    SELECT jsonb_build_object(
      'reportes',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY creado_en DESC,id DESC) FROM pagina p),'[]'),
      'total',(SELECT count(*) FROM propios),
      'siguiente_cursor',CASE WHEN (SELECT count(*) FROM candidatos)>p_limite THEN (
        SELECT jsonb_build_object('antes_en',creado_en,'antes_id',id)
        FROM pagina ORDER BY creado_en,id LIMIT 1
      ) END
    )
  );
END;
$$;

CREATE FUNCTION public.admin_estadisticas_titular(p_dias integer DEFAULT 30)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  actor text := admin_privado.firebase_uid_validado();
  hoy date := (statement_timestamp() AT TIME ZONE 'America/Santiago')::date;
  desde date;
BEGIN
  IF NOT EXISTS (SELECT FROM admin_privado.administradores
    WHERE usuario_uid=actor AND rol='AP' AND es_titular AND estado='activo') THEN
    RAISE EXCEPTION 'Solo el AP titular' USING ERRCODE='42501';
  END IF;
  PERFORM admin_privado.exigir_permiso('estadisticas.consultar');
  IF p_dias IS NULL OR p_dias NOT IN (7,30,90) THEN
    RAISE EXCEPTION 'Período inválido' USING ERRCODE='22023';
  END IF;
  desde := hoy-p_dias+1;
  RETURN jsonb_build_object(
    'cuentas',CASE WHEN admin_privado.tiene_permiso('usuarios.consultar') THEN (
      SELECT jsonb_build_object(
        'total',count(*),
        'habilitadas',count(*) FILTER (WHERE a.estado IS NULL OR a.estado IN ('activo','reactivado')),
        'suspendidas',count(*) FILTER (WHERE a.estado='bloqueado'),
        'transicion',count(*) FILTER (WHERE a.estado IN ('bloqueando','reactivando')),
        'nuevas',count(*) FILTER (WHERE u.fecha_creacion >= desde::timestamp AT TIME ZONE 'America/Santiago')
      )
      FROM public.usuarios u LEFT JOIN admin_privado.acceso_estudiantil a ON a.uid=u.uid
      WHERE admin_privado.uid_es_estudiante(u.uid)
    ) END,
    'reportes',CASE WHEN admin_privado.tiene_permiso('ayuda.gestionar') THEN (
      WITH recibidos AS (
        SELECT r.*, (r.creado_en AT TIME ZONE 'America/Santiago')::date AS dia
        FROM admin_privado.ayuda_reportes r
        WHERE r.creado_en>=desde::timestamp AT TIME ZONE 'America/Santiago'
          AND r.creado_en<(hoy+1)::timestamp AT TIME ZONE 'America/Santiago'
      )
      SELECT jsonb_build_object(
        'total',count(*),
        'pendientes',count(*) FILTER (WHERE estado IN ('abierto','en_revision','esperando_respuesta')),
        'resueltos',count(*) FILTER (WHERE estado IN ('resuelto','cerrado')),
        'minutos_resolucion',round(avg(extract(epoch FROM (resuelto_en-creado_en))/60)
          FILTER (WHERE resuelto_en>=creado_en)),
        'por_estado',coalesce((SELECT jsonb_object_agg(estado,cantidad) FROM (
          SELECT estado,count(*) AS cantidad FROM recibidos GROUP BY estado) e),'{}'),
        'por_categoria',coalesce((SELECT jsonb_object_agg(categoria,cantidad) FROM (
          SELECT categoria,count(*) AS cantidad FROM recibidos GROUP BY categoria) c),'{}'),
        'actividad',(
          SELECT jsonb_agg(jsonb_build_object('dia',desde+d,'cantidad',
            (SELECT count(*) FROM recibidos WHERE dia=desde+d)) ORDER BY d)
          FROM generate_series(0,p_dias-1) d
        )
      ) FROM recibidos
    ) END
  );
END;
$$;

CREATE FUNCTION admin_privado.ayuda_propuestas_chat(p_reporte admin_privado.ayuda_reportes)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  WITH resoluciones AS (
    SELECT e.*,e.xmin AS transaccion,lead(e.creado_en) OVER (ORDER BY e.creado_en,e.id) AS siguiente
    FROM admin_privado.ayuda_eventos e
    WHERE e.reporte_id=p_reporte.id AND e.evento='resolucion'
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'fecha',r.creado_en,'mensaje_id',m.id,'contenido',m.contenido,
    'estado',CASE
      WHEN respuesta.evento='confirmacion_solucion' THEN 'confirmada'
      WHEN respuesta.evento='solucion_rechazada' THEN 'rechazada'
      WHEN r.siguiente IS NOT NULL THEN 'sustituida'
      WHEN p_reporte.resuelto_en=r.creado_en AND p_reporte.confirmacion_solucion IS TRUE THEN 'confirmada'
      WHEN p_reporte.resuelto_en=r.creado_en AND p_reporte.estado='resuelto' THEN 'pendiente'
      ELSE 'invalidada'
    END
  ) ORDER BY r.creado_en,r.id),'[]')
  FROM resoluciones r
  LEFT JOIN LATERAL (
    SELECT m.id,m.contenido FROM admin_privado.ayuda_mensajes m
    WHERE m.reporte_id=r.reporte_id AND m.tipo_autor='administrador' AND (
      r.datos_nuevos->>'mensaje_solucion_id'=m.id::text OR
      (r.datos_nuevos->>'mensaje_solucion_id' IS NULL AND EXISTS (
        SELECT FROM admin_privado.ayuda_eventos e
        WHERE e.reporte_id=r.reporte_id AND e.evento='mensaje_enviado'
          AND e.actor_uid=r.actor_uid AND e.xmin=r.transaccion AND e.creado_en<=r.creado_en
          AND e.datos_nuevos->>'mensaje_id'=m.id::text))
    )
    ORDER BY m.creado_en DESC,m.id DESC LIMIT 1
  ) m ON true
  LEFT JOIN LATERAL (
    SELECT e.evento FROM admin_privado.ayuda_eventos e
    WHERE e.reporte_id=r.reporte_id AND e.evento IN ('confirmacion_solucion','solucion_rechazada')
      AND (
        (e.datos_nuevos->>'propuesta_en')::timestamptz=r.creado_en OR
        (e.datos_nuevos->>'propuesta_en' IS NULL AND e.creado_en>=r.creado_en
          AND (r.siguiente IS NULL OR e.creado_en<r.siguiente))
      )
    ORDER BY e.creado_en,e.id LIMIT 1
  ) respuesta ON true;
$$;

DO $chat$
DECLARE
  definicion text := pg_get_functiondef('admin_privado.ayuda_estado_ciclo(admin_privado.ayuda_reportes)'::regprocedure);
  ancla text := $a$'confirmacion_solucion',p_reporte.confirmacion_solucion,$a$;
  datos_evento text := $a$'mensaje_solucion_id',mensaje_solucion)),$a$;
BEGIN
  IF strpos(definicion,ancla)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado del estado del caso';
  END IF;
  EXECUTE replace(definicion,ancla,ancla||
    $a$'propuestas_chat',admin_privado.ayuda_propuestas_chat(p_reporte),$a$);
  definicion := pg_get_functiondef('admin_privado.ayuda_cambiar_ciclo(uuid,text,text,boolean)'::regprocedure);
  IF strpos(definicion,datos_evento)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado del evento del caso';
  END IF;
  EXECUTE replace(definicion,datos_evento,$a$'mensaje_solucion_id',mensaje_solucion,
    'propuesta_en',CASE WHEN evento IN ('confirmacion_solucion','solucion_rechazada')
      THEN anterior.resuelto_en END)),$a$);
END;
$chat$;

CREATE OR REPLACE FUNCTION public.ayuda_gestionar_mi_reporte(
  p_reporte_id uuid,p_accion text,p_detalle text DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF lower(btrim(p_accion)) IN ('confirmar_solucion','rechazar_solucion') THEN
    RAISE EXCEPTION 'Se requiere la versión de la propuesta' USING ERRCODE='22023';
  END IF;
  RETURN admin_privado.ayuda_cambiar_ciclo(p_reporte_id,p_accion,p_detalle,false);
END;
$$;

DO $adjuntos$
DECLARE
  definicion text := pg_get_functiondef('public.ayuda_listar_adjuntos(uuid)'::regprocedure);
  ancla text := $a$'mime', o.metadata->>'mimetype'$a$;
BEGIN
  IF strpos(definicion,ancla)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de adjuntos';
  END IF;
  EXECUTE replace(definicion,ancla,ancla||$a$, 'creado_en', to_jsonb(o)->'created_at'$a$);
END;
$adjuntos$;

REVOKE ALL ON FUNCTION admin_privado.ayuda_propuestas_chat(admin_privado.ayuda_reportes)
  FROM PUBLIC,anon,authenticated,service_role;

REVOKE ALL ON FUNCTION public.admin_filtrar_auditoria(text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid),
  public.ayuda_buscar_mis_reportes(text,text,integer,timestamptz,uuid),
  public.admin_estadisticas_titular(integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.admin_filtrar_auditoria(text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid),
  public.ayuda_buscar_mis_reportes(text,text,integer,timestamptz,uuid),
  public.admin_estadisticas_titular(integer) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
