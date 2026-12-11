BEGIN;

-- Cambiar permisos, rol o estado toma un bloqueo de escritura sobre la misma
-- fila. La comprobación efectiva se hace en una sentencia posterior al bloqueo.
CREATE FUNCTION admin_privado.exigir_permiso_vigente_uid(p_uid text,p_permiso text)
RETURNS void LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  PERFORM 1 FROM admin_privado.administradores WHERE usuario_uid=p_uid FOR SHARE;
  IF NOT FOUND OR NOT admin_privado.permiso_uid(p_uid,p_permiso) THEN
    RAISE EXCEPTION 'La cuenta ya no tiene el permiso requerido' USING ERRCODE='42501';
  END IF;
END;
$$;

CREATE FUNCTION admin_privado.exigir_solicitud_critica_vigente(p_solicitud admin_privado.solicitudes_criticas)
RETURNS void LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  PERFORM usuario_uid FROM admin_privado.administradores
    WHERE usuario_uid IN (p_solicitud.solicitado_por_uid,p_solicitud.resuelto_por_uid)
    ORDER BY usuario_uid FOR SHARE;
  IF p_solicitud.estado IS DISTINCT FROM 'aprobada'
    OR NOT admin_privado.permiso_uid(p_solicitud.solicitado_por_uid,'solicitudes.criticas.crear')
    OR NOT admin_privado.permiso_uid(p_solicitud.resuelto_por_uid,'solicitudes.criticas.resolver') THEN
    RAISE EXCEPTION 'La solicitud perdió su autorización' USING ERRCODE='42501';
  END IF;
END;
$$;

DO $solicitudes$
DECLARE
  ddl text;
  desde integer;
  hasta integer;
BEGIN
  ddl := replace(pg_get_functiondef('public.admin_resolver_solicitud_critica(uuid,text,text)'::regprocedure),chr(13),'');
  desde := strpos(ddl,'-- Verificar que conserve el permiso de solicitud');
  hasta := strpos(ddl,'-- Verificar nuevamente el usuario afectado');
  IF desde=0 OR hasta<=desde THEN RAISE EXCEPTION 'Contrato inesperado de aprobación crítica'; END IF;
  EXECUTE overlay(ddl placing $a$PERFORM admin_privado.exigir_permiso_vigente_uid(
    v_anterior.solicitado_por_uid,'solicitudes.criticas.crear');

        $a$ FROM desde FOR hasta-desde);

  ddl := replace(pg_get_functiondef('public.admin_resolver_solicitud_informacion(uuid,text,text)'::regprocedure),chr(13),'');
  desde := strpos(ddl,$a$IF p_decision = 'respondida' THEN$a$);
  hasta := strpos(ddl,'-- 11.');
  IF desde=0 OR hasta<=desde THEN RAISE EXCEPTION 'Contrato inesperado de respuesta informativa'; END IF;
  EXECUTE overlay(ddl placing $a$IF p_decision = 'respondida' THEN
        PERFORM admin_privado.exigir_permiso_vigente_uid(v_anterior.solicitado_por_uid,
          'solicitudes.informacion.crear');
        PERFORM admin_privado.exigir_permiso_vigente_uid(v_anterior.solicitado_por_uid,
          'solicitudes.propias.consultar');
    END IF;

    $a$ FROM desde FOR hasta-desde);

  ddl := replace(pg_get_functiondef('public.admin_ejecutar_solicitud_operativa(uuid)'::regprocedure),chr(13),'');
  IF strpos(ddl,$a$IF permiso = 'mantenimiento.gestionar' THEN$a$)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de ejecución operativa';
  END IF;
  EXECUTE replace(ddl,$a$IF permiso = 'mantenimiento.gestionar' THEN$a$,$a$
    PERFORM admin_privado.exigir_solicitud_critica_vigente(solicitud);
    IF permiso = 'mantenimiento.gestionar' THEN$a$);
END
$solicitudes$;

-- Los episodios históricos redundantes quedan vinculados al siguiente episodio.
-- Una consolidación preserva su texto y fechas sin atribuirle una reactivación.
ALTER TABLE admin_privado.suspensiones_estudiantiles ADD COLUMN sustituida_por uuid
  REFERENCES admin_privado.suspensiones_estudiantiles(id);

WITH episodios AS (
  SELECT id,lead(id) OVER (PARTITION BY uid ORDER BY suspendido_en,id) AS siguiente
  FROM admin_privado.suspensiones_estudiantiles
)
UPDATE admin_privado.suspensiones_estudiantiles s SET sustituida_por=e.siguiente
FROM episodios e WHERE e.id=s.id AND e.siguiente IS NOT NULL AND s.reactivado_en IS NULL;

CREATE UNIQUE INDEX suspensiones_un_episodio_abierto ON admin_privado.suspensiones_estudiantiles(uid)
  WHERE reactivado_en IS NULL AND sustituida_por IS NULL;

CREATE FUNCTION admin_privado.transicion_estudiantil_valida(p_uid text,p_accion text)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT CASE p_accion WHEN 'usuarios.bloquear' THEN
      coalesce((SELECT estado FROM admin_privado.acceso_estudiantil WHERE uid=p_uid),'activo')
        IN ('activo','reactivado') AND NOT EXISTS (
          SELECT FROM admin_privado.suspensiones_estudiantiles
          WHERE uid=p_uid AND reactivado_en IS NULL AND sustituida_por IS NULL)
    WHEN 'usuarios.reactivar' THEN
      coalesce((SELECT estado FROM admin_privado.acceso_estudiantil WHERE uid=p_uid)='bloqueado',false)
    ELSE true END;
$$;

-- Cierra solicitudes históricas incompatibles preservando la decisión, su
-- motivo y su auditoría. Las operaciones preparadas siguen por reconciliación.
DO $vencimiento$
DECLARE nombre name;
BEGIN
  SELECT conname INTO STRICT nombre FROM pg_constraint
    WHERE conrelid='admin_privado.solicitudes_criticas'::regclass AND contype='c'
      AND pg_get_constraintdef(oid) LIKE 'CHECK%vencido_en IS NULL%mantenimiento.activar%';
  EXECUTE format('ALTER TABLE admin_privado.solicitudes_criticas DROP CONSTRAINT %I',nombre);
END
$vencimiento$;
ALTER TABLE admin_privado.solicitudes_criticas ADD CONSTRAINT solicitud_cierre_sin_ejecucion
  CHECK (vencido_en IS NULL OR (accion IN ('mantenimiento.activar','usuarios.bloquear','usuarios.reactivar')
    AND ejecutado_en IS NULL));
DROP INDEX admin_privado.solicitud_usuario_abierta_unica;
WITH cerradas AS (
  UPDATE admin_privado.solicitudes_criticas s SET vencido_en=clock_timestamp()
    WHERE s.accion IN ('usuarios.bloquear','usuarios.reactivar') AND s.estado IN ('pendiente','aprobada')
      AND s.ejecutado_en IS NULL AND s.vencido_en IS NULL
      AND NOT EXISTS (SELECT FROM admin_privado.operaciones_identidad o WHERE o.id=s.id)
      AND NOT admin_privado.transicion_estudiantil_valida(s.objetivo_uid,s.accion)
  RETURNING s.id,s.objetivo_uid,s.estado,s.vencido_en
)
INSERT INTO admin_privado.auditoria_administrativa
  (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
SELECT 'sistema',objetivo_uid,'solicitud_critica_transicion_vencida',
  'El estado actual del estudiante ya no admite la transición',
  jsonb_build_object('estado',estado),jsonb_build_object('solicitud_id',id,'vencido_en',vencido_en)
FROM cerradas;
CREATE UNIQUE INDEX solicitud_usuario_abierta_unica ON admin_privado.solicitudes_criticas(objetivo_uid)
  WHERE objetivo_uid IS NOT NULL AND estado IN ('pendiente','aprobada')
    AND ejecutado_en IS NULL AND vencido_en IS NULL;

CREATE FUNCTION admin_privado.proteger_solicitud_de_transicion()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF NEW.accion IN ('usuarios.bloquear','usuarios.reactivar') AND NEW.estado IN ('pendiente','aprobada')
    AND (TG_OP='INSERT' OR OLD.estado IS DISTINCT FROM NEW.estado) THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('educflow:identidad:uid:'||NEW.objetivo_uid,0));
    IF NEW.vencido_en IS NOT NULL
      OR NOT admin_privado.transicion_estudiantil_valida(NEW.objetivo_uid,NEW.accion) THEN
      RAISE EXCEPTION 'La cuenta no admite esta acción' USING ERRCODE='22023';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER proteger_solicitud_de_transicion BEFORE INSERT OR UPDATE OF estado
  ON admin_privado.solicitudes_criticas FOR EACH ROW EXECUTE FUNCTION admin_privado.proteger_solicitud_de_transicion();

ALTER TABLE admin_privado.operaciones_identidad ADD COLUMN autorizada_para_reconciliar boolean NOT NULL DEFAULT false;

DO $preparacion$
DECLARE
  ddl text := pg_get_functiondef('public.admin_preparar_identidad(uuid,text,text,text,text,text)'::regprocedure);
  estado constant text := $a$IF estado_objetivo = 'eliminado'$a$;
  ambito constant text := $a$IF objetivo IS NULL OR objetivo !~$a$;
  insercion constant text := $a$INSERT INTO admin_privado.operaciones_identidad(id,actor_uid,objetivo_uid,accion,correo,nombre,rol)
  VALUES (p_id,actor,objetivo,accion,alta.correo,alta.nombre,alta.rol);$a$;
BEGIN
  ddl := replace(ddl,chr(13),'');
  IF strpos(ddl,$a$WHERE id = p_id AND estado = 'aprobada' FOR UPDATE;$a$)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de solicitud de identidad';
  END IF;
  ddl := replace(ddl,$a$WHERE id = p_id AND estado = 'aprobada' FOR UPDATE;$a$,
    $a$WHERE id = p_id AND estado = 'aprobada' AND vencido_en IS NULL FOR UPDATE;$a$);
  IF strpos(ddl,estado)=0 OR strpos(ddl,ambito)=0 OR strpos(ddl,insercion)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de preparación de identidad';
  END IF;
  ddl := replace(ddl,ambito,$a$IF p_tipo='critica' THEN
    PERFORM admin_privado.exigir_solicitud_critica_vigente(solicitud);
  END IF;
  $a$||ambito);
  ddl := replace(ddl,estado,estado||$a$
       OR (accion='bloquear' AND coalesce(estado_objetivo,'activo') NOT IN ('activo','reactivado'))
       OR (accion='bloquear' AND EXISTS (SELECT FROM admin_privado.suspensiones_estudiantiles s
           WHERE s.uid=objetivo AND s.reactivado_en IS NULL AND s.sustituida_por IS NULL))$a$);
  EXECUTE replace(ddl,insercion,$a$INSERT INTO admin_privado.operaciones_identidad
    (id,actor_uid,objetivo_uid,accion,correo,nombre,rol,autorizada_para_reconciliar)
  VALUES (p_id,actor,objetivo,accion,alta.correo,alta.nombre,alta.rol,accion IN ('bloquear','reactivar'));$a$);
END
$preparacion$;

-- Una decisión ya persistida puede completar sus barreras, exclusivamente para
-- su solicitud y UID originales. Para operaciones anteriores a esta migración
-- se exige evidencia de una barrera ya modificada. No abarca correo, alta o purga.
CREATE FUNCTION admin_privado.reconciliacion_identidad_autorizada(o admin_privado.operaciones_identidad)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT o.accion IN ('bloquear','reactivar') AND o.fase<>'completada'
    AND (o.autorizada_para_reconciliar OR o.accion='bloquear'
      OR o.fase IN ('reactivacion_sellada','barreras_listas'))
    AND admin_privado.uid_es_estudiante(o.objetivo_uid)
    AND EXISTS (SELECT FROM admin_privado.solicitudes_criticas s
      JOIN admin_privado.acceso_estudiantil e ON e.uid=s.objetivo_uid
      WHERE s.id=o.id AND s.estado='aprobada' AND s.objetivo_uid=o.objetivo_uid
        AND s.accion='usuarios.'||o.accion
        AND CASE WHEN o.accion='bloquear' THEN e.estado='bloqueando'
          WHEN o.fase='preparada' THEN e.estado='bloqueado'
          ELSE e.estado IN ('reactivando','reactivado') AND e.reactivacion=o.id END);
$$;

CREATE FUNCTION admin_privado.identidad_autorizada_para_continuar(o admin_privado.operaciones_identidad)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT admin_privado.reconciliacion_identidad_autorizada(o)
    OR (admin_privado.puede_operar_identidad(o.actor_uid,o.accion)
      AND (o.accion<>'reactivar' OR o.fase<>'preparada' OR EXISTS (
        SELECT FROM admin_privado.solicitudes_criticas s WHERE s.id=o.id AND s.estado='aprobada'
          AND admin_privado.permiso_uid(s.solicitado_por_uid,'solicitudes.criticas.crear')
          AND admin_privado.permiso_uid(s.resuelto_por_uid,'solicitudes.criticas.resolver'))));
$$;

DO $reconciliacion$
DECLARE
  ddl text;
  permiso constant text := 'OR NOT admin_privado.puede_operar_identidad(p_actor,o.accion)';
  cola constant text := 'AND admin_privado.puede_operar_identidad(actor_uid, accion)';
  liberar constant text := 'IF o.arrendamiento IS NOT NULL OR o.fase IN';
  cierre constant text := 's.reactivado_en IS NULL';
  arrendamiento constant text := 'IF o.arrendamiento IS DISTINCT FROM p_lease THEN';
BEGIN
  ddl := pg_get_functiondef('public.admin_identidad_servicio(uuid,text,text,uuid,text)'::regprocedure);
  IF strpos(ddl,permiso)=0 OR strpos(ddl,liberar)=0 OR strpos(ddl,arrendamiento)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado del ejecutor';
  END IF;
  ddl := replace(ddl,permiso,'OR NOT admin_privado.identidad_autorizada_para_continuar(o)');
  ddl := replace(ddl,arrendamiento,$a$IF o.arrendamiento IS DISTINCT FROM p_lease
        OR o.inicio_arrendamiento<=clock_timestamp()-interval '10 minutes' THEN$a$);
  EXECUTE replace(ddl,liberar,$a$IF NOT admin_privado.puede_operar_identidad(p_actor,o.accion)
      AND admin_privado.reconciliacion_identidad_autorizada(o) THEN
      INSERT INTO admin_privado.auditoria_administrativa
        (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
      VALUES ('sistema',o.objetivo_uid,'identidad.reconciliar','Continuación de una decisión de identidad registrada',
        jsonb_build_object('fase',o.fase),jsonb_build_object('operacion',o.id,'autorizado_por',o.actor_uid));
    END IF;
    $a$||liberar);
  ddl := pg_get_functiondef('public.admin_reanudar_identidad(text,uuid)'::regprocedure);
  IF strpos(ddl,cola)=0 THEN RAISE EXCEPTION 'Contrato inesperado de la cola'; END IF;
  ddl := replace(ddl,'SELECT * INTO o FROM admin_privado.operaciones_identidad',
    'SELECT trabajo.* INTO o FROM admin_privado.operaciones_identidad trabajo');
  EXECUTE replace(ddl,cola,'AND admin_privado.identidad_autorizada_para_continuar(trabajo)');
  ddl := pg_get_functiondef('admin_privado.registrar_fin_suspension()'::regprocedure);
  IF strpos(ddl,cierre)=0 THEN RAISE EXCEPTION 'Contrato inesperado de reactivación'; END IF;
  EXECUTE replace(ddl,cierre,cierre||' AND s.sustituida_por IS NULL');
  ddl := pg_get_functiondef('public.admin_historial_suspension(text)'::regprocedure);
  IF strpos(ddl,'SELECT s.id,s.suspendido_en,')=0 THEN RAISE EXCEPTION 'Contrato inesperado del historial'; END IF;
  EXECUTE replace(ddl,'SELECT s.id,s.suspendido_en,','SELECT s.id,s.suspendido_en,s.sustituida_por,');
END
$reconciliacion$;

REVOKE ALL ON FUNCTION admin_privado.exigir_permiso_vigente_uid(text,text),
  admin_privado.exigir_solicitud_critica_vigente(admin_privado.solicitudes_criticas),
  admin_privado.transicion_estudiantil_valida(text,text),admin_privado.proteger_solicitud_de_transicion(),
  admin_privado.identidad_autorizada_para_continuar(admin_privado.operaciones_identidad),
  admin_privado.reconciliacion_identidad_autorizada(admin_privado.operaciones_identidad)
  FROM PUBLIC,anon,authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
