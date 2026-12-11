BEGIN;

ALTER TABLE admin_privado.configuracion_panel ADD COLUMN mantenimiento_automatico_desde timestamptz;

CREATE FUNCTION admin_privado.estado_programador_mantenimiento()
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE
  desde timestamptz;
  disponible boolean := EXISTS (SELECT FROM pg_extension WHERE extname='pg_cron')
    AND to_regprocedure('cron.schedule(text,text,text)') IS NOT NULL
    AND to_regclass('cron.job') IS NOT NULL;
  worker_configurado boolean := coalesce(current_setting('cron.database_name',true)=current_database()
    AND current_setting('cron.launch_active_jobs',true)='on',false);
  cantidad integer := 0;
  correcto integer := 0;
BEGIN
  SELECT mantenimiento_automatico_desde INTO STRICT desde FROM admin_privado.configuracion_panel WHERE unica;
  IF disponible THEN
    EXECUTE $q$SELECT count(*),count(*) FILTER (WHERE active AND database=current_database()
      AND schedule='* * * * *' AND command='SELECT admin_privado.procesar_mantenimiento_programado()'
      AND username=current_user) FROM cron.job WHERE jobname='educflow-mantenimiento-programado'$q$
      INTO cantidad,correcto;
  END IF;
  RETURN jsonb_build_object('pg_cron_disponible',disponible,'worker_configurado',worker_configurado,
    'trabajos',cantidad,'operativo',worker_configurado AND desde IS NOT NULL AND cantidad=1 AND correcto=1,
    'aprobaciones_desde',desde);
END;
$$;

-- La instalación del esquema no instala un trabajo ni autoriza ventanas. Un
-- trabajo de un despliegue anterior debe retirarse antes de promover el lote.
DO $$ BEGIN
  IF (admin_privado.estado_programador_mantenimiento()->>'trabajos')::int<>0 THEN
    RAISE EXCEPTION 'Retire el trabajo anterior de mantenimiento antes de aplicar esta etapa';
  END IF;
END $$;

CREATE FUNCTION admin_privado.configurar_programador_mantenimiento(p_activo boolean,p_referencia text)
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  estado jsonb;
  antes timestamptz;
  desde timestamptz;
  id_trabajo bigint;
BEGIN
  IF p_activo IS NULL OR coalesce(char_length(btrim(p_referencia)),0) NOT BETWEEN 8 AND 500 THEN
    RAISE EXCEPTION 'Se requiere una decisión y referencia operativa' USING ERRCODE='22023';
  END IF;
  SELECT mantenimiento_automatico_desde INTO STRICT antes FROM admin_privado.configuracion_panel WHERE unica FOR UPDATE;
  PERFORM pg_advisory_xact_lock(20261204,13);
  estado := admin_privado.estado_programador_mantenimiento();
  IF p_activo THEN
    IF estado->>'pg_cron_disponible' IS DISTINCT FROM 'true' THEN
      RAISE EXCEPTION 'pg_cron no está disponible';
    END IF;
    IF estado->>'worker_configurado' IS DISTINCT FROM 'true' THEN
      RAISE EXCEPTION 'pg_cron no tiene un trabajador habilitado para esta base';
    END IF;
    IF estado->>'operativo'='true' THEN RETURN estado; END IF;
    IF (estado->>'trabajos')::int<>0 THEN
      RAISE EXCEPTION 'Revise el trabajo existente antes de autorizar';
    END IF;
    EXECUTE $q$SELECT cron.schedule('educflow-mantenimiento-programado','* * * * *',
      'SELECT admin_privado.procesar_mantenimiento_programado()')$q$ INTO id_trabajo;
    desde := clock_timestamp();
  ELSIF (estado->>'trabajos')::int>0 THEN
    FOR id_trabajo IN EXECUTE $q$SELECT jobid FROM cron.job
      WHERE jobname='educflow-mantenimiento-programado' AND database=current_database()$q$ LOOP
      EXECUTE 'SELECT cron.unschedule($1)' USING id_trabajo;
    END LOOP;
  END IF;
  UPDATE admin_privado.configuracion_panel SET mantenimiento_automatico_desde=desde WHERE unica;
  estado := admin_privado.estado_programador_mantenimiento();
  IF (p_activo AND estado->>'operativo' IS DISTINCT FROM 'true')
    OR (NOT p_activo AND (estado->>'trabajos')::int<>0) THEN
    RAISE EXCEPTION 'No se confirmó la configuración del trabajo';
  END IF;
  INSERT INTO admin_privado.auditoria_administrativa
    (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
  VALUES (session_user,'estado_operativo','mantenimiento.configurar_programador',btrim(p_referencia),
    jsonb_build_object('aprobaciones_desde',antes),jsonb_build_object('aprobaciones_desde',desde));
  RETURN estado;
END;
$$;

DO $instantes$
DECLARE
  contrato regprocedure;
  ddl text;
BEGIN
  FOREACH contrato IN ARRAY ARRAY[
    'admin_privado.expirar_solicitudes_mantenimiento(text)'::regprocedure,
    'admin_privado.finalizar_mantenimiento_vencido()'::regprocedure,
    'admin_privado.aplicar_ventana_mantenimiento()'::regprocedure,
    'public.admin_ejecutar_solicitud_operativa(uuid)'::regprocedure
  ] LOOP
    ddl := pg_get_functiondef(contrato);
    IF strpos(ddl,'statement_timestamp()')=0 THEN RAISE EXCEPTION 'Contrato temporal inesperado: %',contrato; END IF;
    EXECUTE replace(ddl,'statement_timestamp()','clock_timestamp()');
  END LOOP;
END
$instantes$;

CREATE OR REPLACE FUNCTION admin_privado.procesar_mantenimiento_programado()
RETURNS void LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  solicitud admin_privado.solicitudes_criticas;
  ahora timestamptz;
  habilitado boolean;
  desde timestamptz;
BEGIN
  SELECT c.habilitado,c.mantenimiento_automatico_desde INTO STRICT habilitado,desde
    FROM admin_privado.configuracion_panel c WHERE unica FOR SHARE;
  PERFORM pg_advisory_xact_lock(20261204,13);
  PERFORM admin_privado.finalizar_mantenimiento_vencido();
  IF NOT habilitado OR desde IS NULL OR EXISTS (
    SELECT FROM admin_privado.estado_operativo WHERE unica AND mantenimiento_activo
  ) THEN RETURN; END IF;

  PERFORM admin_privado.expirar_solicitudes_mantenimiento('pg_cron');
  ahora := clock_timestamp();
  SELECT s.* INTO solicitud FROM admin_privado.solicitudes_criticas s
  JOIN admin_privado.ventanas_mantenimiento v ON v.solicitud_id=s.id
  JOIN admin_privado.administradores a ON a.usuario_uid=s.resuelto_por_uid
  WHERE s.accion='mantenimiento.activar' AND s.estado='aprobada' AND s.resuelto_en>=desde
    AND s.ejecutado_en IS NULL AND s.vencido_en IS NULL AND v.inicio<=ahora AND v.fin>ahora
    AND a.rol='AP' AND a.es_titular AND a.estado='activo'
    AND admin_privado.permiso_uid(a.usuario_uid,'mantenimiento.gestionar')
  ORDER BY v.inicio,s.id LIMIT 1 FOR UPDATE OF s SKIP LOCKED;
  IF NOT FOUND THEN RETURN; END IF;

  BEGIN
    PERFORM admin_privado.exigir_solicitud_critica_vigente(solicitud);
    PERFORM admin_privado.exigir_permiso_vigente_uid(solicitud.resuelto_por_uid,'mantenimiento.gestionar');
  EXCEPTION WHEN insufficient_privilege THEN
    RETURN;
  END;
  IF NOT EXISTS (SELECT FROM admin_privado.ventanas_mantenimiento v
      WHERE v.solicitud_id=solicitud.id AND v.fin>clock_timestamp()) THEN RETURN; END IF;
  INSERT INTO admin_privado.ejecuciones_operativas(solicitud_id,ejecutado_por,automatica)
    VALUES (solicitud.id,solicitud.resuelto_por_uid,true);
  INSERT INTO admin_privado.auditoria_administrativa
    (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
  VALUES ('pg_cron',solicitud.id::text,'mantenimiento.activar_automatico',solicitud.motivo,
    jsonb_build_object('mantenimiento_activo',false),jsonb_build_object(
      'ejecutada',true,'mantenimiento_activo',true,'autorizado_por',solicitud.resuelto_por_uid));
END;
$$;

DO $visibilidad$
DECLARE
  ddl text := pg_get_functiondef('admin_privado.estado_mantenimiento()'::regprocedure);
  seleccion constant text := 'SELECT v.* FROM admin_privado.ventanas_mantenimiento v';
  aviso constant text := $a$'pendiente_ejecucion',NOT o.registrada AND p.solicitud_id IS NOT NULL,$a$;
BEGIN
  IF strpos(ddl,seleccion)=0 OR strpos(ddl,aviso)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de visibilidad de la ventana';
  END IF;
  ddl := replace(ddl,seleccion,$a$SELECT v.*,(s.resuelto_en>=c.mantenimiento_automatico_desde
      AND admin_privado.estado_programador_mantenimiento()->>'operativo'='true'
      AND admin_privado.permiso_uid(s.solicitado_por_uid,'solicitudes.criticas.crear')) AS puede_activar
    FROM admin_privado.ventanas_mantenimiento v
    CROSS JOIN admin_privado.configuracion_panel c$a$);
  EXECUTE replace(ddl,aviso,aviso||$a$
    'pendiente_automatico',coalesce(p.puede_activar,false),$a$);
END
$visibilidad$;

CREATE OR REPLACE FUNCTION public.app_estado_estudiante()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE estado jsonb;
BEGIN
  PERFORM admin_privado.exigir_estudiante_ayuda();
  estado := coalesce(admin_privado.estado_mantenimiento(),'{"mantenimiento_activo":true}'::jsonb);
  IF estado->>'pendiente_ejecucion'='true' AND estado->>'pendiente_automatico' IS DISTINCT FROM 'true' THEN
    RETURN '{"mantenimiento_activo":false,"programado":false}'::jsonb;
  END IF;
  RETURN estado-'pendiente_ejecucion'-'pendiente_automatico';
END;
$$;

REVOKE ALL ON FUNCTION admin_privado.estado_programador_mantenimiento(),
  admin_privado.configurar_programador_mantenimiento(boolean,text)
  FROM PUBLIC,anon,authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
