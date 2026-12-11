BEGIN;

CREATE TABLE admin_privado.ayuda_lecturas (
  reporte_id uuid NOT NULL REFERENCES admin_privado.ayuda_reportes(id) ON DELETE CASCADE,
  lector_uid text NOT NULL,
  lado_soporte boolean NOT NULL,
  hasta timestamptz NOT NULL,
  mensaje_id uuid NOT NULL,
  PRIMARY KEY (reporte_id, lector_uid, lado_soporte)
);
ALTER TABLE admin_privado.ayuda_lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.ayuda_lecturas FROM PUBLIC, anon, authenticated;

CREATE FUNCTION admin_privado.ayuda_pendientes_lectura(
  p_reporte uuid, p_actor text, p_soporte boolean
) RETURNS TABLE(cantidad bigint, fecha timestamptz)
LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT count(*), max(m.creado_en)
  FROM admin_privado.ayuda_mensajes m
  LEFT JOIN admin_privado.ayuda_lecturas l ON l.reporte_id=m.reporte_id
    AND l.lector_uid=p_actor AND l.lado_soporte=p_soporte
  WHERE m.reporte_id=p_reporte
    AND m.tipo_autor=CASE WHEN p_soporte THEN 'estudiante' ELSE 'administrador' END
    AND (l.hasta IS NULL OR (m.creado_en,m.id)>(l.hasta,l.mensaje_id));
$$;

CREATE FUNCTION public.ayuda_marcar_conversacion_leida(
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
  SELECT m.creado_en INTO fecha
  FROM admin_privado.ayuda_mensajes m
  JOIN admin_privado.ayuda_reportes r ON r.id=m.reporte_id
  WHERE r.id=p_reporte_id AND m.id=p_mensaje_id
    AND m.tipo_autor=CASE WHEN p_soporte THEN 'estudiante' ELSE 'administrador' END
    AND (p_soporte OR (r.estudiante_uid=actor
         AND admin_privado.ayuda_categoria_visible(r.categoria)));
  IF NOT FOUND THEN RAISE EXCEPTION 'Mensaje no encontrado' USING ERRCODE='P0002'; END IF;
  INSERT INTO admin_privado.ayuda_lecturas AS l
    (reporte_id,lector_uid,lado_soporte,hasta,mensaje_id)
  VALUES (p_reporte_id,actor,p_soporte,fecha,p_mensaje_id)
  ON CONFLICT (reporte_id,lector_uid,lado_soporte) DO UPDATE
    SET hasta=excluded.hasta,mensaje_id=excluded.mensaje_id
    WHERE (l.hasta,l.mensaje_id)<(excluded.hasta,excluded.mensaje_id);
  RETURN jsonb_build_object('exito',true);
END;
$$;

CREATE FUNCTION public.ayuda_avisos_estudiante() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor text := admin_privado.exigir_identidad_soporte();
BEGIN
  RETURN (
    SELECT jsonb_build_object('total',coalesce(sum(a.cantidad),0),
      'avisos',coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.fecha DESC) FILTER (WHERE a.posicion<=50),'[]'))
    FROM (
      SELECT r.id AS reporte_id,r.numero,r.titulo,p.cantidad,p.fecha,
        row_number() OVER (ORDER BY p.fecha DESC,r.id) AS posicion
      FROM admin_privado.ayuda_reportes r
      CROSS JOIN LATERAL admin_privado.ayuda_pendientes_lectura(r.id,actor,false) p
      WHERE r.estudiante_uid=actor AND admin_privado.ayuda_categoria_visible(r.categoria)
        AND p.cantidad>0
    ) a
  );
END;
$$;

DO $lectura$
DECLARE ddl text; contrato regprocedure; ancla text;
BEGIN
  FOREACH contrato IN ARRAY ARRAY[
    'public.ayuda_obtener_mi_reporte(uuid,integer,timestamptz,uuid)'::regprocedure,
    'public.admin_ayuda_obtener_reporte(uuid,integer,timestamptz,uuid,integer,timestamptz,uuid)'::regprocedure
  ] LOOP
    ddl := pg_get_functiondef(contrato);
    ancla := $a$'id', r.id,$a$;
    IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato de detalle inesperado: %',contrato; END IF;
    EXECUTE replace(ddl,ancla,ancla ||
      ' ''mensajes_sin_leer'',(SELECT cantidad FROM admin_privado.ayuda_pendientes_lectura(r.id,' ||
      CASE WHEN contrato='public.admin_ayuda_obtener_reporte(uuid,integer,timestamptz,uuid,integer,timestamptz,uuid)'::regprocedure
        THEN 'admin_privado.firebase_uid_validado(),true' ELSE 'v_uid,false' END || ')),');
  END LOOP;
  FOREACH contrato IN ARRAY ARRAY[
    'public.admin_ayuda_consultar_reportes(text,text,text,text,integer,timestamptz,uuid)'::regprocedure,
    'public.admin_ayuda_buscar_reportes(text,text,text,text,text,integer,timestamptz,uuid)'::regprocedure
  ] LOOP
    ddl := pg_get_functiondef(contrato);
    ancla := 'r.numero, r.confirmacion_solucion,';
    IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato de bandeja inesperado: %',contrato; END IF;
    EXECUTE replace(ddl,ancla,ancla ||
      ' (SELECT cantidad FROM admin_privado.ayuda_pendientes_lectura(r.id,admin_privado.firebase_uid_validado(),true)) AS mensajes_sin_leer,');
  END LOOP;
  ddl := pg_get_functiondef('public.ayuda_buscar_mis_reportes(text,text,integer,timestamptz,uuid)'::regprocedure);
  ancla := 'SELECT c.*, (';
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato de búsqueda estudiantil inesperado'; END IF;
  EXECUTE replace(ddl,ancla,'SELECT c.*, (SELECT cantidad FROM '
    'admin_privado.ayuda_pendientes_lectura(c.id,v_uid,false)) AS mensajes_sin_leer, (');

  ddl := pg_get_functiondef('admin_privado.alertas_ap_titular(text)'::regprocedure);
  ancla := $a$e.creado_en >= statement_timestamp()-interval '7 days'$a$;
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato de alertas inesperado'; END IF;
  ddl := overlay(ddl placing $a$(SELECT cantidad FROM admin_privado.ayuda_pendientes_lectura(c.id,p_actor,true))>0$a$
     FROM strpos(ddl,ancla) FOR length(ancla));
  EXECUTE replace(ddl,$a$('m:'||m.id,'mensaje',m.creado_en,false)$a$,
     $a$('m:'||m.id,'mensaje',m.creado_en,true)$a$);
END $lectura$;

REVOKE ALL ON FUNCTION admin_privado.ayuda_pendientes_lectura(uuid,text,boolean),
  public.ayuda_marcar_conversacion_leida(uuid,uuid,boolean),public.ayuda_avisos_estudiante()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ayuda_marcar_conversacion_leida(uuid,uuid,boolean),
  public.ayuda_avisos_estudiante() TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
