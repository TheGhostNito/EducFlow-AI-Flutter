BEGIN;

-- Ambas variables de la sesión deben declarar el identificador Firebase
-- real de Testing. auth.jwt() puede leer cualquiera de las dos.
DO $$
DECLARE
  ddl text := pg_get_functiondef('public.admin_coordinar_mantenimiento_testing(text,uuid,text,text,jsonb)'::regprocedure);
BEGIN
  IF strpos(ddl,'educflow-ai-testing')=0 OR strpos(ddl,'eduflow-ai-testing')=0 THEN
    RAISE EXCEPTION 'Contrato inesperado del emisor de Mantenimiento Testing';
  END IF;
  EXECUTE replace(ddl,'educflow-ai-testing','eduflow-ai-testing');
END $$;

NOTIFY pgrst,'reload schema';
COMMIT;
