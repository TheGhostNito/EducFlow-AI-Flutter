BEGIN;

CREATE TABLE admin_privado.gemini_reservas_piloto (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sujeto text NOT NULL,
  instante timestamptz NOT NULL,
  dia_pacifico date NOT NULL,
  tokens integer NOT NULL CHECK (tokens IN (6000,16000)),
  liberada boolean NOT NULL DEFAULT false
);
CREATE INDEX gemini_reservas_piloto_dia ON admin_privado.gemini_reservas_piloto(dia_pacifico);
CREATE INDEX gemini_reservas_piloto_instante ON admin_privado.gemini_reservas_piloto(instante);
ALTER TABLE admin_privado.gemini_reservas_piloto ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.gemini_reservas_piloto FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.gemini_reservar_piloto(p_uid text,p_tokens integer)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  ahora timestamptz;
  dia date;
  huella text;
  reserva uuid;
BEGIN
  IF p_uid IS NULL OR char_length(p_uid) NOT BETWEEN 1 AND 128
    OR p_tokens IS NULL OR p_tokens NOT IN (6000,16000)
    OR NOT pg_try_advisory_xact_lock(20261204,19) THEN RETURN NULL; END IF;
  ahora := clock_timestamp();
  dia := (ahora AT TIME ZONE 'America/Los_Angeles')::date;
  IF admin_privado.estado_mantenimiento()->>'mantenimiento_activo' IS DISTINCT FROM 'false'
    OR NOT EXISTS (SELECT FROM admin_privado.configuracion_panel c
      WHERE c.unica AND c.piloto_restringido AND c.gemini_directo_cerrado)
    OR NOT admin_privado.piloto_autorizado(p_uid) THEN RETURN NULL; END IF;
  huella := encode(sha256(convert_to(p_uid,'UTF8')),'hex');

  DELETE FROM admin_privado.gemini_reservas_piloto WHERE dia_pacifico<dia-1;

  IF EXISTS (SELECT FROM admin_privado.gemini_reservas_piloto
    WHERE dia_pacifico=dia
    HAVING count(*)>=450 OR count(*) FILTER (WHERE sujeto=huella)>=150) THEN RETURN NULL; END IF;

  IF EXISTS (SELECT FROM admin_privado.gemini_reservas_piloto
    WHERE instante>ahora-interval '60 seconds'
    HAVING count(*)>=12 OR count(*) FILTER (WHERE sujeto=huella)>=4
      OR coalesce(sum(tokens),0)+p_tokens>200000
      OR coalesce(sum(tokens) FILTER (WHERE sujeto=huella),0)+p_tokens>64000)
    THEN RETURN NULL; END IF;

  IF EXISTS (SELECT FROM admin_privado.gemini_reservas_piloto
    WHERE NOT liberada AND instante>ahora-interval '130 seconds'
    HAVING count(*)>=2 OR count(*) FILTER (WHERE sujeto=huella)>=1) THEN RETURN NULL; END IF;

  INSERT INTO admin_privado.gemini_reservas_piloto(sujeto,instante,dia_pacifico,tokens)
    VALUES (huella,ahora,dia,p_tokens) RETURNING id INTO reserva;
  RETURN reserva;
END;
$$;

CREATE FUNCTION public.gemini_liberar_piloto(p_reserva uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  UPDATE admin_privado.gemini_reservas_piloto SET liberada=true WHERE id=p_reserva;
$$;

REVOKE ALL ON FUNCTION public.gemini_reservar(text) FROM service_role;
REVOKE ALL ON FUNCTION public.gemini_reservar_piloto(text,integer),public.gemini_liberar_piloto(uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gemini_reservar_piloto(text,integer),public.gemini_liberar_piloto(uuid)
  TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
