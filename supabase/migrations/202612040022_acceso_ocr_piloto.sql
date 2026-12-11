BEGIN;

CREATE FUNCTION public.ocr_estudiante_piloto_actual()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT cuenta.uid FROM (SELECT public.current_educflow_firebase_uid() AS uid) AS cuenta
  WHERE EXISTS (SELECT FROM admin_privado.configuracion_panel AS c
      WHERE c.unica AND c.piloto_restringido)
    AND admin_privado.piloto_autorizado(cuenta.uid);
$$;

REVOKE ALL ON FUNCTION public.ocr_estudiante_piloto_actual() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ocr_estudiante_piloto_actual() TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
