BEGIN;

CREATE TABLE admin_privado.ventana_identidad_testing (
  unica boolean PRIMARY KEY DEFAULT true CHECK (unica),
  actor_uid text NOT NULL,
  objetivo_uid text NOT NULL CHECK (objetivo_uid<>actor_uid),
  desde timestamptz NOT NULL,
  hasta timestamptz NOT NULL CHECK (hasta>desde)
);
ALTER TABLE admin_privado.ventana_identidad_testing ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.ventana_identidad_testing FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION admin_privado.identidad_en_ventana_testing(
  p_actor text,p_objetivo text,p_accion text,p_creado_en timestamptz DEFAULT NULL
) RETURNS boolean LANGUAGE sql SET search_path='' AS $$
  SELECT EXISTS (
    SELECT FROM admin_privado.ventana_identidad_testing v
    JOIN admin_privado.configuracion_panel c ON c.unica
    JOIN admin_privado.administradores a ON a.usuario_uid=v.actor_uid
    WHERE c.habilitado AND c.piloto_restringido AND c.ejecutor_identidad AND NOT c.purga_identidad_habilitada
      AND v.actor_uid=p_actor AND v.objetivo_uid=p_objetivo AND p_accion IN ('bloquear','reactivar')
      AND a.estado='activo' AND a.es_titular AND a.rol='AP'
      AND admin_privado.piloto_autorizado(p_actor) AND admin_privado.piloto_autorizado(p_objetivo)
      AND admin_privado.uid_es_estudiante(p_objetivo)
      AND CASE WHEN p_creado_en IS NULL THEN clock_timestamp()<v.hasta
        ELSE p_creado_en>=v.desde AND p_creado_en<v.hasta AND clock_timestamp()<v.hasta+interval '12 minutes' END
  );
$$;

CREATE FUNCTION admin_privado.configurar_ventana_identidad_testing(p_uid text,p_hasta timestamptz,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  titular text;
  actual timestamptz := clock_timestamp();
  anterior admin_privado.ventana_identidad_testing;
BEGIN
  PERFORM 1 FROM admin_privado.configuracion_panel WHERE unica AND piloto_restringido
    AND NOT purga_identidad_habilitada FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Se requiere el piloto restringido con la purga cerrada'; END IF;
  SELECT * INTO anterior FROM admin_privado.ventana_identidad_testing WHERE unica;

  IF p_hasta IS NULL THEN
    IF EXISTS (SELECT FROM admin_privado.operaciones_identidad o WHERE o.objetivo_uid=anterior.objetivo_uid
        AND (o.fase NOT IN ('completada','envio_incierto') OR o.arrendamiento IS NOT NULL))
      OR EXISTS (SELECT FROM admin_privado.acceso_estudiantil e WHERE e.uid=anterior.objetivo_uid
        AND e.estado IN ('bloqueando','bloqueado','reactivando')) THEN
      RAISE EXCEPTION 'Completa la reactivación y la reconciliación antes del cierre';
    END IF;
    PERFORM admin_privado.configurar_ejecutor_identidad(false,p_motivo);
    DELETE FROM admin_privado.ventana_identidad_testing WHERE unica;
    RETURN jsonb_build_object('habilitado',false);
  END IF;

  IF NOT isfinite(p_hasta) OR p_hasta<=actual+interval '5 minutes' OR p_hasta>actual+interval '2 hours'
    OR NOT admin_privado.piloto_autorizado(p_uid) OR NOT admin_privado.uid_es_estudiante(p_uid)
    OR anterior.objetivo_uid IS NOT NULL AND anterior.objetivo_uid<>p_uid
    OR EXISTS (SELECT FROM admin_privado.operaciones_identidad o
      WHERE (o.fase NOT IN ('completada','envio_incierto') OR o.arrendamiento IS NOT NULL)
        AND (anterior.objetivo_uid IS NULL OR o.objetivo_uid<>anterior.objetivo_uid)) THEN
    RAISE EXCEPTION 'Ventana fuera del alcance de la aceptación';
  END IF;
  SELECT a.usuario_uid INTO STRICT titular FROM admin_privado.administradores a
    WHERE a.rol='AP' AND a.es_titular AND a.estado='activo' AND admin_privado.piloto_autorizado(a.usuario_uid)
      AND admin_privado.permiso_uid(a.usuario_uid,'usuarios.bloquear')
      AND admin_privado.permiso_uid(a.usuario_uid,'usuarios.reactivar') FOR SHARE;
  PERFORM admin_privado.configurar_ejecutor_identidad(true,p_motivo);
  INSERT INTO admin_privado.ventana_identidad_testing(actor_uid,objetivo_uid,desde,hasta)
    VALUES (titular,p_uid,actual,p_hasta)
    ON CONFLICT (unica) DO UPDATE SET hasta=EXCLUDED.hasta
      WHERE ventana_identidad_testing.actor_uid=EXCLUDED.actor_uid
        AND ventana_identidad_testing.objetivo_uid=EXCLUDED.objetivo_uid;
  IF NOT FOUND THEN RAISE EXCEPTION 'La extensión debe conservar actor y destinatario'; END IF;
  RETURN jsonb_build_object('habilitado',true,'hasta',p_hasta);
END;
$$;

DO $$
DECLARE
  ddl text;
  ancla text;
BEGIN
  ddl := pg_get_functiondef('public.admin_ejecutar_como_titular(uuid,text,jsonb)'::regprocedure);
  ancla := 'IF p_id IS NULL OR jsonb_typeof(p_datos)';
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado del titular'; END IF;
  EXECUTE replace(ddl,ancla,$a$IF p_accion IN ('administradores.crear','usuarios.bloquear','usuarios.reactivar')
    AND NOT admin_privado.identidad_en_ventana_testing(actor,p_datos->>'uid',split_part(p_accion,'.',2)) THEN
    RAISE EXCEPTION 'Operación fuera de la ventana de identidad Testing' USING ERRCODE='PT503';
  END IF;
  $a$||ancla);

  ddl := pg_get_functiondef('public.admin_preparar_identidad(uuid,text,text,text,text,text)'::regprocedure);
  ancla := 'IF NOT admin_privado.puede_operar_identidad(actor,accion)';
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de preparación de identidad'; END IF;
  EXECUTE replace(ddl,ancla,$a$IF NOT admin_privado.identidad_en_ventana_testing(actor,objetivo,accion,operacion.creado_en) THEN
    RAISE EXCEPTION 'Operación fuera de la ventana de identidad Testing' USING ERRCODE='42501';
  END IF;
  $a$||ancla);

  ddl := pg_get_functiondef('public.admin_identidad_servicio(uuid,text,text,uuid,text)'::regprocedure);
  ancla := 'OR NOT admin_privado.identidad_autorizada_para_continuar(o)';
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado del ejecutor'; END IF;
  EXECUTE replace(ddl,ancla,ancla||$a$
     OR NOT admin_privado.identidad_en_ventana_testing(o.actor_uid,o.objetivo_uid,o.accion,o.creado_en)$a$);

  ddl := pg_get_functiondef('public.admin_reanudar_identidad(text,uuid)'::regprocedure);
  ancla := 'AND admin_privado.identidad_autorizada_para_continuar(trabajo)';
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de la cola'; END IF;
  EXECUTE replace(ddl,ancla,ancla||$a$
      AND admin_privado.identidad_en_ventana_testing(trabajo.actor_uid,trabajo.objetivo_uid,trabajo.accion,trabajo.creado_en)$a$);

  ddl := replace(pg_get_functiondef('public.admin_iniciar_recuperacion_cuenta(uuid,text)'::regprocedure),chr(13),'');
  ancla := $a$SELECT EXISTS (SELECT FROM admin_privado.configuracion_panel
    WHERE unica AND habilitado AND ejecutor_identidad) INTO disponible;$a$;
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de recuperación'; END IF;
  EXECUTE replace(ddl,ancla,'disponible := false;');
END $$;

REVOKE ALL ON FUNCTION admin_privado.identidad_en_ventana_testing(text,text,text,timestamptz),
  admin_privado.configurar_ventana_identidad_testing(text,timestamptz,text)
  FROM PUBLIC,anon,authenticated,service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
