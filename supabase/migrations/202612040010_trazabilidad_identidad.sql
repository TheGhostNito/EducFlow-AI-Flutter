BEGIN;

CREATE FUNCTION admin_privado.auditar_intento_identidad(
  p_id uuid, p_actor text, p_uid text, p_accion text, p_resultado text, p_codigo text
) RETURNS void LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('educflow:auditoria-identidad:' || p_id::text,0));
  INSERT INTO admin_privado.auditoria_administrativa
    (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
  SELECT p_actor,p_uid,p_accion,
    CASE p_resultado
      WHEN 'solicitado' THEN 'Intento solicitado por un administrador autorizado'
      WHEN 'bloqueado' THEN 'La operación se detuvo en un control de identidad'
      WHEN 'no_confirmado' THEN 'El resultado de la operación requiere comprobación'
      ELSE 'La operación recibió un error del ejecutor'
    END,
    '{}'::jsonb,jsonb_build_object('operacion',p_id,'resultado',p_resultado,'codigo',p_codigo)
  WHERE NOT EXISTS (
    SELECT FROM admin_privado.auditoria_administrativa a
    WHERE a.actor_uid=p_actor AND a.objetivo_uid=p_uid AND a.accion=p_accion
      AND a.datos_nuevos @> jsonb_build_object('operacion',p_id,'resultado',p_resultado,'codigo',p_codigo)
  );
END;
$$;

-- Un RAISE revierte cualquier registro que se haya escrito en la misma transacción.
DO $directas$
DECLARE
  ddl text := pg_get_functiondef('public.admin_ejecutar_como_titular(uuid,text,jsonb)'::regprocedure);
  ancla constant text := $a$    RAISE EXCEPTION 'Ejecutor de identidad cerrado' USING ERRCODE='PT503';$a$;
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado del ejecutor titular'; END IF;
  EXECUTE replace(ddl,ancla,$a$
    IF p_id IS NOT NULL AND p_accion IN ('usuarios.bloquear','usuarios.reactivar')
       AND (p_datos->>'uid') ~ '^[a-zA-Z0-9_-]{1,128}$'
       AND admin_privado.uid_es_estudiante(p_datos->>'uid') THEN
      PERFORM admin_privado.auditar_intento_identidad(
        p_id,actor,p_datos->>'uid',p_accion,'bloqueado','ejecutor_cerrado_sql');
      RETURN jsonb_build_object('exito',false,'codigo','ejecutor_cerrado');
    END IF;
$a$ || ancla);
END
$directas$;

CREATE FUNCTION public.admin_iniciar_recuperacion_cuenta(p_id uuid,p_uid text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actor text; disponible boolean; pendiente uuid;
BEGIN
  PERFORM admin_privado.exigir_permiso('usuarios.recuperacion');
  actor := admin_privado.firebase_uid_validado();
  IF p_id IS NULL OR p_uid IS NULL OR p_uid !~ '^[a-zA-Z0-9_-]{1,128}$'
     OR NOT admin_privado.puede_operar_identidad(actor,'recuperar')
     OR NOT admin_privado.uid_es_estudiante(p_uid)
     OR EXISTS (SELECT FROM admin_privado.administradores WHERE usuario_uid=p_uid AND es_titular)
     OR EXISTS (SELECT FROM admin_privado.acceso_estudiantil WHERE uid=p_uid AND estado='eliminado') THEN
    RAISE EXCEPTION 'Recuperación fuera de alcance' USING ERRCODE='42501';
  END IF;
  SELECT EXISTS (SELECT FROM admin_privado.configuracion_panel
    WHERE unica AND habilitado AND ejecutor_identidad) INTO disponible;
  SELECT o.id INTO pendiente FROM admin_privado.operaciones_identidad o
    WHERE o.actor_uid=actor AND o.objetivo_uid=p_uid AND o.accion='recuperar'
      AND ((o.fase='envio_incierto' AND NOT EXISTS (
        SELECT FROM admin_privado.auditoria_administrativa a
        WHERE a.objetivo_uid=o.objetivo_uid AND a.accion='identidad.recuperar'
          AND a.datos_nuevos @> jsonb_build_object('operacion',o.id,'codigo','proveedor_rechazo')
      )) OR (o.fase='preparada' AND o.creado_en > statement_timestamp()-interval '15 minutes'))
    ORDER BY o.creado_en DESC LIMIT 1;
  PERFORM admin_privado.auditar_intento_identidad(coalesce(pendiente,p_id),actor,p_uid,'identidad.recuperar',
    CASE WHEN disponible THEN 'solicitado' ELSE 'bloqueado' END,
    CASE WHEN NOT disponible THEN 'ejecutor_cerrado_sql' END);
  RETURN jsonb_build_object('exito',disponible,'id',coalesce(pendiente,p_id),'codigo',
    CASE WHEN NOT disponible THEN 'ejecutor_cerrado' END);
END;
$$;

DO $preparacion$
DECLARE
  ddl text := pg_get_functiondef('public.admin_preparar_identidad(uuid,text,text,text,text,text)'::regprocedure);
  puerta constant text := $a$RAISE EXCEPTION 'Ejecutor de identidad cerrado' USING ERRCODE = '42501';$a$;
  limite constant text := $a$AND creado_en > statement_timestamp() - interval '15 minutes')$a$;
BEGIN
  IF strpos(ddl,puerta)=0 OR strpos(ddl,limite)=0 THEN
    RAISE EXCEPTION 'Contrato inesperado de recuperación de identidad';
  END IF;
  ddl := replace(ddl,puerta,replace(puerta,'42501','PT503'));
  EXECUTE replace(ddl,limite,$a$AND (
           (fase='envio_incierto' AND NOT EXISTS (
             SELECT FROM admin_privado.auditoria_administrativa a
             WHERE a.objetivo_uid=objetivo AND a.accion='identidad.recuperar'
               AND a.datos_nuevos @> jsonb_build_object('operacion',operaciones_identidad.id,'codigo','proveedor_rechazo')
           )) OR creado_en > statement_timestamp() - interval '15 minutes'))$a$);
END
$preparacion$;

CREATE FUNCTION public.admin_registrar_fallo_identidad(
  p_id uuid,p_actor text,p_tipo text,p_uid text,p_codigo text,p_secreto text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE objetivo text; operacion text; fase_actual text; resultado text;
BEGIN
  PERFORM admin_privado.exigir_ejecutor_identidad(p_secreto);
  IF p_tipo='recuperar' THEN
    objetivo := p_uid;
    operacion := 'recuperar';
  ELSIF p_tipo='critica' THEN
    SELECT objetivo_uid,split_part(accion,'.',2)
      INTO objetivo,operacion FROM admin_privado.solicitudes_criticas
      WHERE id=p_id AND estado='aprobada' AND accion IN ('usuarios.bloquear','usuarios.reactivar');
  END IF;
  IF p_id IS NULL OR p_actor IS NULL OR objetivo IS NULL OR operacion IS NULL
     OR NOT admin_privado.puede_operar_identidad(p_actor,operacion)
     OR NOT admin_privado.uid_es_estudiante(objetivo)
     OR p_codigo IS NULL OR p_codigo NOT IN (
       'ejecutor_cerrado','condiciones_no_cumplidas','temporalmente_limitado',
       'recuperacion_no_disponible','identidad_no_encontrada','auth_deshabilitada',
       'bloqueo_inconsistente','reactivacion_inconsistente','marca_firestore_en_conflicto',
       'proveedor_rechazo','envio_incierto','operacion_no_confirmada'
     ) THEN RETURN; END IF;
  SELECT fase INTO fase_actual FROM admin_privado.operaciones_identidad
    WHERE id=p_id AND objetivo_uid=objetivo AND accion=operacion;
  IF fase_actual='completada' THEN RETURN; END IF;
  resultado := CASE
    WHEN p_codigo IN ('ejecutor_cerrado','condiciones_no_cumplidas','temporalmente_limitado') THEN 'bloqueado'
    WHEN p_codigo IN ('envio_incierto','operacion_no_confirmada')
      OR (fase_actual='envio_incierto' AND p_codigo<>'proveedor_rechazo') THEN 'no_confirmado'
    ELSE 'error' END;
  PERFORM admin_privado.auditar_intento_identidad(
    p_id,p_actor,objetivo,'identidad.'||operacion,resultado,p_codigo);
END;
$$;

REVOKE ALL ON FUNCTION admin_privado.auditar_intento_identidad(uuid,text,text,text,text,text),
  public.admin_iniciar_recuperacion_cuenta(uuid,text),
  public.admin_registrar_fallo_identidad(uuid,text,text,text,text,text)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.admin_iniciar_recuperacion_cuenta(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_registrar_fallo_identidad(uuid,text,text,text,text,text) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
