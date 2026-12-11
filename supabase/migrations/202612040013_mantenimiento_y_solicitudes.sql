BEGIN;

ALTER TABLE admin_privado.estado_operativo ADD COLUMN solicitud_mantenimiento_id uuid
  REFERENCES admin_privado.solicitudes_criticas(id);
ALTER TABLE admin_privado.ejecuciones_operativas ADD COLUMN automatica boolean NOT NULL DEFAULT false;

UPDATE admin_privado.estado_operativo o SET solicitud_mantenimiento_id=(
  SELECT CASE WHEN count(*)=1 THEN (array_agg(v.solicitud_id))[1] END
  FROM admin_privado.ventanas_mantenimiento v
  JOIN admin_privado.ejecuciones_operativas e ON e.solicitud_id=v.solicitud_id
  WHERE v.inicio=o.inicio AND v.fin=o.fin
)
WHERE o.mantenimiento_activo;

CREATE OR REPLACE FUNCTION admin_privado.aplicar_ventana_mantenimiento()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  accion_actual text;
  ventana admin_privado.ventanas_mantenimiento;
BEGIN
  UPDATE admin_privado.solicitudes_criticas SET ejecutado_en=NEW.ejecutado_en
    WHERE id=NEW.solicitud_id AND estado='aprobada' RETURNING accion INTO STRICT accion_actual;
  IF accion_actual='mantenimiento.activar' THEN
    SELECT * INTO ventana FROM admin_privado.ventanas_mantenimiento WHERE solicitud_id=NEW.solicitud_id;
    IF NOT FOUND OR ventana.fin<=statement_timestamp() THEN
      RAISE EXCEPTION 'La ventana de mantenimiento ya venció' USING ERRCODE='22023';
    END IF;
    UPDATE admin_privado.estado_operativo SET mantenimiento_activo=true,
      solicitud_mantenimiento_id=NEW.solicitud_id,titulo=ventana.titulo,
      descripcion=ventana.descripcion,inicio=ventana.inicio,fin=ventana.fin WHERE unica;
  ELSIF accion_actual='mantenimiento.desactivar' THEN
    UPDATE admin_privado.estado_operativo SET mantenimiento_activo=false,
      solicitud_mantenimiento_id=NULL,titulo=NULL,descripcion=NULL,inicio=NULL,fin=NULL WHERE unica;
  END IF;
  RETURN NEW;
END;
$$;

-- La misma cerradura protege el cambio manual y la tarea programada. El
-- registro de ejecución tiene una clave única por solicitud y aplica su ventana.
DO $manual$
DECLARE
  ddl text := pg_get_functiondef('public.admin_ejecutar_solicitud_operativa(uuid)'::regprocedure);
  ancla constant text := $a$PERFORM admin_privado.exigir_permiso('solicitudes.criticas.resolver');$a$;
  ancla_estado constant text := 'UPDATE admin_privado.estado_operativo SET mantenimiento_activo = activar WHERE unica;';
BEGIN
  IF strpos(ddl,ancla)=0 OR strpos(ddl,ancla_estado)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de ejecución operativa';
  END IF;
  ddl := replace(ddl,ancla,ancla||' PERFORM pg_advisory_xact_lock(20261204, 13);');
  EXECUTE replace(ddl,ancla_estado,$a$IF activar AND activo_anterior AND EXISTS (
      SELECT FROM admin_privado.estado_operativo WHERE unica AND (fin IS NULL OR fin>statement_timestamp())
    ) THEN RAISE EXCEPTION 'Ya existe una ventana de mantenimiento' USING ERRCODE='22023'; END IF;
    IF activo_anterior AND EXISTS (SELECT FROM admin_privado.estado_operativo
      WHERE unica AND fin<=statement_timestamp()) THEN
      PERFORM admin_privado.finalizar_mantenimiento_vencido();
      activo_anterior := false;
    END IF;$a$);
  ddl := pg_get_functiondef('public.admin_ejecutar_como_titular(uuid,text,jsonb)'::regprocedure);
  IF strpos(ddl,'IF tipo=''alta'' THEN')=0 THEN RAISE EXCEPTION 'Contrato inesperado del titular'; END IF;
  EXECUTE replace(ddl,'IF tipo=''alta'' THEN',$a$
  IF p_accion IN ('mantenimiento.activar','mantenimiento.desactivar') THEN
    PERFORM pg_advisory_xact_lock(20261204,13);
  END IF;
  IF tipo='alta' THEN$a$);
END
$manual$;

CREATE FUNCTION admin_privado.finalizar_mantenimiento_vencido()
RETURNS boolean LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  operativo admin_privado.estado_operativo;
BEGIN
  SELECT * INTO STRICT operativo FROM admin_privado.estado_operativo WHERE unica FOR UPDATE;
  IF operativo.mantenimiento_activo AND operativo.fin<=statement_timestamp() THEN
    UPDATE admin_privado.estado_operativo SET mantenimiento_activo=false,
      solicitud_mantenimiento_id=NULL,titulo=NULL,descripcion=NULL,inicio=NULL,fin=NULL WHERE unica;
    INSERT INTO admin_privado.auditoria_administrativa
      (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
    VALUES ('pg_cron',coalesce(operativo.solicitud_mantenimiento_id::text,'estado_operativo'),
      'mantenimiento.finalizar_automatico','Fin de la ventana autorizada',
      jsonb_build_object('mantenimiento_activo',true,'inicio',operativo.inicio,'fin',operativo.fin),
      jsonb_build_object('mantenimiento_activo',false,'ejecutada',true));
    RETURN true;
  END IF;
  RETURN false;
END;
$$;

CREATE FUNCTION admin_privado.procesar_mantenimiento_programado()
RETURNS void LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  solicitud admin_privado.solicitudes_criticas;
  ahora timestamptz := statement_timestamp();
  habilitado boolean;
BEGIN
  SELECT c.habilitado INTO STRICT habilitado FROM admin_privado.configuracion_panel c WHERE unica FOR SHARE;
  PERFORM pg_advisory_xact_lock(20261204,13);
  PERFORM admin_privado.finalizar_mantenimiento_vencido();
  IF NOT habilitado OR EXISTS (SELECT FROM admin_privado.estado_operativo WHERE unica AND mantenimiento_activo) THEN
    RETURN;
  END IF;

  PERFORM admin_privado.expirar_solicitudes_mantenimiento('pg_cron');
  SELECT s.* INTO solicitud FROM admin_privado.solicitudes_criticas s
  JOIN admin_privado.ventanas_mantenimiento v ON v.solicitud_id=s.id
  JOIN admin_privado.administradores a ON a.usuario_uid=s.resuelto_por_uid
  WHERE s.accion='mantenimiento.activar' AND s.estado='aprobada'
    AND s.ejecutado_en IS NULL AND s.vencido_en IS NULL AND v.inicio<=ahora AND v.fin>ahora
    AND a.rol='AP' AND a.es_titular AND a.estado='activo'
    AND admin_privado.permiso_uid(a.usuario_uid,'mantenimiento.gestionar')
    AND admin_privado.permiso_uid(a.usuario_uid,'solicitudes.criticas.resolver')
  ORDER BY v.inicio,s.id LIMIT 1 FOR UPDATE OF s SKIP LOCKED FOR SHARE OF a SKIP LOCKED;
  IF NOT FOUND THEN RETURN; END IF;
  INSERT INTO admin_privado.ejecuciones_operativas(solicitud_id,ejecutado_por,automatica)
    VALUES (solicitud.id,solicitud.resuelto_por_uid,true);
  INSERT INTO admin_privado.auditoria_administrativa
    (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
  VALUES ('pg_cron',solicitud.id::text,'mantenimiento.activar_automatico',solicitud.motivo,
    jsonb_build_object('mantenimiento_activo',false),jsonb_build_object(
      'ejecutada',true,'mantenimiento_activo',true,'autorizado_por',solicitud.resuelto_por_uid));
END;
$$;

CREATE OR REPLACE FUNCTION admin_privado.estado_mantenimiento()
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  WITH vigente AS (
    SELECT *,mantenimiento_activo AND (fin IS NULL OR fin>statement_timestamp()) AS registrada
    FROM admin_privado.estado_operativo WHERE unica
  ), pendiente AS (
    SELECT v.* FROM admin_privado.ventanas_mantenimiento v
    JOIN admin_privado.solicitudes_criticas s ON s.id=v.solicitud_id
    JOIN admin_privado.administradores a ON a.usuario_uid=s.resuelto_por_uid
    WHERE admin_privado.panel_habilitado() AND s.accion='mantenimiento.activar' AND s.estado='aprobada'
      AND s.ejecutado_en IS NULL AND s.vencido_en IS NULL AND v.fin>statement_timestamp()
      AND a.es_titular AND a.rol='AP' AND a.estado='activo'
      AND admin_privado.permiso_uid(a.usuario_uid,'mantenimiento.gestionar')
      AND admin_privado.permiso_uid(a.usuario_uid,'solicitudes.criticas.resolver')
    ORDER BY v.inicio,s.id LIMIT 1
  ) SELECT jsonb_build_object(
    'mantenimiento_activo',o.registrada AND (o.inicio IS NULL OR o.inicio<=statement_timestamp()),
    'programado',(o.registrada AND o.inicio>statement_timestamp()) OR (NOT o.registrada AND p.solicitud_id IS NOT NULL),
    'pendiente_ejecucion',NOT o.registrada AND p.solicitud_id IS NOT NULL,
    'titulo',CASE WHEN o.registrada THEN o.titulo ELSE p.titulo END,
    'descripcion',CASE WHEN o.registrada THEN o.descripcion ELSE p.descripcion END,
    'inicio',CASE WHEN o.registrada THEN o.inicio ELSE p.inicio END,
    'fin',CASE WHEN o.registrada THEN o.fin ELSE p.fin END)
  FROM vigente o LEFT JOIN pendiente p ON NOT o.registrada;
$$;

DO $solicitudes$
DECLARE
  ddl text := replace(pg_get_functiondef('public.admin_consultar_solicitudes_criticas(text,integer,timestamptz,uuid)'::regprocedure),chr(13)||chr(10),chr(10));
  ancla constant text := 'AS solicitante_rol_actual,';
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de solicitudes críticas'; END IF;
  EXECUTE replace(ddl,ancla,ancla||$a$
    s.rol_solicitante,s.ejecutado_en,s.vencido_en,
    (SELECT jsonb_build_object('titulo',v.titulo,'mensaje',v.descripcion,'inicio',v.inicio,'fin',v.fin)
      FROM admin_privado.ventanas_mantenimiento v WHERE v.solicitud_id=s.id) AS ventana,
    (SELECT jsonb_build_object('uid',e.ejecutado_por,'nombre',a.nombre,'automatica',e.automatica)
      FROM admin_privado.ejecuciones_operativas e
      JOIN admin_privado.administradores a ON a.usuario_uid=e.ejecutado_por
      WHERE e.solicitud_id=s.id) AS ejecucion,$a$);
END
$solicitudes$;

CREATE FUNCTION admin_privado.verificar_parametros_aprobacion()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF NOT EXISTS (SELECT FROM admin_privado.suspension_solicitudes p WHERE p.solicitud_id=NEW.id) THEN
    RAISE EXCEPTION 'Faltan el motivo y el mensaje de suspensión' USING ERRCODE='22023';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER aprobar_suspension_con_parametros BEFORE UPDATE OF estado ON admin_privado.solicitudes_criticas
FOR EACH ROW WHEN (NEW.accion='usuarios.bloquear' AND OLD.estado='pendiente' AND NEW.estado='aprobada')
EXECUTE FUNCTION admin_privado.verificar_parametros_aprobacion();

DO $resumen$
DECLARE
  ddl text := pg_get_functiondef('public.admin_ayuda_resumen_operativo()'::regprocedure);
  ancla constant text := $a$'asignados_a_mi',$a$;
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado del resumen'; END IF;
  EXECUTE replace(ddl,ancla,$a$'asignados',count(*) FILTER (WHERE asignado_a_uid IS NOT NULL
      AND estado IN ('abierto','en_revision','esperando_respuesta')),'asignados_a_mi',$a$);
END
$resumen$;

DO $inicio$
DECLARE
  ddl text := pg_get_functiondef('public.admin_inicio_titular()'::regprocedure);
  ancla constant text := $a$'alertas',admin_privado.alertas_ap_titular(actor),$a$;
  filtro constant text := $a$WHERE s.estado='pendiente' AND s.solicitado_por_uid<>p_actor$a$;
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de Inicio'; END IF;
  EXECUTE replace(ddl,ancla,ancla||$a$
    'resumen_operativo', CASE WHEN admin_privado.tiene_permiso('ayuda.gestionar')
      THEN public.admin_ayuda_resumen_operativo() END,$a$);
  ddl := pg_get_functiondef('admin_privado.alertas_ap_titular(text)'::regprocedure);
  IF strpos(ddl,filtro)=0 THEN RAISE EXCEPTION 'Contrato inesperado de alertas'; END IF;
  ddl := overlay(ddl placing $a$WHERE s.vencido_en IS NULL AND (
      (s.estado='pendiente' AND s.solicitado_por_uid<>p_actor) OR
      (s.estado='aprobada' AND s.ejecutado_en IS NULL AND s.accion<>'usuarios.eliminar')
    ) AND NOT EXISTS (SELECT FROM admin_privado.ventanas_mantenimiento v
      WHERE v.solicitud_id=s.id AND v.fin<=statement_timestamp())$a$
    FROM strpos(ddl,filtro) FOR length(filtro));
  EXECUTE replace(ddl,$a$SELECT 's:'||s.id,'solicitud_critica',s.accion,s.creado_en,true,NULL,s.id$a$,$a$
    SELECT (CASE WHEN s.estado='aprobada' THEN 'e:' ELSE 's:' END)||s.id,
      CASE WHEN s.estado='aprobada' THEN 'solicitud_por_ejecutar' ELSE 'solicitud_critica' END,
      s.accion,coalesce(s.resuelto_en,s.creado_en),true,NULL,s.id$a$);
END
$inicio$;

REVOKE ALL ON FUNCTION admin_privado.procesar_mantenimiento_programado(),
  admin_privado.finalizar_mantenimiento_vencido(),admin_privado.verificar_parametros_aprobacion()
  FROM PUBLIC,anon,authenticated,service_role;

-- La instalación del trabajo se autoriza por separado después de aplicar 015.

NOTIFY pgrst,'reload schema';
COMMIT;
