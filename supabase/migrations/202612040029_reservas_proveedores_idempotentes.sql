BEGIN;

-- La reserva y el cargo interno se confirman juntos. Ante una respuesta
-- incierta del proveedor se conserva la huella para evitar un segundo cargo.
CREATE TABLE admin_privado.vision_documentos_reservados (
  proyecto text NOT NULL,
  huella text NOT NULL CHECK (huella ~ '^[0-9a-f]{64}$'),
  reservado_en timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (proyecto,huella)
);
ALTER TABLE admin_privado.vision_documentos_reservados ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.vision_documentos_reservados FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.ocr_reservar_documento_piloto(
  p_proyecto text,p_periodo text,p_uid text,p_units integer,p_monthly_limit integer,p_huella text
) RETURNS TABLE (allowed boolean,reason text,monthly_used integer,monthly_remaining integer,
  daily_used integer,daily_remaining integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF p_proyecto IS NULL OR p_proyecto !~ '^[a-z][a-z0-9-]{4,29}$'
    OR p_huella IS NULL OR p_huella !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Identificación de documento OCR inválida' USING ERRCODE='22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('educflow-vision-piloto:'||p_proyecto,0));
  IF EXISTS (SELECT FROM admin_privado.vision_documentos_reservados
    WHERE proyecto=p_proyecto AND huella=p_huella) THEN
    RETURN QUERY SELECT false,'document_reserved'::text,0,0,0,0;
    RETURN;
  END IF;

  SELECT r.allowed,r.reason,r.monthly_used,r.monthly_remaining,r.daily_used,r.daily_remaining
    INTO STRICT allowed,reason,monthly_used,monthly_remaining,daily_used,daily_remaining
    FROM public.ocr_reservar_piloto(p_proyecto,p_periodo,p_uid,p_units,p_monthly_limit) r;
  IF allowed THEN
    INSERT INTO admin_privado.vision_documentos_reservados(proyecto,huella)
      VALUES (p_proyecto,p_huella);
  END IF;
  RETURN NEXT;
END;
$$;

ALTER TABLE admin_privado.gemini_reservas_piloto ADD COLUMN huella_solicitud text
  CHECK (huella_solicitud ~ '^[0-9a-f]{64}$');

CREATE FUNCTION public.gemini_reservar_solicitud_piloto(p_uid text,p_tokens integer,p_huella text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  reserva uuid;
BEGIN
  IF p_uid IS NULL OR char_length(p_uid) NOT BETWEEN 1 AND 128
    OR p_huella IS NULL OR p_huella !~ '^[0-9a-f]{64}$'
    OR NOT pg_try_advisory_xact_lock(20261204,19) THEN RETURN NULL; END IF;
  IF EXISTS (SELECT FROM admin_privado.gemini_reservas_piloto
    WHERE instante>clock_timestamp()-interval '130 seconds'
      AND sujeto=encode(sha256(convert_to(p_uid,'UTF8')),'hex')
      AND huella_solicitud=p_huella) THEN RETURN NULL; END IF;

  reserva := public.gemini_reservar_piloto(p_uid,p_tokens);
  UPDATE admin_privado.gemini_reservas_piloto SET huella_solicitud=p_huella WHERE id=reserva;
  RETURN reserva;
END;
$$;

REVOKE ALL ON FUNCTION public.ocr_reservar_piloto(text,text,text,integer,integer),
  public.gemini_reservar_piloto(text,integer) FROM PUBLIC,anon,authenticated,service_role;
DO $$ BEGIN
  IF to_regprocedure('public.reserve_ocr_vision_usage(text,integer,integer,integer)') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.reserve_ocr_vision_usage(text,integer,integer,integer)
      FROM PUBLIC,anon,authenticated,service_role;
  END IF;
END $$;
REVOKE ALL ON FUNCTION public.ocr_reservar_documento_piloto(text,text,text,integer,integer,text),
  public.gemini_reservar_solicitud_piloto(text,integer,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ocr_reservar_documento_piloto(text,text,text,integer,integer,text),
  public.gemini_reservar_solicitud_piloto(text,integer,text) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
