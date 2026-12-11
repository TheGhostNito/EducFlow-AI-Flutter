BEGIN;

-- El coordinador es invocable solo por service_role. Sincroniza ambas
-- variables que consulta auth.jwt() con el mismo actor verificado por Edge.
DO $$
DECLARE
  ddl text := pg_get_functiondef('public.admin_coordinar_mantenimiento_testing(text,uuid,text,text,jsonb)'::regprocedure);
  reinicio constant text := $a$PERFORM set_config('request.jwt.claim','',true);$a$;
  fin_claims constant text := $a$'role','authenticated','sub',p_actor)::text,true);$a$;
  sincronizar constant text := $a$  PERFORM set_config('request.jwt.claim',current_setting('request.jwt.claims'),true);$a$;
BEGIN
  IF strpos(ddl,reinicio)=0 OR strpos(ddl,fin_claims)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado del coordinador de Testing';
  END IF;
  EXECUTE replace(replace(ddl,reinicio,''),fin_claims,fin_claims||chr(10)||sincronizar);
END $$;

NOTIFY pgrst,'reload schema';
COMMIT;
