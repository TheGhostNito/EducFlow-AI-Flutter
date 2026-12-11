BEGIN;

ALTER TABLE admin_privado.auditoria_administrativa ADD COLUMN rol_en_evento text;
ALTER TABLE admin_privado.solicitudes_criticas ADD COLUMN rol_solicitante text;

CREATE FUNCTION admin_privado.registrar_rol_administrativo()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF TG_TABLE_NAME='auditoria_administrativa' THEN
    SELECT a.rol INTO NEW.rol_en_evento FROM admin_privado.administradores a
    WHERE a.usuario_uid=NEW.actor_uid;
  ELSE
    SELECT a.rol INTO NEW.rol_solicitante FROM admin_privado.administradores a
    WHERE a.usuario_uid=NEW.solicitado_por_uid;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER auditoria_rol_en_evento BEFORE INSERT ON admin_privado.auditoria_administrativa
FOR EACH ROW EXECUTE FUNCTION admin_privado.registrar_rol_administrativo();
CREATE TRIGGER solicitud_critica_rol BEFORE INSERT ON admin_privado.solicitudes_criticas
FOR EACH ROW EXECUTE FUNCTION admin_privado.registrar_rol_administrativo();

CREATE INDEX auditoria_identidad_operacion ON admin_privado.auditoria_administrativa
  ((datos_nuevos->>'operacion')) WHERE accion LIKE 'identidad.%';

-- El ejecutor conserva sus fases. Capturamos el estado de partida que ya leyó
-- en la preparación y que antes quedaba sólo en memoria.
DO $preparar$
DECLARE
  ddl text := pg_get_functiondef('public.admin_preparar_identidad(uuid,text,text,text,text,text)'::regprocedure);
  ancla constant text := $a$jsonb_build_object('operacion',p_id,'accion',accion)$a$;
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado de preparación de identidad'; END IF;
  EXECUTE replace(ddl,ancla,$a$jsonb_build_object('operacion',p_id,'accion',accion,
    'estado_administrativo_anterior',CASE WHEN accion IN ('bloquear','reactivar')
      THEN coalesce(estado_objetivo,'activo') END)$a$);
END
$preparar$;

-- El alta permanece cerrada de forma independiente del ejecutor de estudiantes.
CREATE OR REPLACE FUNCTION public.admin_solicitar_creacion(p_nombre text,p_correo text,p_rol text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM admin_privado.exigir_permiso('administradores.crear');
  RAISE EXCEPTION 'Alta administrativa cerrada' USING ERRCODE='PT503';
END;
$$;

CREATE OR REPLACE FUNCTION admin_privado.puede_operar_identidad(p_actor text,p_accion text)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT p_accion IN ('recuperar','bloquear','reactivar','eliminar')
    AND admin_privado.permiso_uid(p_actor,CASE p_accion WHEN 'recuperar' THEN 'usuarios.recuperacion'
      ELSE 'usuarios.'||p_accion END)
    AND (p_accion='recuperar' OR admin_privado.permiso_uid(p_actor,'solicitudes.criticas.resolver'));
$$;

ALTER TABLE admin_privado.suspensiones_estudiantiles ADD COLUMN reactivacion_id uuid
  REFERENCES admin_privado.operaciones_identidad(id);

-- Para registros anteriores se exige una única ejecución compatible con el
-- mismo UID, responsable e intervalo. Una asociación ambigua queda vacía.
UPDATE admin_privado.suspensiones_estudiantiles s
SET reactivacion_id=(
  SELECT CASE WHEN count(*)=1 THEN (array_agg(o.id))[1] END
  FROM admin_privado.operaciones_identidad o
  JOIN admin_privado.ejecuciones_operativas e ON e.solicitud_id=o.id
  WHERE o.accion='reactivar' AND o.fase='completada' AND o.objetivo_uid=s.uid
    AND e.ejecutado_por=s.reactivado_por_uid
    AND e.ejecutado_en BETWEEN s.suspendido_en AND s.reactivado_en
)
WHERE s.reactivado_en IS NOT NULL;

DO $historial$
DECLARE
  ddl text := pg_get_functiondef('admin_privado.registrar_fin_suspension()'::regprocedure);
  ancla text := 'reactivado_por_uid=NEW.actor_uid';
BEGIN
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado del fin de suspensión'; END IF;
  EXECUTE replace(ddl,ancla,ancla||',reactivacion_id=NEW.id');
  ddl := pg_get_functiondef('public.admin_historial_suspension(text)'::regprocedure);
  ancla := 'r.nombre AS reactivado_por,';
  IF strpos(ddl,ancla)=0 THEN RAISE EXCEPTION 'Contrato inesperado del historial de suspensión'; END IF;
  EXECUTE replace(ddl,ancla,ancla||$a$
    coalesce(
      (SELECT p.motivo FROM admin_privado.suspension_solicitudes p WHERE p.solicitud_id=s.id),
      (SELECT h.datos_anteriores->>'motivo' FROM admin_privado.auditoria_administrativa h
        WHERE h.objetivo_uid=s.uid AND h.accion='identidad.suspension_editar'
          AND h.datos_nuevos->>'suspension_id'=s.id::text
        ORDER BY h.creado_en,h.id LIMIT 1), s.motivo) AS motivo_original,
    (SELECT p.motivo FROM admin_privado.solicitudes_criticas p WHERE p.id=s.reactivacion_id)
      AS motivo_reactivacion,
    (SELECT h.rol_en_evento FROM admin_privado.auditoria_administrativa h
      WHERE h.accion LIKE 'identidad.%' AND h.accion='identidad.bloquear'
        AND h.datos_nuevos->>'operacion'=s.id::text AND h.datos_nuevos->>'fase'='completada'
      ORDER BY h.creado_en,h.id LIMIT 1) AS rol_suspension,
    (SELECT h.rol_en_evento FROM admin_privado.auditoria_administrativa h
      WHERE h.accion LIKE 'identidad.%' AND h.accion='identidad.reactivar'
        AND h.datos_nuevos->>'operacion'=s.reactivacion_id::text AND h.datos_nuevos->>'fase'='completada'
      ORDER BY h.creado_en,h.id LIMIT 1) AS rol_reactivacion,
    a.rol AS rol_actual_suspension,r.rol AS rol_actual_reactivacion,$a$);
END
$historial$;

CREATE FUNCTION admin_privado.contexto_auditoria_operativa(p_fila jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT CASE WHEN p_fila->>'accion' IN ('identidad.bloquear','identidad.reactivar')
      AND p_fila->'datos_nuevos'->>'fase'='completada' THEN jsonb_strip_nulls(jsonb_build_object(
    'motivo_original',coalesce((SELECT s.motivo FROM admin_privado.suspension_solicitudes s
      WHERE s.solicitud_id=solicitud.id),solicitud.motivo),
    'estado_administrativo_anterior', CASE WHEN solicitud.accion='usuarios.reactivar' THEN 'bloqueado'
      ELSE (SELECT h.datos_nuevos->>'estado_administrativo_anterior'
        FROM admin_privado.auditoria_administrativa h
        WHERE h.accion LIKE 'identidad.%' AND h.accion='identidad.preparar'
          AND h.datos_nuevos->>'operacion'=solicitud.id::text
        ORDER BY h.creado_en,h.id LIMIT 1) END,
    'estado_administrativo_nuevo',CASE solicitud.accion WHEN 'usuarios.bloquear' THEN 'bloqueado'
      WHEN 'usuarios.reactivar' THEN 'reactivado' END
  )) WHEN p_fila->>'accion' IN ('solicitud_informacion_respondida','solicitud_informacion_rechazada')
    THEN jsonb_strip_nulls(jsonb_build_object('motivo_original',informativa.motivo,
      'respuesta_registrada',informativa.respuesta))
  WHEN p_fila->>'accion' IN ('solicitud_critica_aprobada','solicitud_critica_rechazada',
      'mantenimiento.activar','mantenimiento.desactivar','notificaciones.masivas')
    THEN jsonb_strip_nulls(jsonb_build_object('motivo_original',solicitud.motivo))
  ELSE '{}'::jsonb END
  FROM (VALUES (1)) base(n)
  LEFT JOIN admin_privado.solicitudes_criticas solicitud
    ON solicitud.id::text=coalesce(p_fila->'datos_nuevos'->>'operacion',
      p_fila->'datos_nuevos'->>'solicitud_id',p_fila->>'objetivo_uid')
  LEFT JOIN admin_privado.solicitudes_informacion informativa
    ON informativa.id::text=p_fila->'datos_nuevos'->>'solicitud_id';
$$;

CREATE FUNCTION admin_privado.datos_auditoria_visibles(p_datos jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT CASE jsonb_typeof(p_datos)
    WHEN 'object' THEN (SELECT coalesce(jsonb_object_agg(c.clave,admin_privado.datos_auditoria_visibles(c.valor)),'{}')
      FROM jsonb_each(p_datos) c(clave,valor) WHERE c.clave !~*
      'password|contrase|secret|clave_privada|private.?key|^token$|(auth|access|refresh|id|debug).?token|token.?(auth|access|refresh|id|debug)|authorization|oob|(recovery|reset).?(url|link)|enlace|api.?key')
    WHEN 'array' THEN (SELECT coalesce(jsonb_agg(admin_privado.datos_auditoria_visibles(c.valor) ORDER BY c.orden),'[]')
      FROM jsonb_array_elements(p_datos) WITH ORDINALITY c(valor,orden))
    ELSE p_datos END;
$$;

DO $consultas$
DECLARE
  ddl text;
  contrato regprocedure;
  ancla constant text := $a$(to_jsonb(p)-'transaccion') ||$a$;
  resultado constant text := $a$WHEN a.datos_nuevos->'exito'='true' OR a.datos_nuevos->'ejecutado'='true'$a$;
BEGIN
  FOREACH contrato IN ARRAY ARRAY[
    'public.admin_filtrar_auditoria(text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid)'::regprocedure,
    'public.admin_buscar_auditoria(text,text,text,text,timestamptz,timestamptz,integer,timestamptz,uuid)'::regprocedure
  ] LOOP
    ddl := pg_get_functiondef(contrato);
    IF strpos(ddl,ancla)=0 OR strpos(ddl,resultado)=0 THEN
      RAISE EXCEPTION 'Contrato inesperado de auditoría: %',contrato;
    END IF;
    ddl := replace(ddl,resultado,$a$
      WHEN a.accion IN ('solicitud_critica_creada','solicitud_informacion_creada') THEN 'solicitado'
      WHEN a.accion IN ('cambiar_rol','bloquear','reactivar','revocar','administradores.permiso') THEN 'confirmado'
      $a$||resultado||$a$ OR a.datos_nuevos->'ejecutada'='true'$a$);
    EXECUTE replace(ddl,ancla,$a$
      (to_jsonb(p)-'transaccion'-'datos_anteriores'-'datos_nuevos') ||
      jsonb_build_object('datos_anteriores',admin_privado.datos_auditoria_visibles(p.datos_anteriores),
        'datos_nuevos',admin_privado.datos_auditoria_visibles(p.datos_nuevos)) ||
      admin_privado.contexto_auditoria_operativa(to_jsonb(p)) ||$a$);
  END LOOP;
END
$consultas$;

REVOKE ALL ON FUNCTION admin_privado.registrar_rol_administrativo(),
  admin_privado.contexto_auditoria_operativa(jsonb),admin_privado.datos_auditoria_visibles(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
