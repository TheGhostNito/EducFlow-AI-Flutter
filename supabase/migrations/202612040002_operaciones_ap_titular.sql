BEGIN;

ALTER TABLE admin_privado.estado_operativo ADD COLUMN titulo text;
ALTER TABLE admin_privado.ventanas_mantenimiento ADD COLUMN titulo text
  CHECK (char_length(btrim(titulo)) BETWEEN 1 AND 120);

CREATE TABLE admin_privado.operaciones_directas_titular (
  id uuid PRIMARY KEY,
  actor_uid text NOT NULL,
  huella text NOT NULL,
  solicitud_id uuid NOT NULL,
  tipo text NOT NULL CHECK (tipo IN ('alta','critica','operativa')),
  creado_en timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE admin_privado.operaciones_directas_titular ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.operaciones_directas_titular FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.admin_ejecutar_como_titular(
  p_id uuid,p_accion text,p_datos jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  actor text;
  permiso text;
  solicitud uuid;
  tipo text;
  huella text;
  previa admin_privado.operaciones_directas_titular;
  respuesta jsonb;
  motivo text := p_datos->>'motivo';
  titulo_operacion text := nullif(btrim(p_datos->>'titulo'),'');
BEGIN
  actor := admin_privado.bloquear_cambio_operativo();
  IF NOT EXISTS (SELECT FROM admin_privado.administradores
      WHERE usuario_uid=actor AND rol='AP' AND es_titular AND estado='activo' FOR SHARE) THEN
    RAISE EXCEPTION 'Solo el AP titular' USING ERRCODE='42501';
  END IF;
  permiso := CASE p_accion
    WHEN 'administradores.crear' THEN p_accion
    WHEN 'usuarios.bloquear' THEN p_accion
    WHEN 'usuarios.reactivar' THEN p_accion
    WHEN 'notificaciones.masivas' THEN p_accion
    WHEN 'mantenimiento.activar' THEN 'mantenimiento.gestionar'
    WHEN 'mantenimiento.desactivar' THEN 'mantenimiento.gestionar'
  END;
  IF permiso IS NULL THEN RAISE EXCEPTION 'Acción no admitida' USING ERRCODE='42501'; END IF;
  PERFORM admin_privado.exigir_permiso(permiso);
  IF p_accion IN ('administradores.crear','usuarios.bloquear','usuarios.reactivar')
    AND NOT EXISTS (SELECT FROM admin_privado.configuracion_panel WHERE unica AND ejecutor_identidad) THEN
    RAISE EXCEPTION 'Ejecutor de identidad cerrado' USING ERRCODE='PT503';
  END IF;
  IF p_id IS NULL OR jsonb_typeof(p_datos) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Operación inválida' USING ERRCODE='22023';
  END IF;

  huella := encode(sha256(convert_to(jsonb_build_array(p_accion,p_datos)::text,'UTF8')),'hex');
  PERFORM pg_advisory_xact_lock(hashtextextended('educflow:ap-titular:' || p_id::text,0));
  SELECT * INTO previa FROM admin_privado.operaciones_directas_titular WHERE id=p_id;
  IF FOUND THEN
    IF previa.actor_uid IS DISTINCT FROM actor OR previa.huella IS DISTINCT FROM huella THEN
      RAISE EXCEPTION 'Identificador de operación en uso' USING ERRCODE='22023';
    END IF;
    RETURN jsonb_build_object('exito',true,'solicitud_id',previa.solicitud_id,'tipo',previa.tipo);
  END IF;

  tipo := CASE p_accion WHEN 'administradores.crear' THEN 'alta'
    WHEN 'usuarios.bloquear' THEN 'critica' WHEN 'usuarios.reactivar' THEN 'critica'
    ELSE 'operativa' END;
  IF tipo='alta' THEN
    respuesta := public.admin_solicitar_creacion(p_datos->>'nombre',p_datos->>'correo',p_datos->>'rol');
  ELSIF p_accion='usuarios.bloquear' THEN
    respuesta := public.admin_solicitar_suspension(p_datos->>'uid',motivo,p_datos->>'mensaje',p_datos->>'observaciones');
  ELSIF p_accion='mantenimiento.activar' THEN
    IF coalesce(length(titulo_operacion),0) NOT BETWEEN 1 AND 120 THEN
      RAISE EXCEPTION 'Título de mantenimiento obligatorio' USING ERRCODE='22023';
    END IF;
    respuesta := public.admin_solicitar_mantenimiento(p_datos->>'mensaje',
      coalesce((p_datos->>'inicio')::timestamptz,statement_timestamp()),
      (p_datos->>'fin')::timestamptz,motivo);
    UPDATE admin_privado.ventanas_mantenimiento SET titulo=titulo_operacion
      WHERE solicitud_id=(respuesta->>'solicitud_id')::uuid;
  ELSE
    respuesta := public.admin_solicitar_accion_critica(p_accion,motivo,p_datos->>'uid',titulo_operacion,p_datos->>'mensaje');
  END IF;

  solicitud := (respuesta->>'solicitud_id')::uuid;
  IF tipo<>'alta' THEN
    PERFORM public.admin_resolver_solicitud_critica(solicitud,'aprobada',motivo);
  END IF;
  IF tipo='operativa' THEN PERFORM public.admin_ejecutar_solicitud_operativa(solicitud); END IF;
  INSERT INTO admin_privado.operaciones_directas_titular(id,actor_uid,huella,solicitud_id,tipo)
    VALUES (p_id,actor,huella,solicitud,tipo);
  RETURN jsonb_build_object('exito',true,'solicitud_id',solicitud,'tipo',tipo);
END;
$$;

-- Mantiene la ventana y el título bajo la misma transacción de ejecución.
DO $actualizar$
DECLARE ddl text;
BEGIN
  ddl := pg_get_functiondef('admin_privado.aplicar_ventana_mantenimiento()'::regprocedure);
  EXECUTE replace(replace(ddl,'SET descripcion = ventana.descripcion,',
    'SET titulo = ventana.titulo, descripcion = ventana.descripcion,'),
    'SET descripcion = NULL,inicio', 'SET titulo = NULL,descripcion = NULL,inicio');
  ddl := pg_get_functiondef('admin_privado.estado_mantenimiento()'::regprocedure);
  EXECUTE replace(ddl,'''descripcion'',descripcion,','''titulo'',titulo,''descripcion'',descripcion,');
END
$actualizar$;

CREATE OR REPLACE FUNCTION public.admin_consultar_usuarios(p_busqueda text DEFAULT '')
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE consulta text := lower(btrim(coalesce(p_busqueda,'')));
BEGIN
  PERFORM admin_privado.exigir_permiso('usuarios.consultar');
  IF length(consulta)>254 THEN RAISE EXCEPTION 'Búsqueda demasiado extensa' USING ERRCODE='22023'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(to_jsonb(f) ORDER BY f.nombre NULLS LAST,f.uid),'[]'::jsonb)
    FROM (SELECT u.uid,nullif(btrim(u.nombre),'') AS nombre,u.correo_principal,
      coalesce(a.estado,'activo') AS estado,
      coalesce(to_jsonb(u)->>'fecha_creacion',to_jsonb(u)->>'creado_en') AS registrado_en,
      to_jsonb(u)->>'ultima_actividad_en' AS ultima_actividad_en
    FROM public.usuarios u LEFT JOIN admin_privado.acceso_estudiantil a ON a.uid=u.uid
    WHERE admin_privado.uid_es_estudiante(u.uid)
      AND (consulta='' OR strpos(lower(u.nombre),consulta)>0
        OR strpos(lower(u.correo_principal),consulta)>0 OR lower(u.uid)=consulta)
    ORDER BY nullif(btrim(u.nombre),'') NULLS LAST,u.uid LIMIT 30) f);
END;
$$;

CREATE FUNCTION public.admin_inicio_titular() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor text := admin_privado.firebase_uid_validado();
BEGIN
  IF NOT EXISTS (SELECT FROM admin_privado.administradores
      WHERE usuario_uid=actor AND rol='AP' AND es_titular AND estado='activo') THEN
    RAISE EXCEPTION 'Solo el AP titular' USING ERRCODE='42501';
  END IF;
  PERFORM admin_privado.exigir_permiso('estadisticas.consultar');
  RETURN jsonb_build_object(
    'operacion',admin_privado.estado_mantenimiento(),
    'estudiantes',CASE WHEN admin_privado.tiene_permiso('usuarios.consultar') THEN
      (SELECT count(*) FROM public.usuarios u WHERE admin_privado.uid_es_estudiante(u.uid)) END,
    'actividad_reportes',CASE WHEN admin_privado.tiene_permiso('ayuda.gestionar') THEN (
      SELECT jsonb_agg(jsonb_build_object('dia',g.dia,'cantidad',
        (SELECT count(*) FROM admin_privado.ayuda_reportes r WHERE r.creado_en>=g.dia
          AND r.creado_en<g.dia+interval '1 day')) ORDER BY g.dia)
      FROM generate_series(date_trunc('day',statement_timestamp(),'America/Santiago')-interval '6 days',
        date_trunc('day',statement_timestamp(),'America/Santiago'),interval '1 day','America/Santiago') g(dia)
    ) END);
END;
$$;

ALTER TABLE admin_privado.comunicaciones ADD COLUMN vigente_hasta timestamptz,
  ADD COLUMN retirada_en timestamptz,
  ADD CONSTRAINT comunicaciones_vigencia_valida CHECK (vigente_hasta IS NULL OR
    (tipo='mensaje' AND isfinite(vigente_hasta) AND vigente_hasta>creado_en)),
  ADD CONSTRAINT comunicaciones_retiro_valido CHECK (retirada_en IS NULL OR tipo='mensaje');

CREATE FUNCTION public.admin_publicar_mensaje_vigente(p_id uuid,p_titulo text,p_cuerpo text,p_fin timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE respuesta jsonb;
BEGIN
  respuesta := public.admin_publicar_comunicacion(p_id,p_titulo,p_cuerpo);
  IF (respuesta->>'reintento')::boolean THEN
    IF EXISTS (SELECT FROM admin_privado.comunicaciones c WHERE c.id=p_id
      AND c.vigente_hasta IS DISTINCT FROM p_fin) THEN
      RAISE EXCEPTION 'Identificador de mensaje en uso' USING ERRCODE='22023';
    END IF;
  ELSE
    UPDATE admin_privado.comunicaciones SET vigente_hasta=p_fin WHERE id=p_id;
  END IF;
  RETURN respuesta;
END;
$$;

CREATE FUNCTION public.admin_retirar_mensaje(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actor text := admin_privado.bloquear_cambio_operativo();
BEGIN
  PERFORM admin_privado.exigir_permiso('mensajes.publicar');
  IF NOT EXISTS (SELECT FROM admin_privado.comunicaciones
      WHERE id=p_id AND tipo='mensaje' AND autor_uid=actor FOR UPDATE) THEN
    RAISE EXCEPTION 'Mensaje no disponible' USING ERRCODE='P0002';
  END IF;
  UPDATE admin_privado.comunicaciones SET retirada_en=clock_timestamp()
    WHERE id=p_id AND retirada_en IS NULL;
  IF FOUND THEN
    INSERT INTO admin_privado.auditoria_administrativa
      (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
    VALUES (actor,p_id::text,'mensajes.retirar','Retiro de comunicado', '{}'::jsonb,'{"retirado":true}'::jsonb);
  END IF;
  RETURN jsonb_build_object('exito',true);
END;
$$;

DO $comunicaciones$
DECLARE ddl text;
BEGIN
  ddl := pg_get_functiondef('public.admin_consultar_operacion(uuid[])'::regprocedure);
  EXECUTE replace(ddl,'c.id, c.tipo, c.titulo, c.cuerpo, c.creado_en',
    'c.id, c.tipo, c.titulo, c.cuerpo, c.creado_en, c.vigente_hasta, c.retirada_en, c.destinatario_uid');
  ddl := pg_get_functiondef('public.app_consultar_comunicaciones()'::regprocedure);
  EXECUTE replace(ddl,'WHERE c.destinatario_uid IS NULL OR c.destinatario_uid = uid_estudiante',
    'WHERE (c.destinatario_uid IS NULL OR c.destinatario_uid = uid_estudiante)
      AND c.retirada_en IS NULL AND (c.vigente_hasta IS NULL OR c.vigente_hasta>statement_timestamp())');
END
$comunicaciones$;

REVOKE ALL ON FUNCTION public.admin_inicio_titular(),public.admin_ejecutar_como_titular(uuid,text,jsonb),
  public.admin_retirar_mensaje(uuid),public.admin_publicar_mensaje_vigente(uuid,text,text,timestamptz)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.admin_inicio_titular(),public.admin_ejecutar_como_titular(uuid,text,jsonb),
  public.admin_retirar_mensaje(uuid),public.admin_publicar_mensaje_vigente(uuid,text,text,timestamptz) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
