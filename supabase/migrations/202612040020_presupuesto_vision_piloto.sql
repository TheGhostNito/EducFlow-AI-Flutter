BEGIN;

CREATE TABLE admin_privado.vision_reservas_piloto (
  proyecto text NOT NULL,
  dia date NOT NULL,
  uid text NOT NULL,
  unidades integer NOT NULL CHECK (unidades BETWEEN 1 AND 10),
  PRIMARY KEY (proyecto,dia,uid)
);
ALTER TABLE admin_privado.vision_reservas_piloto ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.vision_reservas_piloto FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.ocr_reservar_piloto(
  p_proyecto text,p_periodo text,p_uid text,p_units integer,p_monthly_limit integer
) RETURNS TABLE (allowed boolean,reason text,monthly_used integer,monthly_remaining integer,
  daily_used integer,daily_remaining integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  dia_actual date;
  mes_actual date;
BEGIN
  IF p_proyecto IS NULL OR p_proyecto !~ '^[a-z][a-z0-9-]{4,29}$'
    OR p_uid IS NULL OR char_length(p_uid) NOT BETWEEN 1 AND 128
    OR p_units IS NULL OR p_units NOT BETWEEN 1 AND 5
    OR p_monthly_limit IS NULL OR p_monthly_limit NOT BETWEEN 1 AND 800 THEN
    RAISE EXCEPTION 'Configuración de presupuesto OCR inválida' USING ERRCODE='22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('educflow-vision-piloto:'||p_proyecto,0));
  dia_actual := (clock_timestamp() AT TIME ZONE 'America/Los_Angeles')::date;
  mes_actual := date_trunc('month',dia_actual::timestamp)::date;
  IF to_char(mes_actual,'YYYY-MM') IS DISTINCT FROM p_periodo OR
    admin_privado.estado_mantenimiento()->>'mantenimiento_activo' IS DISTINCT FROM 'false' OR
    NOT EXISTS (SELECT FROM admin_privado.configuracion_panel WHERE unica AND piloto_restringido) OR
    NOT admin_privado.piloto_autorizado(p_uid) THEN
    RAISE EXCEPTION 'Presupuesto o admisión OCR sin verificar' USING ERRCODE='42501';
  END IF;

  SELECT coalesce(sum(unidades),0),coalesce(sum(unidades) FILTER (WHERE dia=dia_actual AND uid=p_uid),0)
    INTO monthly_used,daily_used FROM admin_privado.vision_reservas_piloto
    WHERE proyecto=p_proyecto AND dia>=mes_actual AND dia<=dia_actual;
  reason := CASE WHEN daily_used+p_units>10 THEN 'daily_limit'
    WHEN monthly_used+p_units>p_monthly_limit THEN 'monthly_limit' END;
  allowed := reason IS NULL;
  IF allowed THEN
    INSERT INTO admin_privado.vision_reservas_piloto AS uso VALUES (p_proyecto,dia_actual,p_uid,p_units)
      ON CONFLICT (proyecto,dia,uid) DO UPDATE SET unidades=uso.unidades+EXCLUDED.unidades;
    monthly_used := monthly_used+p_units;
    daily_used := daily_used+p_units;
  END IF;
  monthly_remaining := greatest(p_monthly_limit-monthly_used,0);
  daily_remaining := 10-daily_used;
  RETURN NEXT;
END;
$$;
REVOKE ALL ON FUNCTION public.ocr_reservar_piloto(text,text,text,integer,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ocr_reservar_piloto(text,text,text,integer,integer) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
