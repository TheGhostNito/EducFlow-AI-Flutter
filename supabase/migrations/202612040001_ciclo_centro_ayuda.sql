BEGIN;

DO $extension$
BEGIN
  IF EXISTS (SELECT FROM pg_available_extensions WHERE name='pg_cron')
     AND NOT EXISTS (SELECT FROM pg_extension WHERE extname='pg_cron') THEN
    CREATE EXTENSION pg_cron WITH SCHEMA pg_catalog;
  END IF;
END
$extension$;

CREATE SEQUENCE admin_privado.ayuda_numero_seq AS bigint NO CYCLE;
ALTER TABLE admin_privado.ayuda_reportes ADD COLUMN numero bigint;
-- El bloqueo de ALTER TABLE se conserva hasta el COMMIT, incluso durante el relleno.
WITH orden AS (
  SELECT id, row_number() OVER (ORDER BY creado_en, id) AS numero
  FROM admin_privado.ayuda_reportes
)
UPDATE admin_privado.ayuda_reportes r SET numero = orden.numero
FROM orden WHERE r.id = orden.id;
SELECT setval('admin_privado.ayuda_numero_seq',
  coalesce(max(numero), 1), max(numero) IS NOT NULL)
FROM admin_privado.ayuda_reportes;
ALTER SEQUENCE admin_privado.ayuda_numero_seq OWNED BY admin_privado.ayuda_reportes.numero;
ALTER TABLE admin_privado.ayuda_reportes
  ALTER COLUMN numero SET DEFAULT nextval('admin_privado.ayuda_numero_seq'),
  ALTER COLUMN numero SET NOT NULL,
  ADD CONSTRAINT ayuda_numero_unico UNIQUE (numero),
  ADD COLUMN confirmacion_solucion boolean;
REVOKE ALL ON SEQUENCE admin_privado.ayuda_numero_seq FROM PUBLIC, anon, authenticated;

ALTER TABLE admin_privado.ayuda_mensajes
  DROP CONSTRAINT ayuda_mensaje_tipo_valido,
  ADD CONSTRAINT ayuda_mensaje_tipo_valido CHECK (tipo_autor IN ('estudiante','administrador','sistema'));
CREATE INDEX ayuda_cuota_mensajes_estudiantiles
  ON admin_privado.ayuda_mensajes (autor_uid, creado_en DESC) WHERE tipo_autor='estudiante';

CREATE TABLE admin_privado.ayuda_plazos (
  unica boolean PRIMARY KEY DEFAULT true CHECK (unica),
  recordar interval NOT NULL DEFAULT interval '24 hours',
  advertir interval NOT NULL DEFAULT interval '48 hours',
  cerrar interval NOT NULL DEFAULT interval '72 hours',
  reabrir interval NOT NULL DEFAULT interval '168 hours',
  CHECK (interval '0' < recordar AND recordar < advertir AND advertir < cerrar
    AND reabrir > interval '0')
);
INSERT INTO admin_privado.ayuda_plazos DEFAULT VALUES;

CREATE TABLE admin_privado.ayuda_reaperturas (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reporte_id uuid NOT NULL REFERENCES admin_privado.ayuda_reportes(id) ON DELETE CASCADE,
  solicitada_en timestamptz NOT NULL DEFAULT clock_timestamp(),
  motivo text NOT NULL CHECK (char_length(motivo) BETWEEN 5 AND 2000),
  decision boolean,
  decidida_en timestamptz,
  decidida_por text,
  fundamento text,
  CHECK ((decision IS NULL AND decidida_en IS NULL AND decidida_por IS NULL)
    OR (decision IS NOT NULL AND decidida_en IS NOT NULL AND decidida_por IS NOT NULL))
);
CREATE UNIQUE INDEX ayuda_reapertura_pendiente ON admin_privado.ayuda_reaperturas(reporte_id) WHERE decision IS NULL;
CREATE INDEX ayuda_reapertura_por_reporte ON admin_privado.ayuda_reaperturas(reporte_id,solicitada_en DESC);

CREATE TABLE admin_privado.ayuda_avisos_solucion (
  reporte_id uuid NOT NULL REFERENCES admin_privado.ayuda_reportes(id) ON DELETE CASCADE,
  solucion_en timestamptz NOT NULL,
  tipo text NOT NULL CHECK (tipo IN ('recordatorio','advertencia')),
  PRIMARY KEY (reporte_id,solucion_en,tipo)
);
ALTER TABLE admin_privado.ayuda_plazos ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.ayuda_reaperturas ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.ayuda_avisos_solucion ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON admin_privado.ayuda_plazos,admin_privado.ayuda_reaperturas,admin_privado.ayuda_avisos_solucion
  FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE admin_privado.ayuda_eventos DROP CONSTRAINT ayuda_evento_valido,
  ADD CONSTRAINT ayuda_evento_valido CHECK (evento IN (
    'creacion','asignacion','reasignacion','desasignacion','cambio_estado','cambio_prioridad',
    'cambio_categoria','mensaje_enviado','resolucion','cierre','reapertura',
    'confirmacion_solucion','solucion_rechazada','reapertura_solicitada','reapertura_rechazada'));

CREATE FUNCTION admin_privado.ayuda_numero_visible(p_numero bigint) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path='' AS $$
  SELECT '#' || lpad(p_numero::text, greatest(6, length(p_numero::text)), '0');
$$;

CREATE FUNCTION admin_privado.ayuda_mensaje_automatico(
  p_id uuid,p_reporte uuid,p_contenido text,p_fecha timestamptz
) RETURNS void LANGUAGE sql SET search_path='' AS $$
  INSERT INTO admin_privado.ayuda_mensajes(id,reporte_id,autor_uid,tipo_autor,contenido,creado_en)
  VALUES (p_id,p_reporte,'sistema','sistema',p_contenido,p_fecha)
  ON CONFLICT (id) DO NOTHING;
$$;

CREATE FUNCTION admin_privado.ayuda_notificar_evento() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  numero_visible text;
  mensaje text;
BEGIN
  mensaje := CASE NEW.evento
    WHEN 'creacion' THEN 'Recibimos tu reporte %s.'
    WHEN 'cambio_estado' THEN CASE WHEN NEW.datos_anteriores->>'estado' = 'abierto'
      AND NEW.datos_nuevos->>'estado' = 'en_revision' THEN 'Comenzamos a revisar el reporte %s.' END
    WHEN 'resolucion' THEN 'Soporte propuso una solución para el reporte %s. Confirma el resultado desde el detalle.'
    WHEN 'cierre' THEN 'Soporte cerró el reporte %s.'
    WHEN 'reapertura_solicitada' THEN 'Recibimos tu solicitud de reapertura del reporte %s.'
    WHEN 'reapertura' THEN 'Soporte aprobó la reapertura del reporte %s.'
    WHEN 'reapertura_rechazada' THEN 'Soporte rechazó la reapertura del reporte %s.'
  END;
  IF mensaje IS NOT NULL THEN
    SELECT admin_privado.ayuda_numero_visible(numero) INTO STRICT numero_visible
      FROM admin_privado.ayuda_reportes WHERE id=NEW.reporte_id;
    PERFORM admin_privado.ayuda_mensaje_automatico(NEW.id,NEW.reporte_id,
      format(mensaje,numero_visible),NEW.creado_en);
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER ayuda_notificar_evento AFTER INSERT ON admin_privado.ayuda_eventos
  FOR EACH ROW EXECUTE FUNCTION admin_privado.ayuda_notificar_evento();

CREATE FUNCTION admin_privado.ayuda_estado_ciclo(p_reporte admin_privado.ayuda_reportes)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object(
    'confirmacion_solucion',p_reporte.confirmacion_solucion,
    'puede_cerrar',p_reporte.estado='resuelto' AND
      (p_reporte.confirmacion_solucion IS TRUE OR statement_timestamp() >= p_reporte.resuelto_en + p.cerrar),
    'puede_solicitar_reapertura',p_reporte.estado='cerrado'
      AND statement_timestamp() < p_reporte.cerrado_en + p.reabrir
      AND a.id IS NULL,
    'reapertura_pendiente',a.id IS NOT NULL,
    'reapertura_vencida',p_reporte.estado='cerrado'
      AND statement_timestamp() >= p_reporte.cerrado_en + p.reabrir)
  FROM admin_privado.ayuda_plazos p
  LEFT JOIN admin_privado.ayuda_reaperturas a ON a.reporte_id=p_reporte.id AND a.decision IS NULL
  WHERE p.unica;
$$;

-- Conserva el acceso, la respuesta y el orden de las RPC instaladas.
DO $actualizar$
DECLARE
  cambio record;
  ddl text;
  ancla text;
BEGIN
  FOR cambio IN SELECT * FROM (VALUES
    ('public.ayuda_consultar_mis_reportes(text,integer,timestamptz,uuid)', E'\n                r.creado_en,',
      E'\n                r.numero, r.creado_en,'),
    ('public.admin_ayuda_consultar_reportes(text,text,text,text,integer,timestamptz,uuid)', E'\n                r.creado_en,',
      E'\n                r.numero, r.creado_en,'),
    ('public.ayuda_obtener_mi_reporte(uuid,integer,timestamptz,uuid)',
      $a$'reporte', v_reporte,$a$,
      $b$'reporte', v_reporte || (SELECT jsonb_build_object('numero', r.numero)
        || admin_privado.ayuda_estado_ciclo(r) FROM admin_privado.ayuda_reportes r WHERE r.id=p_reporte_id),$b$),
    ('public.admin_ayuda_obtener_reporte(uuid,integer,timestamptz,uuid,integer,timestamptz,uuid)',
      $a$'reporte', v_reporte,$a$,
      $b$'reporte', v_reporte || (SELECT jsonb_build_object('numero', r.numero)
        || admin_privado.ayuda_estado_ciclo(r) || jsonb_build_object('solicitud_reapertura',
          (SELECT motivo FROM admin_privado.ayuda_reaperturas a WHERE a.reporte_id=r.id AND a.decision IS NULL))
        FROM admin_privado.ayuda_reportes r WHERE r.id=p_reporte_id),$b$),
    ('public.ayuda_obtener_mi_reporte(uuid,integer,timestamptz,uuid)',
      $a$'conversacion', v_conversacion$a$,
      $b$'conversacion', v_conversacion, 'historial', jsonb_build_object('eventos',coalesce((
        SELECT jsonb_agg(jsonb_build_object('evento',e.evento,'creado_en',e.creado_en)
          ORDER BY e.creado_en DESC,e.id DESC)
        FROM (SELECT id,evento,creado_en FROM admin_privado.ayuda_eventos
          WHERE reporte_id=p_reporte_id AND evento IN ('creacion','cambio_estado','resolucion','cierre',
            'confirmacion_solucion','solucion_rechazada','reapertura_solicitada','reapertura','reapertura_rechazada')
          ORDER BY creado_en DESC,id DESC LIMIT 30) e
      ),'[]'::jsonb))$b$),
    ('public.ayuda_obtener_mi_reporte(uuid,integer,timestamptz,uuid)', $a$WHEN m.tipo_autor = 'administrador'$a$,
      $b$WHEN m.tipo_autor IN ('administrador','sistema')$b$),
    ('admin_privado.ayuda_registrar_mensaje(uuid,text,boolean,boolean,uuid)', $a$-- 11. Limitar frecuencia$a$,
      $b$IF NOT p_es_administrador THEN
        PERFORM pg_advisory_xact_lock(hashtextextended('ayuda.estudiante:' || v_uid, 0));
      END IF;
      -- 11. Limitar frecuencia$b$),
    ('admin_privado.ayuda_registrar_mensaje(uuid,text,boolean,boolean,uuid)',
      $a$WHERE reporte_id = p_reporte_id

          AND autor_uid = v_uid$a$,
      $b$WHERE autor_uid = v_uid AND tipo_autor = v_tipo_autor
          AND (NOT p_es_administrador OR reporte_id = p_reporte_id)$b$),
    ('admin_privado.ayuda_registrar_mensaje(uuid,text,boolean,boolean,uuid)',
      $a$AND v_reporte.estado = 'esperando_respuesta'$a$,
      $b$AND (v_reporte.estado = 'esperando_respuesta'
         OR (v_reporte.estado = 'resuelto' AND v_reporte.confirmacion_solucion IS NULL))$b$),
    ('admin_privado.ayuda_registrar_mensaje(uuid,text,boolean,boolean,uuid)',
      $a$actualizado_en = v_fecha

    WHERE id = p_reporte_id;$a$,
      $b$actualizado_en = v_fecha,
        resuelto_en = CASE WHEN v_estado_nuevo='resuelto' THEN v_reporte.resuelto_en END,
        resuelto_por_uid = CASE WHEN v_estado_nuevo='resuelto' THEN v_reporte.resuelto_por_uid END,
        confirmacion_solucion = CASE WHEN v_estado_nuevo='resuelto' THEN v_reporte.confirmacion_solucion END
    WHERE id = p_reporte_id;$b$),
    ('public.ayuda_adjunto_permitido(text,boolean)',
      $a$(NOT p_subida AND admin_privado.tiene_permiso('ayuda.gestionar'))$a$,
      $b$(admin_privado.tiene_permiso('ayuda.gestionar')
        AND (NOT p_subida OR r.estado IN ('en_revision','esperando_respuesta')))$b$),
    ('admin_privado.ayuda_registrar_mensaje(uuid,text,boolean,boolean,uuid)', ') >= 20 THEN',
      ') >= (CASE WHEN p_es_administrador THEN 20 ELSE 5 END) THEN'),
    ('admin_privado.ayuda_registrar_mensaje(uuid,text,boolean,boolean,uuid)',
      $a$IF v_reporte.estado IN (
        'resuelto',
        'cerrado'
    ) THEN$a$, $b$IF v_reporte.estado = 'cerrado'
        OR (v_reporte.estado = 'resuelto' AND p_solicita_respuesta) THEN$b$)
  ) c(firma,ancla,reemplazo)
  LOOP
    ddl := replace(pg_get_functiondef(cambio.firma::regprocedure), E'\r', '');
    ancla := replace(cambio.ancla,E'\r','');
    IF length(ddl)-length(replace(ddl,ancla,'')) <> length(ancla) THEN
      RAISE EXCEPTION 'Revisar contrato de % en %', cambio.firma,ancla;
    END IF;
    EXECUTE replace(ddl,ancla,replace(cambio.reemplazo,E'\r',''));
  END LOOP;
END
$actualizar$;

CREATE OR REPLACE FUNCTION admin_privado.ayuda_cambiar_ciclo(
  p_reporte_id uuid,p_accion text,p_detalle text,p_es_administrador boolean
) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  actor text;
  anterior admin_privado.ayuda_reportes%ROWTYPE;
  plazos admin_privado.ayuda_plazos%ROWTYPE;
  solicitud admin_privado.ayuda_reaperturas%ROWTYPE;
  ahora timestamptz;
  detalle text := nullif(btrim(p_detalle,E' \t\n\r'),'');
  evento text;
  nuevo_estado text;
  confirmacion boolean;
BEGIN
  IF p_es_administrador THEN
    PERFORM admin_privado.exigir_permiso('ayuda.gestionar');
    actor := admin_privado.firebase_uid_validado();
  ELSE
    actor := admin_privado.exigir_identidad_soporte();
  END IF;
  SELECT * INTO anterior FROM admin_privado.ayuda_reportes
    WHERE id=p_reporte_id AND (p_es_administrador OR
      (estudiante_uid=actor AND admin_privado.ayuda_categoria_visible(categoria))) FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reporte no encontrado' USING ERRCODE='P0002';
  END IF;
  IF p_es_administrador THEN
    PERFORM 1 FROM admin_privado.administradores WHERE usuario_uid=actor FOR SHARE;
    PERFORM admin_privado.exigir_permiso('ayuda.gestionar');
  END IF;
  ahora := greatest(clock_timestamp(),anterior.actualizado_en);
  SELECT * INTO STRICT plazos FROM admin_privado.ayuda_plazos WHERE unica;
  nuevo_estado := anterior.estado;
  confirmacion := anterior.confirmacion_solucion;

  IF p_accion='resolver' AND p_es_administrador
      AND anterior.estado IN ('en_revision','esperando_respuesta') THEN
    IF coalesce(char_length(detalle),0) NOT BETWEEN 5 AND 5000 THEN
      RAISE EXCEPTION 'Indica la solución' USING ERRCODE='22023';
    END IF;
    PERFORM admin_privado.ayuda_registrar_mensaje(p_reporte_id,detalle,true,false,NULL);
    ahora := greatest(clock_timestamp(),ahora);
    nuevo_estado := 'resuelto';
    confirmacion := NULL;
    evento := 'resolucion';
  ELSIF p_accion IN ('confirmar_solucion','rechazar_solucion') AND NOT p_es_administrador
      AND anterior.estado='resuelto' AND confirmacion IS NULL THEN
    IF p_accion='confirmar_solucion' THEN
      confirmacion := true;
      evento := 'confirmacion_solucion';
    ELSE
      nuevo_estado := 'en_revision';
      confirmacion := NULL;
      evento := 'solucion_rechazada';
    END IF;
  ELSIF p_accion='cerrar' AND p_es_administrador AND anterior.estado='resuelto'
      AND (confirmacion IS TRUE OR ahora >= anterior.resuelto_en + plazos.cerrar) THEN
    nuevo_estado := 'cerrado';
    evento := 'cierre';
  ELSIF p_accion='solicitar_reapertura' AND NOT p_es_administrador
      AND anterior.estado='cerrado' AND ahora < anterior.cerrado_en + plazos.reabrir THEN
    IF coalesce(char_length(detalle),0) NOT BETWEEN 5 AND 2000 THEN
      RAISE EXCEPTION 'Indica el motivo de reapertura' USING ERRCODE='22023';
    END IF;
    INSERT INTO admin_privado.ayuda_reaperturas(reporte_id,solicitada_en,motivo)
      VALUES (p_reporte_id,ahora,detalle)
      ON CONFLICT (reporte_id) WHERE decision IS NULL DO NOTHING;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('exito',true,'estado',anterior.estado,'reintento',true);
    END IF;
    evento := 'reapertura_solicitada';
  ELSIF p_accion IN ('aprobar_reapertura','rechazar_reapertura') AND p_es_administrador
      AND anterior.estado='cerrado' THEN
    UPDATE admin_privado.ayuda_reaperturas SET decision=p_accion='aprobar_reapertura',
      decidida_en=ahora,decidida_por=actor,fundamento=detalle
    WHERE reporte_id=p_reporte_id AND decision IS NULL RETURNING * INTO solicitud;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'No hay una solicitud pendiente' USING ERRCODE='22023';
    END IF;
    IF solicitud.decision THEN
      nuevo_estado := 'en_revision';
      confirmacion := NULL;
      evento := 'reapertura';
    ELSE
      evento := 'reapertura_rechazada';
    END IF;
  ELSE
    RAISE EXCEPTION 'Acción no disponible' USING ERRCODE='42501';
  END IF;

  IF evento IN ('reapertura','reapertura_rechazada','cierre') AND detalle IS NOT NULL
     AND char_length(detalle) NOT BETWEEN 5 AND 2000 THEN
    RAISE EXCEPTION 'Motivo inválido' USING ERRCODE='22023';
  END IF;
  IF evento IN ('confirmacion_solucion','solucion_rechazada') THEN
    detalle := NULL;
  END IF;
  UPDATE admin_privado.ayuda_reportes SET estado=nuevo_estado,
    actualizado_en=ahora,
    confirmacion_solucion=confirmacion,
    resuelto_en=CASE WHEN evento='resolucion' THEN ahora
      WHEN nuevo_estado IN ('resuelto','cerrado') THEN anterior.resuelto_en END,
    resuelto_por_uid=CASE WHEN evento='resolucion' THEN actor
      WHEN nuevo_estado IN ('resuelto','cerrado') THEN anterior.resuelto_por_uid END,
    cerrado_en=CASE WHEN evento='cierre' THEN ahora WHEN nuevo_estado='cerrado' THEN anterior.cerrado_en END
  WHERE id=p_reporte_id;

  INSERT INTO admin_privado.ayuda_eventos(reporte_id,actor_uid,tipo_actor,evento,motivo,
    datos_anteriores,datos_nuevos,creado_en)
  VALUES (p_reporte_id,actor,CASE WHEN p_es_administrador THEN 'administrador' ELSE 'estudiante' END,
    evento, CASE WHEN evento<>'resolucion' THEN detalle END,
    jsonb_build_object('estado',anterior.estado),jsonb_build_object('estado',nuevo_estado),
    ahora);
  IF p_es_administrador THEN
    INSERT INTO admin_privado.auditoria_administrativa(actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
    VALUES (actor,p_reporte_id::text,'ayuda.' || evento,
      CASE WHEN char_length(detalle) BETWEEN 5 AND 2000 AND evento<>'resolucion' THEN detalle ELSE 'Gestión del reporte' END,
      jsonb_build_object('estado',anterior.estado),jsonb_build_object('estado',nuevo_estado));
  END IF;
  RETURN jsonb_build_object('exito',true,'estado',nuevo_estado);
END;
$$;

-- El reloj inyectable queda exclusivamente dentro del esquema privado.
CREATE FUNCTION admin_privado.ayuda_procesar_recordatorios(p_ahora timestamptz) RETURNS integer
LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  r record;
  aviso record;
  total integer := 0;
BEGIN
  FOR r IN
    SELECT a.id,a.numero,a.resuelto_en,p.recordar,p.advertir
    FROM admin_privado.ayuda_reportes a CROSS JOIN admin_privado.ayuda_plazos p
    WHERE a.estado='resuelto' AND a.confirmacion_solucion IS NULL
      AND a.resuelto_en + p.recordar <= p_ahora
      AND (NOT EXISTS (SELECT FROM admin_privado.ayuda_avisos_solucion n
        WHERE n.reporte_id=a.id AND n.solucion_en=a.resuelto_en AND n.tipo='recordatorio')
        OR (a.resuelto_en + p.advertir <= p_ahora AND NOT EXISTS
          (SELECT FROM admin_privado.ayuda_avisos_solucion n
           WHERE n.reporte_id=a.id AND n.solucion_en=a.resuelto_en AND n.tipo='advertencia')))
    ORDER BY a.resuelto_en, a.id LIMIT 100 FOR UPDATE OF a SKIP LOCKED
  LOOP
    FOR aviso IN SELECT * FROM (VALUES
      ('recordatorio',r.recordar,'¿Se solucionó el reporte %s? Confirma el resultado desde el detalle.'),
      ('advertencia',r.advertir,'El reporte %s sigue pendiente de confirmación. Soporte podrá cerrarlo por falta de respuesta.')
    ) AS v(tipo,espera,cuerpo) WHERE r.resuelto_en+espera<=p_ahora ORDER BY espera
    LOOP
      INSERT INTO admin_privado.ayuda_avisos_solucion VALUES (r.id,r.resuelto_en,aviso.tipo)
        ON CONFLICT DO NOTHING;
      IF FOUND THEN
        PERFORM admin_privado.ayuda_mensaje_automatico(gen_random_uuid(),r.id,
          format(aviso.cuerpo,admin_privado.ayuda_numero_visible(r.numero)),p_ahora);
        total := total+1;
      END IF;
    END LOOP;
  END LOOP;
  RETURN total;
END;
$$;
CREATE INDEX ayuda_recordatorios_pendientes ON admin_privado.ayuda_reportes(resuelto_en,id)
  WHERE estado='resuelto' AND confirmacion_solucion IS NULL;

CREATE FUNCTION public.ayuda_procesar_recordatorios() RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  SELECT admin_privado.ayuda_procesar_recordatorios(clock_timestamp());
$$;

CREATE FUNCTION public.admin_ayuda_atender(p_reporte_id uuid,p_accion text,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  actor text;
  r admin_privado.ayuda_reportes%ROWTYPE;
BEGIN
  PERFORM admin_privado.exigir_permiso('ayuda.gestionar');
  actor := admin_privado.firebase_uid_validado();
  IF p_accion IS NULL OR p_accion NOT IN ('tomar','iniciar_revision') THEN
    RAISE EXCEPTION 'Acción no disponible' USING ERRCODE='22023';
  END IF;
  SELECT * INTO r FROM admin_privado.ayuda_reportes WHERE id=p_reporte_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reporte no encontrado' USING ERRCODE='P0002'; END IF;
  IF p_accion='tomar' AND r.asignado_a_uid IS NOT NULL THEN
    RAISE EXCEPTION 'El reporte ya tiene responsable' USING ERRCODE='22023';
  END IF;
  IF r.asignado_a_uid IS NULL THEN
    PERFORM public.admin_ayuda_gestionar_reporte(p_reporte_id,'asignar',p_motivo,actor);
  END IF;
  IF p_accion='tomar' THEN
    RETURN jsonb_build_object('exito',true);
  END IF;
  RETURN public.admin_ayuda_gestionar_reporte(p_reporte_id,'iniciar_revision',p_motivo);
END;
$$;

CREATE FUNCTION public.admin_ayuda_buscar_numero(p_numero bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM admin_privado.exigir_permiso('ayuda.gestionar');
  RETURN jsonb_build_object('reportes',coalesce((
    SELECT jsonb_agg(jsonb_build_object('id',r.id,'numero',r.numero,'titulo',r.titulo,
      'categoria',r.categoria,'estado',r.estado,'prioridad',r.prioridad,'creado_en',r.creado_en,
      'asignado_a_nombre',a.nombre))
    FROM admin_privado.ayuda_reportes r LEFT JOIN admin_privado.administradores a
      ON a.usuario_uid=r.asignado_a_uid WHERE r.numero=p_numero
  ),'[]'::jsonb),'siguiente_cursor',NULL);
END;
$$;

REVOKE ALL ON FUNCTION admin_privado.ayuda_numero_visible(bigint),
  admin_privado.ayuda_mensaje_automatico(uuid,uuid,text,timestamptz),admin_privado.ayuda_notificar_evento(),
  admin_privado.ayuda_estado_ciclo(admin_privado.ayuda_reportes),
  admin_privado.ayuda_procesar_recordatorios(timestamptz),
  public.ayuda_procesar_recordatorios(),public.admin_ayuda_buscar_numero(bigint),
  public.admin_ayuda_atender(uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ayuda_procesar_recordatorios() TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_ayuda_buscar_numero(bigint),
  public.admin_ayuda_atender(uuid,text,text) TO authenticated;

DO $programar$
BEGIN
  IF to_regprocedure('cron.schedule(text,text,text)') IS NOT NULL THEN
    PERFORM cron.schedule('educflow-ayuda-recordatorios','* * * * *',
      'SELECT public.ayuda_procesar_recordatorios()');
  ELSE
    RAISE NOTICE 'Configurar el programador para public.ayuda_procesar_recordatorios()';
  END IF;
END
$programar$;
NOTIFY pgrst,'reload schema';
COMMIT;
