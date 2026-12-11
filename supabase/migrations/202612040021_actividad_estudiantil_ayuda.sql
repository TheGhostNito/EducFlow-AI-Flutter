BEGIN;

-- Cada actividad apunta al mensaje que el estudiante puede leer en el chat.
-- Una propuesta usa el mensaje de Soporte que contiene la solución.
CREATE VIEW admin_privado.ayuda_actividad_conversacion AS
SELECT m.reporte_id, m.id, m.creado_en, m.tipo_autor='estudiante' AS lado_soporte,
  CASE
    WHEN m.tipo_autor='sistema' THEN evento.evento
    WHEN m.solicita_respuesta THEN 'solicitud_respuesta'
    WHEN m.tipo_autor='administrador' AND EXISTS (
      SELECT FROM admin_privado.ayuda_eventos propuesta
      WHERE propuesta.reporte_id=m.reporte_id AND propuesta.evento='resolucion'
        AND propuesta.datos_nuevos->>'mensaje_solucion_id'=m.id::text
    ) THEN 'resolucion'
    ELSE 'mensaje'
  END AS tipo
FROM admin_privado.ayuda_mensajes m
LEFT JOIN admin_privado.ayuda_eventos evento
  ON m.tipo_autor='sistema' AND evento.id=m.id AND evento.reporte_id=m.reporte_id
WHERE m.tipo_autor IN ('estudiante','administrador')
  OR (m.tipo_autor='sistema' AND evento.evento IN ('cierre','reapertura','reapertura_rechazada'));

REVOKE ALL ON admin_privado.ayuda_actividad_conversacion FROM PUBLIC, anon, authenticated;

CREATE FUNCTION admin_privado.ayuda_actividad_pendiente(
  p_reporte uuid, p_actor text, p_soporte boolean
) RETURNS TABLE(id uuid, fecha timestamptz, tipo text)
LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT a.id, a.creado_en, a.tipo
  FROM admin_privado.ayuda_actividad_conversacion a
  LEFT JOIN admin_privado.ayuda_lecturas l ON l.reporte_id=a.reporte_id
    AND l.lector_uid=p_actor AND l.lado_soporte=p_soporte
  WHERE a.reporte_id=p_reporte AND a.lado_soporte=p_soporte
    AND (l.hasta IS NULL OR (a.creado_en,a.id)>(l.hasta,l.mensaje_id));
$$;

REVOKE ALL ON FUNCTION admin_privado.ayuda_actividad_pendiente(uuid,text,boolean)
  FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION admin_privado.ayuda_pendientes_lectura(
  p_reporte uuid, p_actor text, p_soporte boolean
) RETURNS TABLE(cantidad bigint, fecha timestamptz)
LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT count(*), max(a.fecha)
  FROM admin_privado.ayuda_actividad_pendiente(p_reporte,p_actor,p_soporte) a;
$$;

CREATE OR REPLACE FUNCTION public.ayuda_marcar_conversacion_leida(
  p_reporte_id uuid, p_mensaje_id uuid, p_soporte boolean DEFAULT false
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  actor text;
  fecha timestamptz;
BEGIN
  IF p_soporte IS NULL THEN RAISE EXCEPTION 'Lado inválido' USING ERRCODE='22023'; END IF;
  IF p_soporte THEN
    PERFORM admin_privado.exigir_permiso('ayuda.gestionar');
    actor := admin_privado.firebase_uid_validado();
  ELSE
    actor := admin_privado.exigir_identidad_soporte();
  END IF;
  SELECT a.creado_en INTO fecha
  FROM admin_privado.ayuda_actividad_conversacion a
  JOIN admin_privado.ayuda_reportes r ON r.id=a.reporte_id
  WHERE r.id=p_reporte_id AND a.id=p_mensaje_id AND a.lado_soporte=p_soporte
    AND (p_soporte OR (r.estudiante_uid=actor
         AND admin_privado.ayuda_categoria_visible(r.categoria)));
  IF NOT FOUND THEN RAISE EXCEPTION 'Actividad no encontrada' USING ERRCODE='P0002'; END IF;
  INSERT INTO admin_privado.ayuda_lecturas AS l
    (reporte_id,lector_uid,lado_soporte,hasta,mensaje_id)
  VALUES (p_reporte_id,actor,p_soporte,fecha,p_mensaje_id)
  ON CONFLICT (reporte_id,lector_uid,lado_soporte) DO UPDATE
    SET hasta=excluded.hasta,mensaje_id=excluded.mensaje_id
    WHERE (l.hasta,l.mensaje_id)<(excluded.hasta,excluded.mensaje_id);
  RETURN jsonb_build_object('exito',true);
END;
$$;

CREATE OR REPLACE FUNCTION public.ayuda_avisos_estudiante() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor text := admin_privado.exigir_identidad_soporte();
BEGIN
  RETURN (
    SELECT jsonb_build_object('total',coalesce(sum(a.cantidad),0),
      'avisos',coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.fecha DESC,a.reporte_id)
        FILTER (WHERE a.posicion<=50),'[]'))
    FROM (
      SELECT r.id AS reporte_id,r.numero,r.titulo,p.cantidad,p.fecha,p.tipo,
        row_number() OVER (ORDER BY p.fecha DESC,r.id) AS posicion
      FROM admin_privado.ayuda_reportes r
      CROSS JOIN LATERAL (
        SELECT a.fecha,a.tipo,count(*) OVER () AS cantidad
        FROM admin_privado.ayuda_actividad_pendiente(r.id,actor,false) a
        ORDER BY a.fecha DESC,a.id DESC LIMIT 1
      ) p
      WHERE r.estudiante_uid=actor AND admin_privado.ayuda_categoria_visible(r.categoria)
    ) a
  );
END;
$$;

DO $lectura$
DECLARE
  ddl text := pg_get_functiondef('public.ayuda_obtener_mi_reporte(uuid,integer,timestamptz,uuid)'::regprocedure);
  ancla constant text := '''mensajes_sin_leer'',';
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato de lectura estudiantil inesperado'; END IF;
  EXECUTE replace(ddl,ancla,
    '''ultimo_aviso_ayuda_id'',(SELECT a.id FROM admin_privado.ayuda_actividad_pendiente(r.id,v_uid,false) a'
    ' ORDER BY a.fecha DESC,a.id DESC LIMIT 1), ' || ancla);
END $lectura$;

COMMIT;
