BEGIN;

-- Estado temporal por lado. El servicio sólo devuelve si el otro lado escribe.
CREATE UNLOGGED TABLE admin_privado.ayuda_escritura (
  reporte_id uuid REFERENCES admin_privado.ayuda_reportes(id) ON DELETE CASCADE,
  lado_soporte boolean NOT NULL,
  vence_en timestamptz NOT NULL,
  PRIMARY KEY (reporte_id,lado_soporte)
);
ALTER TABLE admin_privado.ayuda_escritura ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.ayuda_escritura FROM PUBLIC,anon,authenticated;

CREATE FUNCTION public.ayuda_estado_escritura(
  p_reporte_id uuid, p_soporte boolean DEFAULT false, p_escribiendo boolean DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  actor text;
  caso admin_privado.ayuda_reportes;
BEGIN
  IF p_soporte IS NULL THEN RAISE EXCEPTION 'Lado inválido' USING ERRCODE='22023'; END IF;
  IF p_soporte THEN
    PERFORM admin_privado.exigir_permiso('ayuda.gestionar');
    actor := admin_privado.firebase_uid_validado();
  ELSE
    actor := admin_privado.exigir_identidad_soporte();
  END IF;
  SELECT * INTO caso FROM admin_privado.ayuda_reportes r
  WHERE r.id=p_reporte_id AND (p_soporte OR (r.estudiante_uid=actor
    AND admin_privado.ayuda_categoria_visible(r.categoria)));
  IF NOT FOUND THEN RAISE EXCEPTION 'Reporte no encontrado' USING ERRCODE='P0002'; END IF;
  IF caso.estado='cerrado' OR (p_soporte AND caso.asignado_a_uid IS DISTINCT FROM actor) THEN
    RETURN jsonb_build_object('interlocutor',false);
  END IF;
  IF p_escribiendo AND (NOT p_soporte OR caso.estado<>'abierto') THEN
    INSERT INTO admin_privado.ayuda_escritura VALUES (caso.id,p_soporte,clock_timestamp()+interval '7 seconds')
    ON CONFLICT (reporte_id,lado_soporte) DO UPDATE SET vence_en=excluded.vence_en;
  ELSIF p_escribiendo IS FALSE THEN
    DELETE FROM admin_privado.ayuda_escritura WHERE reporte_id=caso.id AND lado_soporte=p_soporte;
  END IF;
  RETURN jsonb_build_object('interlocutor',EXISTS (
    SELECT FROM admin_privado.ayuda_escritura
    WHERE reporte_id=caso.id AND lado_soporte<>p_soporte AND vence_en>clock_timestamp()));
END;
$$;

REVOKE ALL ON FUNCTION public.ayuda_estado_escritura(uuid,boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ayuda_estado_escritura(uuid,boolean,boolean) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
