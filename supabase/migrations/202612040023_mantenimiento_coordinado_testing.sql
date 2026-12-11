BEGIN;

CREATE TABLE admin_privado.mantenimiento_coordinado (
  id uuid PRIMARY KEY,
  orden bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  actor_uid text NOT NULL,
  accion text NOT NULL CHECK (accion IN ('mantenimiento.activar','mantenimiento.desactivar')),
  huella text NOT NULL,
  datos jsonb NOT NULL,
  inicio timestamptz NOT NULL,
  fin timestamptz NOT NULL CHECK (fin>inicio),
  fase text NOT NULL CHECK (fase IN ('preparada','retirar','revertir','completada','rechazada'))
);
ALTER TABLE admin_privado.mantenimiento_coordinado ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.mantenimiento_coordinado FROM PUBLIC,anon,authenticated,service_role;

-- Solo Edge, tras verificar el ID token de Firebase Testing. Cada paso vuelve
-- a comprobar la cuenta y usa los RPC existentes para permisos y auditoría.
CREATE FUNCTION public.admin_coordinar_mantenimiento_testing(
  p_actor text,p_id uuid,p_paso text,p_accion text DEFAULT NULL,p_datos jsonb DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  operacion admin_privado.mantenimiento_coordinado;
  cobertura tstzrange;
  desde timestamptz;
  hasta timestamptz;
  huella_datos text;
BEGIN
  -- Conserva el orden de bloqueo de los RPC manuales y del programador.
  SELECT mantenimiento_firestore INTO cobertura FROM admin_privado.configuracion_panel
    WHERE unica AND habilitado AND piloto_restringido FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Piloto cerrado' USING ERRCODE='42501'; END IF;
  PERFORM pg_advisory_xact_lock(20261204,13);
  PERFORM set_config('request.jwt.claim','',true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object(
    'iss','https://securetoken.google.com/educflow-ai-testing','aud','educflow-ai-testing',
    'role','authenticated','sub',p_actor)::text,true);
  IF admin_privado.bloquear_cambio_operativo() IS DISTINCT FROM p_actor OR NOT EXISTS (
    SELECT FROM admin_privado.administradores WHERE usuario_uid=p_actor
      AND rol='AP' AND es_titular AND estado='activo' FOR SHARE
  ) THEN RAISE EXCEPTION 'Solo el AP titular admitido' USING ERRCODE='42501'; END IF;
  PERFORM admin_privado.exigir_permiso('mantenimiento.gestionar');
  PERFORM admin_privado.exigir_permiso('solicitudes.criticas.crear');
  PERFORM admin_privado.exigir_permiso('solicitudes.criticas.resolver');

  IF p_paso='reanudar' THEN
    SELECT * INTO operacion FROM admin_privado.mantenimiento_coordinado
      WHERE actor_uid=p_actor AND fase IN ('preparada','retirar','revertir')
      ORDER BY orden DESC LIMIT 1;
    IF NOT FOUND THEN RETURN jsonb_build_object('fase','completada'); END IF;
  ELSE
    SELECT * INTO operacion FROM admin_privado.mantenimiento_coordinado WHERE id=p_id;
  END IF;

  IF p_paso='preparar' THEN
    IF p_id IS NULL OR coalesce(p_accion,'') NOT IN ('mantenimiento.activar','mantenimiento.desactivar')
      OR jsonb_typeof(p_datos) IS DISTINCT FROM 'object'
      OR coalesce(char_length(btrim(p_datos->>'motivo')),0) NOT BETWEEN 5 AND 2000 THEN
      RAISE EXCEPTION 'Datos de mantenimiento inválidos' USING ERRCODE='22023';
    END IF;
    huella_datos := encode(sha256(convert_to(jsonb_build_array(p_accion,p_datos)::text,'UTF8')),'hex');
    IF operacion.id IS NOT NULL THEN
      IF operacion.huella IS DISTINCT FROM huella_datos OR operacion.actor_uid IS DISTINCT FROM p_actor THEN
        RAISE EXCEPTION 'Identificador de operación en uso' USING ERRCODE='22023';
      END IF;
    ELSE
      IF EXISTS (SELECT FROM admin_privado.mantenimiento_coordinado
          WHERE fase IN ('preparada','retirar','revertir') AND fin>statement_timestamp()) THEN
        RAISE EXCEPTION 'Hay una operación pendiente de sincronizar' USING ERRCODE='22023';
      END IF;
      IF p_accion='mantenimiento.activar' THEN
        desde := coalesce((p_datos->>'inicio')::timestamptz,statement_timestamp());
        hasta := (p_datos->>'fin')::timestamptz;
        IF hasta IS NULL OR NOT isfinite(desde) OR NOT isfinite(hasta)
          OR hasta<=greatest(desde,statement_timestamp())
          OR coalesce(char_length(btrim(p_datos->>'titulo')),0) NOT BETWEEN 1 AND 120
          OR coalesce(char_length(btrim(p_datos->>'mensaje')),0) NOT BETWEEN 5 AND 1000
          OR upper(cobertura)>statement_timestamp()
          OR admin_privado.estado_mantenimiento()->>'mantenimiento_activo'='true'
          OR admin_privado.estado_mantenimiento()->>'programado'='true' THEN
          RAISE EXCEPTION 'Ventana inválida o ya existe mantenimiento' USING ERRCODE='22023';
        END IF;
        INSERT INTO admin_privado.mantenimiento_coordinado(id,actor_uid,accion,huella,datos,inicio,fin,fase)
          VALUES (p_id,p_actor,p_accion,huella_datos,
            p_datos || jsonb_build_object('inicio',desde,'fin',hasta),desde,hasta,'preparada')
          RETURNING * INTO operacion;
      ELSE
        IF cobertura IS NULL OR upper(cobertura)<=statement_timestamp()
          OR NOT EXISTS (SELECT FROM admin_privado.estado_operativo WHERE unica AND mantenimiento_activo
            AND fin>statement_timestamp() AND cobertura @> tstzrange(inicio,fin,'[)')) THEN
          RAISE EXCEPTION 'No hay una ventana coordinada que finalizar' USING ERRCODE='22023';
        END IF;
        INSERT INTO admin_privado.mantenimiento_coordinado(id,actor_uid,accion,huella,datos,inicio,fin,fase)
          VALUES (p_id,p_actor,p_accion,huella_datos,'{}',lower(cobertura),upper(cobertura),'retirar')
          RETURNING * INTO operacion;
        PERFORM public.admin_ejecutar_como_titular(p_id,p_accion,p_datos);
        UPDATE admin_privado.configuracion_panel SET mantenimiento_firestore=NULL WHERE unica;
      END IF;
    END IF;
  ELSIF operacion.id IS NULL OR operacion.actor_uid IS DISTINCT FROM p_actor THEN
    RAISE EXCEPTION 'Operación no disponible' USING ERRCODE='42501';
  ELSIF p_paso IN ('confirmar','revertir') AND operacion.fase='preparada' THEN
    BEGIN
      IF p_paso='revertir' OR operacion.fin<=statement_timestamp() THEN
        RAISE EXCEPTION 'La ventana no se confirmó' USING ERRCODE='22023';
      END IF;
      IF cobertura IS NOT NULL AND upper(cobertura)>statement_timestamp() THEN
        RAISE EXCEPTION 'Ya existe cobertura de otra ventana' USING ERRCODE='22023';
      END IF;
      UPDATE admin_privado.configuracion_panel
        SET mantenimiento_firestore=tstzrange(operacion.inicio,operacion.fin,'[)') WHERE unica;
      PERFORM public.admin_ejecutar_como_titular(p_id,operacion.accion,operacion.datos);
      operacion.fase := 'completada';
    EXCEPTION WHEN insufficient_privilege OR invalid_parameter_value OR no_data_found THEN
      -- Revierte la cobertura junto con la ejecución SQL antes de pedir la
      -- retirada en Firestore. Una respuesta perdida nunca revierte un éxito.
      operacion.fase := 'revertir';
    END;
    UPDATE admin_privado.mantenimiento_coordinado SET fase=operacion.fase,datos='{}' WHERE id=p_id;
  ELSIF p_paso='retirada' AND operacion.fase IN ('retirar','revertir') THEN
    UPDATE admin_privado.mantenimiento_coordinado
      SET fase=CASE operacion.fase WHEN 'retirar' THEN 'completada' ELSE 'rechazada' END
      WHERE id=p_id RETURNING * INTO operacion;
  END IF;

  RETURN jsonb_build_object('id',operacion.id,'orden',operacion.orden::text,'fase',operacion.fase,
    'inicio',((extract(epoch FROM operacion.inicio)*1000000)::bigint)::text,
    'fin',((extract(epoch FROM operacion.fin)*1000000)::bigint)::text);
END;
$$;
REVOKE ALL ON FUNCTION public.admin_coordinar_mantenimiento_testing(text,uuid,text,text,jsonb)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_coordinar_mantenimiento_testing(text,uuid,text,text,jsonb)
  TO service_role;

-- Un cliente anterior no puede finalizar en SQL una ventana coordinada y
-- dejar su cobertura en Firestore. El cierre natural sigue permitido.
CREATE FUNCTION admin_privado.exigir_cierre_mantenimiento_coordinado()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF OLD.mantenimiento_activo AND NOT NEW.mantenimiento_activo AND OLD.fin>statement_timestamp()
    AND EXISTS (SELECT FROM admin_privado.mantenimiento_coordinado m
      JOIN admin_privado.operaciones_directas_titular d ON d.id=m.id
      WHERE m.accion='mantenimiento.activar' AND m.fase='completada'
        AND d.solicitud_id=OLD.solicitud_mantenimiento_id)
    AND NOT EXISTS (SELECT FROM admin_privado.mantenimiento_coordinado m
      WHERE m.accion='mantenimiento.desactivar' AND m.fase='retirar'
        AND m.inicio<=OLD.inicio AND m.fin>=OLD.fin) THEN
    RAISE EXCEPTION 'La ventana requiere un cierre coordinado' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION admin_privado.exigir_cierre_mantenimiento_coordinado()
  FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER verificar_cierre_mantenimiento_coordinado
  BEFORE UPDATE OF mantenimiento_activo ON admin_privado.estado_operativo
  FOR EACH ROW EXECUTE FUNCTION admin_privado.exigir_cierre_mantenimiento_coordinado();

CREATE OR REPLACE FUNCTION public.admin_consultar_mantenimiento()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM admin_privado.exigir_permiso('mantenimiento.gestionar');
  RETURN admin_privado.estado_mantenimiento() || jsonb_build_object('sincronizacion_pendiente',EXISTS (
    SELECT FROM admin_privado.mantenimiento_coordinado
    WHERE actor_uid=admin_privado.firebase_uid_validado() AND fase IN ('preparada','retirar','revertir')
      AND fin>statement_timestamp()));
END;
$$;

NOTIFY pgrst,'reload schema';
COMMIT;
