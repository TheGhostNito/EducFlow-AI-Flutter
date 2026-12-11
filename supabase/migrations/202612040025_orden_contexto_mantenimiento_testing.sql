BEGIN;

-- El primer acceso a PostgreSQL debe ver ya el contexto del titular. En
-- Testing, inicializar la variable singular al final rechazaba service_role.
DO $$
DECLARE
  ddl text := pg_get_functiondef('public.admin_coordinar_mantenimiento_testing(text,uuid,text,text,jsonb)'::regprocedure);
  asignacion_tardia constant text := $a$  PERFORM set_config('request.jwt.claim',current_setting('request.jwt.claims'),true);$a$;
  inicio constant text := E'BEGIN\n  -- Conserva';
  contexto constant text := $c$
  PERFORM set_config('request.jwt.claim',jsonb_build_object('iss','https://securetoken.google.com/eduflow-ai-testing',
    'aud','eduflow-ai-testing','role','authenticated','sub',p_actor)::text,true);
$c$;
BEGIN
  ddl := replace(ddl,chr(13)||chr(10),chr(10));
  IF strpos(ddl,asignacion_tardia)=0 OR strpos(ddl,inicio)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de contexto de Mantenimiento Testing';
  END IF;
  EXECUTE replace(replace(ddl,asignacion_tardia,''),inicio,E'BEGIN\n'||contexto||E'\n  -- Conserva');
END $$;

NOTIFY pgrst,'reload schema';
COMMIT;
