-- EducFlow AI. Infraestructura administrativa recuperada de Supabase Testing.
-- Requiere una base que ya tenga public.usuarios y los auxiliares de identidad
-- del entorno. La instalación inicial se detiene ante objetos administrativos
-- preexistentes. Para Testing ya construido se requiere reconciliación.
BEGIN;
SET LOCAL ROLE postgres;
SET LOCAL search_path TO pg_catalog, public;

DO $preflight$
BEGIN
  IF to_regnamespace('admin_privado') IS NOT NULL THEN
    RAISE EXCEPTION 'admin_privado ya existe; cotejar el baseline antes de registrar la migración';
  END IF;
  IF to_regprocedure('auth.jwt()') IS NULL
     OR to_regprocedure('public.current_firebase_uid()') IS NULL
     OR to_regprocedure('public.is_educflow_firebase_user()') IS NULL THEN
    RAISE EXCEPTION 'Faltan los auxiliares de identidad del entorno';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM (VALUES ('current_firebase_uid', 'text'::regtype),
                 ('is_educflow_firebase_user', 'boolean'::regtype)) AS expected(name, return_type)
    LEFT JOIN pg_proc p ON p.oid = to_regprocedure(format('public.%I()', expected.name))
    WHERE p.prorettype IS DISTINCT FROM expected.return_type::oid
       OR p.prosecdef IS DISTINCT FROM false
       OR NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
       OR has_function_privilege('anon', p.oid, 'EXECUTE')
  ) THEN
    RAISE EXCEPTION 'Los auxiliares de identidad del entorno no cumplen el contrato';
  END IF;
  IF (
    SELECT count(*)
    FROM pg_attribute a
    WHERE a.attrelid = to_regclass('public.usuarios')
      AND a.attname IN ('uid', 'nombre', 'correo_principal')
      AND a.atttypid = 'text'::regtype
      AND a.attnum > 0 AND NOT a.attisdropped
  ) <> 3 THEN
    RAISE EXCEPTION 'Falta la dependencia académica public.usuarios(uid, nombre, correo_principal)';
  END IF;
END;
$preflight$;

CREATE SCHEMA admin_privado AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA admin_privado FROM PUBLIC, anon, authenticated, service_role;

CREATE TABLE admin_privado.administradores (
  usuario_uid text NOT NULL,
  nombre text NOT NULL,
  correo text NOT NULL,
  rol text NOT NULL,
  estado text DEFAULT 'pendiente'::text NOT NULL,
  es_titular boolean DEFAULT false NOT NULL,
  estado_motivo text,
  estado_por_uid text,
  creado_en timestamp with time zone DEFAULT now() NOT NULL,
  actualizado_en timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT administrador_estado_valido CHECK ((estado = ANY (ARRAY['pendiente'::text, 'activo'::text, 'bloqueado'::text, 'revocado'::text]))),
  CONSTRAINT administrador_titular_protegido CHECK (((NOT es_titular) OR ((rol = 'AP'::text) AND (estado = 'activo'::text)))),
  CONSTRAINT administrador_uid_valido CHECK ((length(btrim(usuario_uid)) > 0)),
  CONSTRAINT administradores_pkey PRIMARY KEY (usuario_uid)
);

CREATE TABLE admin_privado.auditoria_administrativa (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  actor_uid text NOT NULL,
  objetivo_uid text NOT NULL,
  accion text NOT NULL,
  motivo text NOT NULL,
  datos_anteriores jsonb NOT NULL,
  datos_nuevos jsonb NOT NULL,
  creado_en timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT auditoria_administrativa_pkey PRIMARY KEY (id),
  CONSTRAINT auditoria_motivo_valido CHECK (((char_length(btrim(motivo)) >= 5) AND (char_length(btrim(motivo)) <= 2000)))
);

CREATE TABLE admin_privado.ayuda_eventos (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  reporte_id uuid NOT NULL,
  actor_uid text NOT NULL,
  tipo_actor text NOT NULL,
  evento text NOT NULL,
  motivo text,
  datos_anteriores jsonb DEFAULT '{}'::jsonb NOT NULL,
  datos_nuevos jsonb DEFAULT '{}'::jsonb NOT NULL,
  creado_en timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT ayuda_evento_actor_valido CHECK (((char_length(btrim(actor_uid)) >= 1) AND (char_length(btrim(actor_uid)) <= 128))),
  CONSTRAINT ayuda_evento_datos_validos CHECK (((jsonb_typeof(datos_anteriores) = 'object'::text) AND (jsonb_typeof(datos_nuevos) = 'object'::text))),
  CONSTRAINT ayuda_evento_motivo_valido CHECK (((motivo IS NULL) OR ((char_length(btrim(motivo)) >= 5) AND (char_length(btrim(motivo)) <= 2000)))),
  CONSTRAINT ayuda_evento_tipo_actor_valido CHECK ((tipo_actor = ANY (ARRAY['estudiante'::text, 'administrador'::text, 'sistema'::text]))),
  CONSTRAINT ayuda_evento_valido CHECK ((evento = ANY (ARRAY['creacion'::text, 'asignacion'::text, 'reasignacion'::text, 'desasignacion'::text, 'cambio_estado'::text, 'cambio_prioridad'::text, 'cambio_categoria'::text, 'mensaje_enviado'::text, 'resolucion'::text, 'cierre'::text, 'reapertura'::text]))),
  CONSTRAINT ayuda_eventos_pkey PRIMARY KEY (id)
);

CREATE TABLE admin_privado.ayuda_mensajes (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  reporte_id uuid NOT NULL,
  autor_uid text NOT NULL,
  tipo_autor text NOT NULL,
  contenido text NOT NULL,
  creado_en timestamp with time zone DEFAULT now() NOT NULL,
  solicita_respuesta boolean DEFAULT false NOT NULL,
  CONSTRAINT ayuda_mensaje_autor_valido CHECK (((char_length(btrim(autor_uid)) >= 1) AND (char_length(btrim(autor_uid)) <= 128))),
  CONSTRAINT ayuda_mensaje_contenido_valido CHECK (((char_length(btrim(contenido)) >= 1) AND (char_length(btrim(contenido)) <= 5000))),
  CONSTRAINT ayuda_mensaje_tipo_valido CHECK ((tipo_autor = ANY (ARRAY['estudiante'::text, 'administrador'::text]))),
  CONSTRAINT ayuda_mensajes_pkey PRIMARY KEY (id),
  CONSTRAINT ayuda_solicitud_respuesta_valida CHECK (((NOT solicita_respuesta) OR (tipo_autor = 'administrador'::text)))
);

CREATE TABLE admin_privado.ayuda_reportes (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  estudiante_uid text NOT NULL,
  categoria text NOT NULL,
  titulo text NOT NULL,
  descripcion text NOT NULL,
  prioridad text DEFAULT 'media'::text NOT NULL,
  estado text DEFAULT 'abierto'::text NOT NULL,
  asignado_a_uid text,
  resuelto_por_uid text,
  resuelto_en timestamp with time zone,
  cerrado_en timestamp with time zone,
  creado_en timestamp with time zone DEFAULT now() NOT NULL,
  actualizado_en timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT ayuda_categoria_valida CHECK ((categoria = ANY (ARRAY['cuenta_acceso'::text, 'malla_curricular'::text, 'horario_academico'::text, 'calendario_tareas'::text, 'inteligencia_artificial'::text, 'notificaciones'::text, 'interfaz_rendimiento'::text, 'sugerencias'::text, 'otros'::text]))),
  CONSTRAINT ayuda_cierre_valido CHECK (((estado = 'cerrado'::text) = (cerrado_en IS NOT NULL))),
  CONSTRAINT ayuda_descripcion_valida CHECK (((char_length(btrim(descripcion)) >= 10) AND (char_length(btrim(descripcion)) <= 5000))),
  CONSTRAINT ayuda_estado_valido CHECK ((estado = ANY (ARRAY['abierto'::text, 'en_revision'::text, 'esperando_respuesta'::text, 'resuelto'::text, 'cerrado'::text]))),
  CONSTRAINT ayuda_estudiante_valido CHECK (((char_length(btrim(estudiante_uid)) >= 1) AND (char_length(btrim(estudiante_uid)) <= 128))),
  CONSTRAINT ayuda_fechas_validas CHECK (((actualizado_en >= creado_en) AND ((resuelto_en IS NULL) OR (resuelto_en >= creado_en)) AND ((cerrado_en IS NULL) OR (cerrado_en >= resuelto_en)))),
  CONSTRAINT ayuda_prioridad_valida CHECK ((prioridad = ANY (ARRAY['baja'::text, 'media'::text, 'alta'::text, 'critica'::text]))),
  CONSTRAINT ayuda_reportes_pkey PRIMARY KEY (id),
  CONSTRAINT ayuda_resolucion_valida CHECK ((((estado = ANY (ARRAY['resuelto'::text, 'cerrado'::text])) AND (resuelto_por_uid IS NOT NULL) AND (resuelto_en IS NOT NULL)) OR ((estado <> ALL (ARRAY['resuelto'::text, 'cerrado'::text])) AND (resuelto_por_uid IS NULL) AND (resuelto_en IS NULL)))),
  CONSTRAINT ayuda_titulo_valido CHECK (((char_length(btrim(titulo)) >= 5) AND (char_length(btrim(titulo)) <= 150)))
);

CREATE TABLE admin_privado.permisos_administrativos (
  codigo text NOT NULL,
  descripcion text NOT NULL,
  solo_titular boolean DEFAULT false NOT NULL,
  CONSTRAINT permisos_administrativos_pkey PRIMARY KEY (codigo)
);

CREATE TABLE admin_privado.roles_administrativos (
  codigo text NOT NULL,
  nombre text NOT NULL,
  descripcion text NOT NULL,
  CONSTRAINT roles_administrativos_pkey PRIMARY KEY (codigo),
  CONSTRAINT roles_codigo_valido CHECK ((codigo = ANY (ARRAY['AP'::text, 'AS'::text, 'AN'::text])))
);

CREATE TABLE admin_privado.roles_permisos (
  rol text NOT NULL,
  permiso text NOT NULL,
  CONSTRAINT roles_permisos_pkey PRIMARY KEY (rol, permiso)
);

CREATE TABLE admin_privado.solicitudes_alta_administrativa (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  solicitado_por_uid text NOT NULL,
  nombre text NOT NULL,
  correo text NOT NULL,
  rol text NOT NULL,
  estado text DEFAULT 'pendiente'::text NOT NULL,
  firebase_uid text,
  creado_en timestamp with time zone DEFAULT now() NOT NULL,
  actualizado_en timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT alta_correo_valido CHECK (
    char_length(correo) BETWEEN 3 AND 254
    AND correo = lower(btrim(correo))
    AND correo ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'::text
  ),
  CONSTRAINT alta_estado_valido CHECK ((estado = ANY (ARRAY['pendiente'::text, 'registrada'::text, 'cancelada'::text]))),
  CONSTRAINT alta_identidad_registrada CHECK (((estado = 'registrada'::text) = (firebase_uid IS NOT NULL))),
  CONSTRAINT alta_nombre_valido CHECK (((char_length(btrim(nombre)) >= 2) AND (char_length(btrim(nombre)) <= 150))),
  CONSTRAINT solicitudes_alta_administrativa_firebase_uid_key UNIQUE (firebase_uid),
  CONSTRAINT solicitudes_alta_administrativa_pkey PRIMARY KEY (id)
);

CREATE TABLE admin_privado.solicitudes_criticas (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  solicitado_por_uid text NOT NULL,
  accion text NOT NULL,
  objetivo_uid text,
  motivo text NOT NULL,
  titulo_notificacion text,
  mensaje_notificacion text,
  estado text DEFAULT 'pendiente'::text NOT NULL,
  resuelto_por_uid text,
  motivo_resolucion text,
  resuelto_en timestamp with time zone,
  creado_en timestamp with time zone DEFAULT now() NOT NULL,
  actualizado_en timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT solicitud_accion_valida CHECK ((accion = ANY (ARRAY['usuarios.bloquear'::text, 'usuarios.reactivar'::text, 'usuarios.eliminar'::text, 'mantenimiento.activar'::text, 'mantenimiento.desactivar'::text, 'notificaciones.masivas'::text]))),
  CONSTRAINT solicitud_estado_valido CHECK ((estado = ANY (ARRAY['pendiente'::text, 'aprobada'::text, 'rechazada'::text]))),
  CONSTRAINT solicitud_motivo_valido CHECK (((char_length(btrim(motivo)) >= 5) AND (char_length(btrim(motivo)) <= 2000))),
  CONSTRAINT solicitud_notificacion_valida CHECK ((((accion = 'notificaciones.masivas'::text) AND (titulo_notificacion IS NOT NULL) AND (mensaje_notificacion IS NOT NULL) AND ((char_length(btrim(titulo_notificacion)) >= 1) AND (char_length(btrim(titulo_notificacion)) <= 120)) AND ((char_length(btrim(mensaje_notificacion)) >= 1) AND (char_length(btrim(mensaje_notificacion)) <= 1000))) OR ((accion <> 'notificaciones.masivas'::text) AND (titulo_notificacion IS NULL) AND (mensaje_notificacion IS NULL)))),
  CONSTRAINT solicitud_objetivo_valido CHECK ((((accion = ANY (ARRAY['usuarios.bloquear'::text, 'usuarios.reactivar'::text, 'usuarios.eliminar'::text])) AND (objetivo_uid IS NOT NULL) AND (char_length(btrim(objetivo_uid)) > 0)) OR ((accion = ANY (ARRAY['mantenimiento.activar'::text, 'mantenimiento.desactivar'::text, 'notificaciones.masivas'::text])) AND (objetivo_uid IS NULL)))),
  CONSTRAINT solicitud_resolucion_valida CHECK ((((estado = 'pendiente'::text) AND (resuelto_por_uid IS NULL) AND (motivo_resolucion IS NULL) AND (resuelto_en IS NULL)) OR ((estado = ANY (ARRAY['aprobada'::text, 'rechazada'::text])) AND (resuelto_por_uid IS NOT NULL) AND (resuelto_en IS NOT NULL) AND (motivo_resolucion IS NOT NULL) AND ((char_length(btrim(motivo_resolucion)) >= 5) AND (char_length(btrim(motivo_resolucion)) <= 2000))))),
  CONSTRAINT solicitudes_criticas_pkey PRIMARY KEY (id)
);

CREATE TABLE admin_privado.solicitudes_informacion (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  solicitado_por_uid text NOT NULL,
  rol_solicitante text NOT NULL,
  titulo text NOT NULL,
  descripcion text NOT NULL,
  motivo text NOT NULL,
  estado text DEFAULT 'pendiente'::text NOT NULL,
  respuesta text,
  resuelto_por_uid text,
  resuelto_en timestamp with time zone,
  creado_en timestamp with time zone DEFAULT now() NOT NULL,
  actualizado_en timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT informacion_descripcion_valida CHECK (((char_length(btrim(descripcion)) >= 10) AND (char_length(btrim(descripcion)) <= 3000))),
  CONSTRAINT informacion_estado_valido CHECK ((estado = ANY (ARRAY['pendiente'::text, 'respondida'::text, 'rechazada'::text]))),
  CONSTRAINT informacion_motivo_valido CHECK (((char_length(btrim(motivo)) >= 5) AND (char_length(btrim(motivo)) <= 2000))),
  CONSTRAINT informacion_resolucion_valida CHECK ((((estado = 'pendiente'::text) AND (respuesta IS NULL) AND (resuelto_por_uid IS NULL) AND (resuelto_en IS NULL)) OR ((estado = ANY (ARRAY['respondida'::text, 'rechazada'::text])) AND (respuesta IS NOT NULL) AND (resuelto_por_uid IS NOT NULL) AND (resuelto_en IS NOT NULL) AND ((char_length(btrim(respuesta)) >= 5) AND (char_length(btrim(respuesta)) <= 4000))))),
  CONSTRAINT informacion_titulo_valido CHECK (((char_length(btrim(titulo)) >= 5) AND (char_length(btrim(titulo)) <= 150))),
  CONSTRAINT solicitudes_informacion_pkey PRIMARY KEY (id)
);

-- Las claves foráneas crean sus triggers internos automáticamente.
ALTER TABLE admin_privado.administradores
  ADD CONSTRAINT administradores_rol_fkey FOREIGN KEY (rol) REFERENCES admin_privado.roles_administrativos(codigo);
ALTER TABLE admin_privado.ayuda_eventos
  ADD CONSTRAINT ayuda_eventos_reporte_id_fkey FOREIGN KEY (reporte_id) REFERENCES admin_privado.ayuda_reportes(id) ON DELETE RESTRICT;
ALTER TABLE admin_privado.ayuda_mensajes
  ADD CONSTRAINT ayuda_mensajes_reporte_id_fkey FOREIGN KEY (reporte_id) REFERENCES admin_privado.ayuda_reportes(id) ON DELETE RESTRICT;
ALTER TABLE admin_privado.ayuda_reportes
  ADD CONSTRAINT ayuda_reportes_asignado_a_uid_fkey FOREIGN KEY (asignado_a_uid) REFERENCES admin_privado.administradores(usuario_uid);
ALTER TABLE admin_privado.ayuda_reportes
  ADD CONSTRAINT ayuda_reportes_resuelto_por_uid_fkey FOREIGN KEY (resuelto_por_uid) REFERENCES admin_privado.administradores(usuario_uid);
ALTER TABLE admin_privado.roles_permisos
  ADD CONSTRAINT roles_permisos_permiso_fkey FOREIGN KEY (permiso) REFERENCES admin_privado.permisos_administrativos(codigo);
ALTER TABLE admin_privado.roles_permisos
  ADD CONSTRAINT roles_permisos_rol_fkey FOREIGN KEY (rol) REFERENCES admin_privado.roles_administrativos(codigo);
ALTER TABLE admin_privado.solicitudes_alta_administrativa
  ADD CONSTRAINT solicitudes_alta_administrativa_rol_fkey FOREIGN KEY (rol) REFERENCES admin_privado.roles_administrativos(codigo);
ALTER TABLE admin_privado.solicitudes_alta_administrativa
  ADD CONSTRAINT solicitudes_alta_administrativa_solicitado_por_uid_fkey FOREIGN KEY (solicitado_por_uid) REFERENCES admin_privado.administradores(usuario_uid);
ALTER TABLE admin_privado.solicitudes_criticas
  ADD CONSTRAINT solicitudes_criticas_resuelto_por_uid_fkey FOREIGN KEY (resuelto_por_uid) REFERENCES admin_privado.administradores(usuario_uid);
ALTER TABLE admin_privado.solicitudes_criticas
  ADD CONSTRAINT solicitudes_criticas_solicitado_por_uid_fkey FOREIGN KEY (solicitado_por_uid) REFERENCES admin_privado.administradores(usuario_uid);
ALTER TABLE admin_privado.solicitudes_informacion
  ADD CONSTRAINT solicitudes_informacion_resuelto_por_uid_fkey FOREIGN KEY (resuelto_por_uid) REFERENCES admin_privado.administradores(usuario_uid);
ALTER TABLE admin_privado.solicitudes_informacion
  ADD CONSTRAINT solicitudes_informacion_rol_solicitante_fkey FOREIGN KEY (rol_solicitante) REFERENCES admin_privado.roles_administrativos(codigo);
ALTER TABLE admin_privado.solicitudes_informacion
  ADD CONSTRAINT solicitudes_informacion_solicitado_por_uid_fkey FOREIGN KEY (solicitado_por_uid) REFERENCES admin_privado.administradores(usuario_uid);

-- Los índices de las restricciones PRIMARY KEY y UNIQUE se crean con ellas.
CREATE UNIQUE INDEX administrador_titular_unico ON admin_privado.administradores USING btree (es_titular) WHERE (es_titular = true);

CREATE INDEX auditoria_actor_idx ON admin_privado.auditoria_administrativa USING btree (actor_uid, creado_en DESC);

CREATE INDEX auditoria_fecha_id_idx ON admin_privado.auditoria_administrativa USING btree (creado_en DESC, id DESC);

CREATE INDEX auditoria_objetivo_idx ON admin_privado.auditoria_administrativa USING btree (objetivo_uid, creado_en DESC);

CREATE INDEX ayuda_eventos_reporte_idx ON admin_privado.ayuda_eventos USING btree (reporte_id, creado_en, id);

CREATE INDEX ayuda_eventos_tipo_fecha_idx ON admin_privado.ayuda_eventos USING btree (evento, creado_en);

CREATE INDEX ayuda_mensajes_frecuencia_idx ON admin_privado.ayuda_mensajes USING btree (reporte_id, autor_uid, creado_en DESC);

CREATE INDEX ayuda_mensajes_reporte_idx ON admin_privado.ayuda_mensajes USING btree (reporte_id, creado_en, id);

CREATE INDEX ayuda_reportes_asignado_idx ON admin_privado.ayuda_reportes USING btree (asignado_a_uid, actualizado_en DESC, id DESC);

CREATE INDEX ayuda_reportes_categoria_idx ON admin_privado.ayuda_reportes USING btree (categoria, estado);

CREATE INDEX ayuda_reportes_creacion_idx ON admin_privado.ayuda_reportes USING btree (creado_en);

CREATE INDEX ayuda_reportes_estado_idx ON admin_privado.ayuda_reportes USING btree (estado, actualizado_en DESC, id DESC);

CREATE INDEX ayuda_reportes_estudiante_idx ON admin_privado.ayuda_reportes USING btree (estudiante_uid, creado_en DESC, id DESC);

CREATE INDEX ayuda_reportes_fecha_idx ON admin_privado.ayuda_reportes USING btree (actualizado_en DESC, id DESC);

CREATE INDEX ayuda_reportes_prioridad_idx ON admin_privado.ayuda_reportes USING btree (prioridad, estado);

CREATE UNIQUE INDEX alta_correo_pendiente_unico ON admin_privado.solicitudes_alta_administrativa USING btree (correo) WHERE (estado = 'pendiente'::text);

CREATE UNIQUE INDEX solicitud_global_abierta_unica ON admin_privado.solicitudes_criticas USING btree ((
CASE
    WHEN (accion = ANY (ARRAY['mantenimiento.activar'::text, 'mantenimiento.desactivar'::text])) THEN 'mantenimiento'::text
    ELSE 'notificaciones.masivas'::text
END)) WHERE ((objetivo_uid IS NULL) AND (estado = ANY (ARRAY['pendiente'::text, 'aprobada'::text])));

CREATE UNIQUE INDEX solicitud_usuario_abierta_unica ON admin_privado.solicitudes_criticas USING btree (objetivo_uid) WHERE ((objetivo_uid IS NOT NULL) AND (estado = ANY (ARRAY['pendiente'::text, 'aprobada'::text])));

CREATE INDEX solicitudes_criticas_estado_idx ON admin_privado.solicitudes_criticas USING btree (estado, creado_en DESC, id DESC);

CREATE INDEX solicitudes_criticas_solicitante_idx ON admin_privado.solicitudes_criticas USING btree (solicitado_por_uid, creado_en DESC, id DESC);

CREATE INDEX informacion_estado_fecha_idx ON admin_privado.solicitudes_informacion USING btree (estado, creado_en DESC, id DESC);

CREATE INDEX informacion_fecha_idx ON admin_privado.solicitudes_informacion USING btree (creado_en DESC, id DESC);

CREATE UNIQUE INDEX informacion_pendiente_unica ON admin_privado.solicitudes_informacion USING btree (solicitado_por_uid, lower(btrim(titulo))) WHERE (estado = 'pendiente'::text);

CREATE INDEX informacion_solicitante_fecha_idx ON admin_privado.solicitudes_informacion USING btree (solicitado_por_uid, creado_en DESC, id DESC);

ALTER TABLE admin_privado.administradores ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.auditoria_administrativa ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.ayuda_eventos ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.ayuda_mensajes ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.ayuda_reportes ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.permisos_administrativos ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.roles_administrativos ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.roles_permisos ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.solicitudes_alta_administrativa ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.solicitudes_criticas ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_privado.solicitudes_informacion ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA admin_privado FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION admin_privado.tiene_permiso(p_permiso text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
    SELECT
        COALESCE(
            public.is_educflow_firebase_user(),
            false
        )
        AND EXISTS (
            SELECT 1
            FROM admin_privado.administradores a

            JOIN admin_privado.roles_permisos rp
                ON rp.rol = a.rol

            JOIN admin_privado.permisos_administrativos p
                ON p.codigo = rp.permiso

            WHERE a.usuario_uid =
                public.current_firebase_uid()

              AND a.estado = 'activo'
              AND p.codigo = p_permiso

              AND (
                  p.solo_titular = false
                  OR a.es_titular = true
              )
        );
$function$;

CREATE FUNCTION admin_privado.exigir_permiso(p_permiso text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN

    IF admin_privado.tiene_permiso(p_permiso)
        IS NOT TRUE
    THEN
        RAISE EXCEPTION
            'Permiso administrativo denegado'
            USING ERRCODE = '42501';
    END IF;

END;
$function$;

CREATE FUNCTION admin_privado.exigir_estudiante_ayuda()
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE

    v_uid text;

BEGIN

    -- Verificar autenticacion valida de Firebase

    IF public.is_educflow_firebase_user()
        IS DISTINCT FROM true
    THEN

        RAISE EXCEPTION
            'Autenticacion requerida'
            USING ERRCODE = '42501';

    END IF;


    v_uid := public.current_firebase_uid();


    IF v_uid IS NULL

       OR char_length(btrim(v_uid))
          NOT BETWEEN 1 AND 128

    THEN

        RAISE EXCEPTION
            'Identidad de usuario invalida'
            USING ERRCODE = '42501';

    END IF;


    -- Impedir que una cuenta administrativa
    -- se comporte como una cuenta estudiantil

    IF EXISTS (

        SELECT 1

        FROM admin_privado.administradores

        WHERE usuario_uid = v_uid

    ) THEN

        RAISE EXCEPTION
            'Esta funcion es exclusiva de estudiantes'
            USING ERRCODE = '42501';

    END IF;


    RETURN v_uid;

END;
$function$;

CREATE FUNCTION admin_privado.proteger_titular()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
    IF TG_OP = 'DELETE' THEN

        IF OLD.es_titular THEN
            RAISE EXCEPTION
                'No se puede eliminar al titular del sistema'
                USING ERRCODE = '42501';
        END IF;

        RETURN OLD;
    END IF;

    IF NEW.usuario_uid IS DISTINCT FROM OLD.usuario_uid THEN
        RAISE EXCEPTION
            'No se puede modificar el UID administrativo'
            USING ERRCODE = '42501';
    END IF;

    IF NEW.es_titular IS DISTINCT FROM OLD.es_titular THEN
        RAISE EXCEPTION
            'No se puede modificar la titularidad'
            USING ERRCODE = '42501';
    END IF;

    NEW.actualizado_en := now();

    RETURN NEW;
END;
$function$;

CREATE FUNCTION admin_privado.ayuda_registrar_mensaje(p_reporte_id uuid, p_contenido text, p_es_administrador boolean, p_solicita_respuesta boolean, p_mensaje_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE

    v_uid text;

    v_tipo_autor text;

    v_contenido text;

    v_fecha timestamptz;

    v_estado_nuevo text;

    v_mensaje_id uuid;

    v_reporte
        admin_privado.ayuda_reportes%ROWTYPE;

    v_mensaje
        admin_privado.ayuda_mensajes%ROWTYPE;

BEGIN

    -- 5. Verificar identidad y permisos

    IF p_es_administrador THEN

        PERFORM admin_privado.exigir_permiso(
            'ayuda.gestionar'
        );

        v_uid := public.current_firebase_uid();

        v_tipo_autor := 'administrador';

    ELSE

        v_uid :=
            admin_privado.exigir_estudiante_ayuda();

        v_tipo_autor := 'estudiante';

    END IF;


    -- 6. Validar parametros

    IF p_reporte_id IS NULL THEN

        RAISE EXCEPTION
            'Identificador de reporte obligatorio'
            USING ERRCODE = '22023';

    END IF;


    IF p_solicita_respuesta IS NULL

       OR (
           p_solicita_respuesta
           AND NOT p_es_administrador
       )

    THEN

        RAISE EXCEPTION
            'Solicitud de respuesta invalida'
            USING ERRCODE = '22023';

    END IF;


    v_contenido :=
        btrim(p_contenido, E' \t\n\r');


    IF v_contenido IS NULL

       OR char_length(v_contenido)
          NOT BETWEEN 1 AND 5000

    THEN

        RAISE EXCEPTION
            'Contenido del mensaje invalido'
            USING ERRCODE = '22023';

    END IF;


    -- 7. Bloquear reporte durante la operacion
    -- Un estudiante solo puede acceder a reportes propios

    SELECT *

    INTO v_reporte

    FROM admin_privado.ayuda_reportes

    WHERE id = p_reporte_id

      AND (
          p_es_administrador
          OR estudiante_uid = v_uid
      )

    FOR UPDATE;


    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Reporte no encontrado'
            USING ERRCODE = 'P0002';

    END IF;


    -- 8. Verificar nuevamente permisos

    IF p_es_administrador THEN

        PERFORM 1

        FROM admin_privado.administradores

        WHERE usuario_uid = v_uid

        FOR SHARE;


        PERFORM admin_privado.exigir_permiso(
            'ayuda.gestionar'
        );

    ELSE

        v_uid :=
            admin_privado.exigir_estudiante_ayuda();

    END IF;


    -- 9. Prevenir mensajes duplicados ante reintentos

    v_mensaje_id := COALESCE(
        p_mensaje_id,
        gen_random_uuid()
    );


    SELECT *

    INTO v_mensaje

    FROM admin_privado.ayuda_mensajes

    WHERE id = v_mensaje_id;


    IF FOUND THEN

        IF v_mensaje.reporte_id = p_reporte_id

           AND v_mensaje.autor_uid = v_uid

           AND v_mensaje.tipo_autor = v_tipo_autor

           AND v_mensaje.contenido = v_contenido

           AND v_mensaje.solicita_respuesta =
               p_solicita_respuesta

        THEN

            RETURN jsonb_build_object(

                'exito', true,

                'mensaje_id', v_mensaje.id,

                'reporte_id', p_reporte_id,

                'estado', v_reporte.estado,

                'creado_en', v_mensaje.creado_en,

                'reintento', true

            );

        END IF;


        RAISE EXCEPTION
            'Identificador de mensaje no disponible'
            USING ERRCODE = '23505';

    END IF;


    -- 10. Impedir nuevos mensajes en reportes finalizados

    IF v_reporte.estado IN (
        'resuelto',
        'cerrado'
    ) THEN

        RAISE EXCEPTION
            'El reporte debe reabrirse para continuar'
            USING ERRCODE = '22023';

    END IF;


    -- Soporte debe iniciar la revision antes de responder

    IF p_es_administrador

       AND v_reporte.estado = 'abierto'

    THEN

        RAISE EXCEPTION
            'Debe iniciar la revision antes de responder'
            USING ERRCODE = '22023';

    END IF;


    -- 11. Limitar frecuencia de mensajes

    v_fecha := GREATEST(

        clock_timestamp(),

        v_reporte.actualizado_en

    );


    IF (

        SELECT count(*)

        FROM admin_privado.ayuda_mensajes

        WHERE reporte_id = p_reporte_id

          AND autor_uid = v_uid

          AND creado_en >
              v_fecha - interval '1 minute'

    ) >= 20 THEN

        RAISE EXCEPTION
            'Limite temporal de mensajes alcanzado'
            USING ERRCODE = 'PT429';

    END IF;


    -- 12. Determinar nuevo estado del reporte

    v_estado_nuevo := v_reporte.estado;


    IF p_es_administrador

       AND p_solicita_respuesta

    THEN

        v_estado_nuevo := 'esperando_respuesta';


    ELSIF NOT p_es_administrador

       AND v_reporte.estado = 'esperando_respuesta'

    THEN

        v_estado_nuevo := 'en_revision';

    END IF;


    -- 13. Registrar mensaje

    INSERT INTO admin_privado.ayuda_mensajes (

        id,

        reporte_id,

        autor_uid,

        tipo_autor,

        contenido,

        solicita_respuesta,

        creado_en

    )
    VALUES (

        v_mensaje_id,

        p_reporte_id,

        v_uid,

        v_tipo_autor,

        v_contenido,

        p_solicita_respuesta,

        v_fecha

    )

    ON CONFLICT (id) DO NOTHING

    RETURNING * INTO v_mensaje;


    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Identificador de mensaje no disponible'
            USING ERRCODE = '23505';

    END IF;


    -- 14. Actualizar reporte

    UPDATE admin_privado.ayuda_reportes

    SET

        estado = v_estado_nuevo,

        actualizado_en = v_fecha

    WHERE id = p_reporte_id;


    -- 15. Registrar evento del mensaje
    -- No duplicar el contenido de la conversacion

    INSERT INTO admin_privado.ayuda_eventos (

        reporte_id,

        actor_uid,

        tipo_actor,

        evento,

        datos_anteriores,

        datos_nuevos,

        creado_en

    )
    VALUES (

        p_reporte_id,

        v_uid,

        v_tipo_autor,

        'mensaje_enviado',

        '{}'::jsonb,

        jsonb_build_object(

            'mensaje_id', v_mensaje.id,

            'solicita_respuesta',
                p_solicita_respuesta

        ),

        v_fecha

    );


    -- 16. Registrar transicion automatica de estado

    IF v_estado_nuevo <> v_reporte.estado THEN

        INSERT INTO admin_privado.ayuda_eventos (

            reporte_id,

            actor_uid,

            tipo_actor,

            evento,

            motivo,

            datos_anteriores,

            datos_nuevos,

            creado_en

        )
        VALUES (

            p_reporte_id,

            v_uid,

            v_tipo_autor,

            'cambio_estado',

            CASE

                WHEN p_es_administrador

                THEN 'Soporte solicita informacion adicional'

                ELSE 'El estudiante respondio a soporte'

            END,

            jsonb_build_object(
                'estado', v_reporte.estado
            ),

            jsonb_build_object(

                'estado', v_estado_nuevo,

                'mensaje_id', v_mensaje.id

            ),

            v_fecha

        );

    END IF;


    -- 17. Devolver confirmacion

    RETURN jsonb_build_object(

        'exito', true,

        'mensaje_id', v_mensaje.id,

        'reporte_id', p_reporte_id,

        'tipo_autor', v_tipo_autor,

        'estado', v_estado_nuevo,

        'creado_en', v_mensaje.creado_en,

        'reintento', false

    );

END;
$function$;

CREATE FUNCTION admin_privado.ayuda_cambiar_ciclo(p_reporte_id uuid, p_accion text, p_detalle text, p_es_administrador boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE

    v_uid text;
    v_tipo_actor text;
    v_detalle text;
    v_evento text;
    v_fecha timestamptz;

    v_resultado_mensaje jsonb;
    v_mensaje_id uuid;

    v_anterior admin_privado.ayuda_reportes%ROWTYPE;
    v_nuevo admin_privado.ayuda_reportes%ROWTYPE;

BEGIN

    -- 3. Verificar identidad y permisos

    IF p_es_administrador IS NULL THEN
        RAISE EXCEPTION 'Tipo de actor invalido'
            USING ERRCODE = '22023';
    END IF;

    IF p_es_administrador THEN

        PERFORM admin_privado.exigir_permiso(
            'ayuda.gestionar'
        );

        v_uid := public.current_firebase_uid();
        v_tipo_actor := 'administrador';

    ELSE

        v_uid :=
            admin_privado.exigir_estudiante_ayuda();

        v_tipo_actor := 'estudiante';

    END IF;


    -- 4. Validar accion

    IF p_reporte_id IS NULL THEN
        RAISE EXCEPTION 'Identificador obligatorio'
            USING ERRCODE = '22023';
    END IF;

    IF p_accion IS NULL
       OR p_accion NOT IN (
           'resolver',
           'cerrar',
           'reabrir'
       )
    THEN
        RAISE EXCEPTION 'Accion de reporte invalida'
            USING ERRCODE = '22023';
    END IF;

    IF p_accion = 'resolver'
       AND NOT p_es_administrador
    THEN
        RAISE EXCEPTION
            'Solo soporte puede resolver reportes'
            USING ERRCODE = '42501';
    END IF;


    -- 5. Validar contenido

    v_detalle :=
        NULLIF(btrim(p_detalle, E' \t\n\r'), '');

    IF p_accion = 'resolver' THEN

        IF v_detalle IS NULL
           OR char_length(v_detalle)
              NOT BETWEEN 5 AND 5000
        THEN
            RAISE EXCEPTION 'Debe proporcionar una solucion'
                USING ERRCODE = '22023';
        END IF;

    ELSIF p_accion = 'reabrir' THEN

        IF v_detalle IS NULL
           OR char_length(v_detalle)
              NOT BETWEEN 5 AND 2000
        THEN
            RAISE EXCEPTION 'Motivo de reapertura obligatorio'
                USING ERRCODE = '22023';
        END IF;

    ELSE

        IF v_detalle IS NOT NULL
           AND char_length(v_detalle)
               NOT BETWEEN 5 AND 2000
        THEN
            RAISE EXCEPTION 'Motivo de cierre invalido'
                USING ERRCODE = '22023';
        END IF;

        v_detalle := COALESCE(
            v_detalle,
            'Cierre de reporte resuelto'
        );

    END IF;


    -- 6. Bloquear reporte y verificar propiedad

    SELECT *
    INTO v_anterior
    FROM admin_privado.ayuda_reportes
    WHERE id = p_reporte_id
      AND (
          p_es_administrador
          OR estudiante_uid = v_uid
      )
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Reporte no encontrado'
            USING ERRCODE = 'P0002';
    END IF;


    -- 7. Verificar nuevamente autoridad

    IF p_es_administrador THEN

        PERFORM 1
        FROM admin_privado.administradores
        WHERE usuario_uid = v_uid
        FOR SHARE;

        PERFORM admin_privado.exigir_permiso(
            'ayuda.gestionar'
        );

    ELSE

        v_uid :=
            admin_privado.exigir_estudiante_ayuda();

    END IF;


    v_nuevo := v_anterior;


    -- 8. Resolver reporte

    IF p_accion = 'resolver' THEN

        IF v_anterior.estado NOT IN (
            'en_revision',
            'esperando_respuesta'
        ) THEN
            RAISE EXCEPTION
                'El reporte debe estar en atencion'
                USING ERRCODE = '22023';
        END IF;


        -- Registrar solucion como mensaje de soporte
        -- utilizando el motor existente

        v_resultado_mensaje :=
            admin_privado.ayuda_registrar_mensaje(
                p_reporte_id,
                v_detalle,
                true,
                false,
                gen_random_uuid()
            );

        v_mensaje_id :=
            (v_resultado_mensaje->>'mensaje_id')::uuid;


        -- Obtener la fecha actualizada por el mensaje

        SELECT *
        INTO v_nuevo
        FROM admin_privado.ayuda_reportes
        WHERE id = p_reporte_id;

        v_fecha := GREATEST(
            clock_timestamp(),
            v_nuevo.actualizado_en
        );

        v_nuevo.estado := 'resuelto';
        v_nuevo.resuelto_por_uid := v_uid;
        v_nuevo.resuelto_en := v_fecha;
        v_nuevo.cerrado_en := NULL;

        v_evento := 'resolucion';


    -- 9. Cerrar reporte resuelto

    ELSIF p_accion = 'cerrar' THEN

        IF v_anterior.estado <> 'resuelto' THEN
            RAISE EXCEPTION
                'Solo se pueden cerrar reportes resueltos'
                USING ERRCODE = '22023';
        END IF;

        v_fecha := GREATEST(
            clock_timestamp(),
            v_anterior.actualizado_en,
            v_anterior.resuelto_en
        );

        v_nuevo.estado := 'cerrado';
        v_nuevo.cerrado_en := v_fecha;

        v_evento := 'cierre';


    -- 10. Reabrir reporte

    ELSIF p_accion = 'reabrir' THEN

        IF v_anterior.estado NOT IN (
            'resuelto',
            'cerrado'
        ) THEN
            RAISE EXCEPTION
                'El reporte no admite reapertura'
                USING ERRCODE = '22023';
        END IF;


        -- Limite de siete dias para estudiantes
        -- en reportes previamente cerrados

        IF NOT p_es_administrador
           AND v_anterior.estado = 'cerrado'
           AND clock_timestamp() >
               v_anterior.cerrado_en + interval '7 days'
        THEN
            RAISE EXCEPTION
                'Plazo de reapertura finalizado'
                USING ERRCODE = '22023';
        END IF;


        v_fecha := GREATEST(
            clock_timestamp(),
            v_anterior.actualizado_en
        );

        v_nuevo.estado := 'abierto';

        -- Reiniciar asignacion y resolucion actual
        -- conservando el historial anterior

        v_nuevo.asignado_a_uid := NULL;
        v_nuevo.resuelto_por_uid := NULL;
        v_nuevo.resuelto_en := NULL;
        v_nuevo.cerrado_en := NULL;

        v_evento := 'reapertura';

    END IF;


    -- 11. Guardar nuevo estado

    UPDATE admin_privado.ayuda_reportes

    SET

        estado = v_nuevo.estado,

        asignado_a_uid =
            v_nuevo.asignado_a_uid,

        resuelto_por_uid =
            v_nuevo.resuelto_por_uid,

        resuelto_en = v_nuevo.resuelto_en,

        cerrado_en = v_nuevo.cerrado_en,

        actualizado_en = v_fecha

    WHERE id = p_reporte_id

    RETURNING * INTO v_nuevo;


    -- 12. Registrar historial de la operacion

    INSERT INTO admin_privado.ayuda_eventos (

        reporte_id,
        actor_uid,
        tipo_actor,
        evento,
        motivo,
        datos_anteriores,
        datos_nuevos,
        creado_en

    )
    VALUES (

        p_reporte_id,
        v_uid,
        v_tipo_actor,
        v_evento,

        CASE
            WHEN p_accion = 'resolver'
            THEN 'Solucion comunicada mediante soporte'
            ELSE v_detalle
        END,

        jsonb_build_object(

            'estado',
                v_anterior.estado,

            'asignado_a_uid',
                v_anterior.asignado_a_uid,

            'resuelto_por_uid',
                v_anterior.resuelto_por_uid,

            'resuelto_en',
                v_anterior.resuelto_en,

            'cerrado_en',
                v_anterior.cerrado_en

        ),

        jsonb_build_object(

            'estado',
                v_nuevo.estado,

            'asignado_a_uid',
                v_nuevo.asignado_a_uid,

            'resuelto_por_uid',
                v_nuevo.resuelto_por_uid,

            'resuelto_en',
                v_nuevo.resuelto_en,

            'cerrado_en',
                v_nuevo.cerrado_en,

            'mensaje_solucion_id',
                v_mensaje_id

        ),

        v_fecha

    );


    -- 13. Devolver resultado sin revelar
    -- identidades administrativas

    RETURN jsonb_build_object(

        'exito', true,

        'reporte_id', v_nuevo.id,

        'evento', v_evento,

        'estado', v_nuevo.estado,

        'mensaje_solucion_id', v_mensaje_id,

        'resuelto_en', v_nuevo.resuelto_en,

        'cerrado_en', v_nuevo.cerrado_en,

        'actualizado_en', v_nuevo.actualizado_en

    );

END;
$function$;

CREATE FUNCTION public.admin_ayuda_consultar_reportes(p_estado text DEFAULT NULL::text, p_prioridad text DEFAULT NULL::text, p_categoria text DEFAULT NULL::text, p_asignacion text DEFAULT 'todos'::text, p_limite integer DEFAULT 50, p_antes_en timestamp with time zone DEFAULT NULL::timestamp with time zone, p_antes_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

BEGIN

    -- Verificar permiso de gestion del Centro de Ayuda

    PERFORM admin_privado.exigir_permiso(
        'ayuda.gestionar'
    );

    v_actor_uid := public.current_firebase_uid();


    -- Validar estado

    IF p_estado IS NOT NULL
       AND p_estado NOT IN (
           'abierto',
           'en_revision',
           'esperando_respuesta',
           'resuelto',
           'cerrado'
       )
    THEN
        RAISE EXCEPTION 'Estado de reporte invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar prioridad

    IF p_prioridad IS NOT NULL
       AND p_prioridad NOT IN (
           'baja',
           'media',
           'alta',
           'critica'
       )
    THEN
        RAISE EXCEPTION 'Prioridad invalida'
            USING ERRCODE = '22023';
    END IF;


    -- Validar categoria

    IF p_categoria IS NOT NULL
       AND p_categoria NOT IN (
           'cuenta_acceso',
           'malla_curricular',
           'horario_academico',
           'calendario_tareas',
           'inteligencia_artificial',
           'notificaciones',
           'interfaz_rendimiento',
           'sugerencias',
           'otros'
       )
    THEN
        RAISE EXCEPTION 'Categoria invalida'
            USING ERRCODE = '22023';
    END IF;


    -- Validar filtro de asignacion

    IF p_asignacion IS NULL
       OR p_asignacion NOT IN (
           'todos',
           'mios',
           'sin_asignar'
       )
    THEN
        RAISE EXCEPTION 'Filtro de asignacion invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar paginacion

    IF p_limite IS NULL
       OR p_limite NOT BETWEEN 1 AND 100
    THEN
        RAISE EXCEPTION 'Limite de resultados invalido'
            USING ERRCODE = '22023';
    END IF;

    IF (p_antes_en IS NULL)
        <> (p_antes_id IS NULL)
    THEN
        RAISE EXCEPTION 'Cursor incompleto'
            USING ERRCODE = '22023';
    END IF;


    -- Consultar reportes autorizados

    RETURN (

        WITH candidatos AS (

            SELECT

                r.id,
                r.estudiante_uid,
                COALESCE(
                    NULLIF(btrim(u.nombre), ''),
                    'Estudiante'
                ) AS estudiante_nombre,

                r.categoria,
                r.titulo,
                r.prioridad,
                r.estado,

                r.asignado_a_uid,
                asignado.nombre AS asignado_a_nombre,

                r.resuelto_por_uid,
                responsable.nombre AS resuelto_por_nombre,

                r.creado_en,
                r.actualizado_en,
                r.resuelto_en,
                r.cerrado_en

            FROM admin_privado.ayuda_reportes r

            LEFT JOIN public.usuarios u
                ON u.uid = r.estudiante_uid

            LEFT JOIN admin_privado.administradores asignado
                ON asignado.usuario_uid = r.asignado_a_uid

            LEFT JOIN admin_privado.administradores responsable
                ON responsable.usuario_uid = r.resuelto_por_uid

            WHERE (
                p_estado IS NULL
                OR r.estado = p_estado
            )

            AND (
                p_prioridad IS NULL
                OR r.prioridad = p_prioridad
            )

            AND (
                p_categoria IS NULL
                OR r.categoria = p_categoria
            )

            AND (
                p_asignacion = 'todos'

                OR (
                    p_asignacion = 'mios'
                    AND r.asignado_a_uid = v_actor_uid
                )

                OR (
                    p_asignacion = 'sin_asignar'
                    AND r.asignado_a_uid IS NULL
                )
            )

            AND (
                p_antes_en IS NULL
                OR (r.creado_en, r.id)
                    < (p_antes_en, p_antes_id)
            )

            ORDER BY r.creado_en DESC, r.id DESC

            LIMIT (p_limite + 1)

        ),

        pagina AS (

            SELECT *
            FROM candidatos
            ORDER BY creado_en DESC, id DESC
            LIMIT p_limite

        )

        SELECT jsonb_build_object(

            'alcance', 'todos',

            'reportes', (

                SELECT COALESCE(
                    jsonb_agg(
                        to_jsonb(p)
                        ORDER BY p.creado_en DESC, p.id DESC
                    ),
                    '[]'::jsonb
                )

                FROM pagina p

            ),

            'hay_mas', (

                SELECT count(*) > p_limite
                FROM candidatos

            ),

            'siguiente_cursor',

                CASE
                    WHEN (
                        SELECT count(*) > p_limite
                        FROM candidatos
                    )
                    THEN (

                        SELECT jsonb_build_object(
                            'antes_en', creado_en,
                            'antes_id', id
                        )

                        FROM pagina
                        ORDER BY creado_en ASC, id ASC
                        LIMIT 1

                    )
                    ELSE NULL
                END

        )

    );

END;
$function$;

CREATE FUNCTION public.admin_ayuda_enviar_mensaje(p_reporte_id uuid, p_contenido text, p_solicita_respuesta boolean DEFAULT false, p_mensaje_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

    RETURN admin_privado.ayuda_registrar_mensaje(

        p_reporte_id,

        p_contenido,

        true,

        p_solicita_respuesta,

        p_mensaje_id

    );

END;
$function$;

CREATE FUNCTION public.admin_ayuda_gestionar_reporte(p_reporte_id uuid, p_accion text, p_motivo text, p_valor text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

    v_destino text;

    v_evento text;

    v_fecha timestamptz;

    v_anterior admin_privado.ayuda_reportes%ROWTYPE;

    v_nuevo admin_privado.ayuda_reportes%ROWTYPE;

BEGIN

    -- 4. Verificar autoridad administrativa

    PERFORM admin_privado.exigir_permiso(
        'ayuda.gestionar'
    );

    v_actor_uid := public.current_firebase_uid();


    -- 5. Validar parametros

    IF p_reporte_id IS NULL THEN

        RAISE EXCEPTION 'Identificador obligatorio'
            USING ERRCODE = '22023';

    END IF;


    IF p_accion IS NULL

       OR p_accion NOT IN (
           'asignar',
           'desasignar',
           'cambiar_prioridad',
           'cambiar_categoria',
           'iniciar_revision'
       )

    THEN

        RAISE EXCEPTION 'Accion de gestion invalida'
            USING ERRCODE = '22023';

    END IF;


    IF p_motivo IS NULL

       OR char_length(btrim(p_motivo))
          NOT BETWEEN 5 AND 2000

    THEN

        RAISE EXCEPTION 'Debe indicar un motivo valido'
            USING ERRCODE = '22023';

    END IF;


    -- 6. Bloquear reporte durante la operacion

    SELECT *

    INTO v_anterior

    FROM admin_privado.ayuda_reportes

    WHERE id = p_reporte_id

    FOR UPDATE;


    IF NOT FOUND THEN

        RAISE EXCEPTION 'Reporte no encontrado'
            USING ERRCODE = 'P0002';

    END IF;


    -- Impedir cambios sobre reportes finalizados

    IF v_anterior.estado IN (
        'resuelto',
        'cerrado'
    ) THEN

        RAISE EXCEPTION
            'El reporte debe reabrirse antes de gestionarlo'
            USING ERRCODE = '22023';

    END IF;


    -- 7. Identificar posible nuevo responsable

    IF p_accion = 'asignar' THEN

        v_destino := NULLIF(btrim(p_valor), '');

        IF v_destino IS NULL THEN

            RAISE EXCEPTION
                'Debe indicar un administrador responsable'
                USING ERRCODE = '22023';

        END IF;

    END IF;


    -- 8. Proteger contra cambios simultaneos
    -- en permisos o estado de administradores

    PERFORM a.usuario_uid

    FROM admin_privado.administradores a

    WHERE a.usuario_uid IN (

        v_actor_uid,

        v_destino,

        v_anterior.asignado_a_uid

    )

    ORDER BY a.usuario_uid

    FOR SHARE;


    PERFORM admin_privado.exigir_permiso(
        'ayuda.gestionar'
    );


    -- Copiar estado anterior

    v_nuevo := v_anterior;


    -- 9. Asignar o reasignar reporte

    IF p_accion = 'asignar' THEN

        IF NOT EXISTS (

            SELECT 1

            FROM admin_privado.administradores a

            JOIN admin_privado.roles_permisos rp
                ON rp.rol = a.rol

            JOIN admin_privado.permisos_administrativos p
                ON p.codigo = rp.permiso

            WHERE a.usuario_uid = v_destino

              AND a.estado = 'activo'

              AND p.codigo = 'ayuda.gestionar'

              AND (
                  p.solo_titular = false
                  OR a.es_titular = true
              )

        ) THEN

            RAISE EXCEPTION
                'El administrador no esta autorizado para soporte'
                USING ERRCODE = '42501';

        END IF;


        IF v_anterior.asignado_a_uid = v_destino THEN

            RAISE EXCEPTION
                'El reporte ya tiene este responsable'
                USING ERRCODE = '22023';

        END IF;


        v_evento := CASE

            WHEN v_anterior.asignado_a_uid IS NULL
            THEN 'asignacion'

            ELSE 'reasignacion'

        END;


        v_nuevo.asignado_a_uid := v_destino;


    -- 10. Retirar asignacion

    ELSIF p_accion = 'desasignar' THEN

        IF p_valor IS NOT NULL THEN

            RAISE EXCEPTION
                'La accion no admite un valor adicional'
                USING ERRCODE = '22023';

        END IF;


        IF v_anterior.asignado_a_uid IS NULL THEN

            RAISE EXCEPTION
                'El reporte no tiene responsable asignado'
                USING ERRCODE = '22023';

        END IF;


        v_nuevo.asignado_a_uid := NULL;

        v_evento := 'desasignacion';


    -- 11. Cambiar prioridad

    ELSIF p_accion = 'cambiar_prioridad' THEN

        IF p_valor IS NULL

           OR p_valor NOT IN (
               'baja',
               'media',
               'alta',
               'critica'
           )

        THEN

            RAISE EXCEPTION 'Prioridad invalida'
                USING ERRCODE = '22023';

        END IF;


        IF v_anterior.prioridad = p_valor THEN

            RAISE EXCEPTION
                'El reporte ya tiene esta prioridad'
                USING ERRCODE = '22023';

        END IF;


        v_nuevo.prioridad := p_valor;

        v_evento := 'cambio_prioridad';


    -- 12. Cambiar categoria

    ELSIF p_accion = 'cambiar_categoria' THEN

        IF p_valor IS NULL

           OR p_valor NOT IN (
               'cuenta_acceso',
               'malla_curricular',
               'horario_academico',
               'calendario_tareas',
               'inteligencia_artificial',
               'notificaciones',
               'interfaz_rendimiento',
               'sugerencias',
               'otros'
           )

        THEN

            RAISE EXCEPTION 'Categoria invalida'
                USING ERRCODE = '22023';

        END IF;


        IF v_anterior.categoria = p_valor THEN

            RAISE EXCEPTION
                'El reporte ya tiene esta categoria'
                USING ERRCODE = '22023';

        END IF;


        v_nuevo.categoria := p_valor;

        v_evento := 'cambio_categoria';


    -- 13. Iniciar revision del reporte

    ELSIF p_accion = 'iniciar_revision' THEN

        IF p_valor IS NOT NULL THEN

            RAISE EXCEPTION
                'La accion no admite un valor adicional'
                USING ERRCODE = '22023';

        END IF;


        IF v_anterior.estado <> 'abierto' THEN

            RAISE EXCEPTION
                'El reporte no admite esta transicion'
                USING ERRCODE = '22023';

        END IF;


        -- Exigir un responsable activo y autorizado

        IF NOT EXISTS (

            SELECT 1

            FROM admin_privado.administradores a

            JOIN admin_privado.roles_permisos rp
                ON rp.rol = a.rol

            JOIN admin_privado.permisos_administrativos p
                ON p.codigo = rp.permiso

            WHERE a.usuario_uid =
                v_anterior.asignado_a_uid

              AND a.estado = 'activo'

              AND p.codigo = 'ayuda.gestionar'

              AND (
                  p.solo_titular = false
                  OR a.es_titular = true
              )

        ) THEN

            RAISE EXCEPTION
                'Debe asignar un responsable autorizado'
                USING ERRCODE = '22023';

        END IF;


        v_nuevo.estado := 'en_revision';

        v_evento := 'cambio_estado';

    END IF;


    -- 14. Guardar modificacion

    v_fecha := GREATEST(
        clock_timestamp(),
        v_anterior.actualizado_en
    );

    UPDATE admin_privado.ayuda_reportes

    SET

        asignado_a_uid = v_nuevo.asignado_a_uid,

        prioridad = v_nuevo.prioridad,

        categoria = v_nuevo.categoria,

        estado = v_nuevo.estado,

        actualizado_en = v_fecha

    WHERE id = p_reporte_id

    RETURNING * INTO v_nuevo;


    -- 15. Registrar historial de atencion

    INSERT INTO admin_privado.ayuda_eventos (

        reporte_id,

        actor_uid,

        tipo_actor,

        evento,

        motivo,

        datos_anteriores,

        datos_nuevos,

        creado_en

    )
    VALUES (

        p_reporte_id,

        v_actor_uid,

        'administrador',

        v_evento,

        btrim(p_motivo),

        jsonb_build_object(

            'asignado_a_uid',
                v_anterior.asignado_a_uid,

            'prioridad',
                v_anterior.prioridad,

            'categoria',
                v_anterior.categoria,

            'estado',
                v_anterior.estado

        ),

        jsonb_build_object(

            'asignado_a_uid',
                v_nuevo.asignado_a_uid,

            'prioridad',
                v_nuevo.prioridad,

            'categoria',
                v_nuevo.categoria,

            'estado',
                v_nuevo.estado

        ),

        v_fecha

    );


    -- 16. Devolver resultado

    RETURN jsonb_build_object(

        'exito', true,

        'reporte_id', v_nuevo.id,

        'evento', v_evento,

        'asignado_a_uid',
            v_nuevo.asignado_a_uid,

        'prioridad', v_nuevo.prioridad,

        'categoria', v_nuevo.categoria,

        'estado', v_nuevo.estado,

        'actualizado_en',
            v_nuevo.actualizado_en

    );

END;
$function$;

CREATE FUNCTION public.admin_ayuda_listar_responsables()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

    PERFORM admin_privado.exigir_permiso(
        'ayuda.gestionar'
    );

    RETURN (

        SELECT COALESCE(

            jsonb_agg(

                jsonb_build_object(
                    'usuario_uid', a.usuario_uid,
                    'nombre', a.nombre
                )

                ORDER BY a.nombre, a.usuario_uid

            ),

            '[]'::jsonb

        )

        FROM admin_privado.administradores a

        WHERE a.estado = 'activo'

          AND EXISTS (

              SELECT 1

              FROM admin_privado.roles_permisos rp

              JOIN admin_privado.permisos_administrativos p
                  ON p.codigo = rp.permiso

              WHERE rp.rol = a.rol

                AND p.codigo = 'ayuda.gestionar'

                AND (
                    p.solo_titular = false
                    OR a.es_titular = true
                )

          )

    );

END;
$function$;

CREATE FUNCTION public.admin_ayuda_obtener_reporte(p_reporte_id uuid, p_limite_mensajes integer DEFAULT 50, p_mensajes_antes_en timestamp with time zone DEFAULT NULL::timestamp with time zone, p_mensajes_antes_id uuid DEFAULT NULL::uuid, p_limite_eventos integer DEFAULT 50, p_eventos_antes_en timestamp with time zone DEFAULT NULL::timestamp with time zone, p_eventos_antes_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_reporte jsonb;
    v_conversacion jsonb;
    v_historial jsonb;

BEGIN

    -- Verificar permiso administrativo

    PERFORM admin_privado.exigir_permiso(
        'ayuda.gestionar'
    );


    -- Validar identificador

    IF p_reporte_id IS NULL THEN
        RAISE EXCEPTION 'Identificador obligatorio'
            USING ERRCODE = '22023';
    END IF;


    -- Validar limites independientes

    IF p_limite_mensajes IS NULL
       OR p_limite_mensajes NOT BETWEEN 1 AND 100
       OR p_limite_eventos IS NULL
       OR p_limite_eventos NOT BETWEEN 1 AND 100
    THEN
        RAISE EXCEPTION 'Limite de resultados invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar cursores independientes

    IF (
        (p_mensajes_antes_en IS NULL)
        <> (p_mensajes_antes_id IS NULL)
    )

    OR (
        (p_eventos_antes_en IS NULL)
        <> (p_eventos_antes_id IS NULL)
    )
    THEN
        RAISE EXCEPTION 'Cursor incompleto'
            USING ERRCODE = '22023';
    END IF;


    -- Consultar informacion del reporte

    SELECT jsonb_build_object(

        'id', r.id,

        'estudiante_uid', r.estudiante_uid,

        'estudiante_nombre', COALESCE(
            NULLIF(btrim(u.nombre), ''),
            'Estudiante'
        ),

        'categoria', r.categoria,
        'titulo', r.titulo,
        'descripcion', r.descripcion,
        'prioridad', r.prioridad,
        'estado', r.estado,

        'asignado_a_uid', r.asignado_a_uid,
        'asignado_a_nombre', asignado.nombre,

        'resuelto_por_uid', r.resuelto_por_uid,
        'resuelto_por_nombre', responsable.nombre,

        'creado_en', r.creado_en,
        'actualizado_en', r.actualizado_en,
        'resuelto_en', r.resuelto_en,
        'cerrado_en', r.cerrado_en

    )

    INTO v_reporte

    FROM admin_privado.ayuda_reportes r

    LEFT JOIN public.usuarios u
        ON u.uid = r.estudiante_uid

    LEFT JOIN admin_privado.administradores asignado
        ON asignado.usuario_uid = r.asignado_a_uid

    LEFT JOIN admin_privado.administradores responsable
        ON responsable.usuario_uid = r.resuelto_por_uid

    WHERE r.id = p_reporte_id;


    IF NOT FOUND THEN
        RAISE EXCEPTION 'Reporte no encontrado'
            USING ERRCODE = 'P0002';
    END IF;


    -- 4. Consultar conversacion paginada

    WITH candidatos AS (

        SELECT

            m.id,
            m.autor_uid,
            m.tipo_autor,

            CASE
                WHEN m.tipo_autor = 'administrador'
                THEN COALESCE(
                    a.nombre,
                    'Equipo de soporte'
                )
                ELSE COALESCE(
                    NULLIF(btrim(u.nombre), ''),
                    'Estudiante'
                )
            END AS autor_nombre,

            m.contenido,
            m.creado_en

        FROM admin_privado.ayuda_mensajes m

        LEFT JOIN admin_privado.administradores a
            ON a.usuario_uid = m.autor_uid
           AND m.tipo_autor = 'administrador'

        LEFT JOIN public.usuarios u
            ON u.uid = m.autor_uid
           AND m.tipo_autor = 'estudiante'

        WHERE m.reporte_id = p_reporte_id

          AND (
              p_mensajes_antes_en IS NULL
              OR (m.creado_en, m.id)
                 < (
                     p_mensajes_antes_en,
                     p_mensajes_antes_id
                 )
          )

        ORDER BY m.creado_en DESC, m.id DESC

        LIMIT (p_limite_mensajes + 1)

    ),

    pagina AS (

        SELECT *
        FROM candidatos
        ORDER BY creado_en DESC, id DESC
        LIMIT p_limite_mensajes

    )

    SELECT jsonb_build_object(

        'mensajes', (

            SELECT COALESCE(
                jsonb_agg(
                    to_jsonb(p)
                    ORDER BY p.creado_en ASC, p.id ASC
                ),
                '[]'::jsonb
            )
            FROM pagina p

        ),

        'hay_mas', (

            SELECT count(*) > p_limite_mensajes
            FROM candidatos

        ),

        'siguiente_cursor',

            CASE
                WHEN (
                    SELECT count(*) > p_limite_mensajes
                    FROM candidatos
                )
                THEN (

                    SELECT jsonb_build_object(
                        'antes_en', creado_en,
                        'antes_id', id
                    )

                    FROM pagina
                    ORDER BY creado_en ASC, id ASC
                    LIMIT 1

                )
                ELSE NULL
            END

    )

    INTO v_conversacion;


    -- 5. Consultar historial interno de atencion

    WITH candidatos AS (

        SELECT

            e.id,
            e.actor_uid,
            e.tipo_actor,

            CASE
                WHEN e.tipo_actor = 'administrador'
                THEN COALESCE(a.nombre, 'Administrador')

                WHEN e.tipo_actor = 'estudiante'
                THEN COALESCE(
                    NULLIF(btrim(u.nombre), ''),
                    'Estudiante'
                )

                ELSE 'Sistema'
            END AS actor_nombre,

            e.evento,
            e.motivo,
            e.datos_anteriores,
            e.datos_nuevos,
            e.creado_en

        FROM admin_privado.ayuda_eventos e

        LEFT JOIN admin_privado.administradores a
            ON a.usuario_uid = e.actor_uid
           AND e.tipo_actor = 'administrador'

        LEFT JOIN public.usuarios u
            ON u.uid = e.actor_uid
           AND e.tipo_actor = 'estudiante'

        WHERE e.reporte_id = p_reporte_id

          AND (
              p_eventos_antes_en IS NULL
              OR (e.creado_en, e.id)
                 < (
                     p_eventos_antes_en,
                     p_eventos_antes_id
                 )
          )

        ORDER BY e.creado_en DESC, e.id DESC

        LIMIT (p_limite_eventos + 1)

    ),

    pagina AS (

        SELECT *
        FROM candidatos
        ORDER BY creado_en DESC, id DESC
        LIMIT p_limite_eventos

    )

    SELECT jsonb_build_object(

        'eventos', (

            SELECT COALESCE(
                jsonb_agg(
                    to_jsonb(p)
                    ORDER BY p.creado_en DESC, p.id DESC
                ),
                '[]'::jsonb
            )
            FROM pagina p

        ),

        'hay_mas', (

            SELECT count(*) > p_limite_eventos
            FROM candidatos

        ),

        'siguiente_cursor',

            CASE
                WHEN (
                    SELECT count(*) > p_limite_eventos
                    FROM candidatos
                )
                THEN (

                    SELECT jsonb_build_object(
                        'antes_en', creado_en,
                        'antes_id', id
                    )

                    FROM pagina
                    ORDER BY creado_en ASC, id ASC
                    LIMIT 1

                )
                ELSE NULL
            END

    )

    INTO v_historial;


    -- 6. Devolver informacion administrativa

    RETURN jsonb_build_object(

        'reporte', v_reporte,

        'conversacion', v_conversacion,

        'historial', v_historial

    );

END;
$function$;

CREATE FUNCTION public.admin_ayuda_resolver_reporte(p_reporte_id uuid, p_accion text, p_detalle text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

    RETURN admin_privado.ayuda_cambiar_ciclo(
        p_reporte_id,
        p_accion,
        p_detalle,
        true
    );

END;
$function$;

CREATE FUNCTION public.admin_ayuda_resumen_operativo()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

BEGIN

    PERFORM admin_privado.exigir_permiso(
        'ayuda.gestionar'
    );

    v_actor_uid := public.current_firebase_uid();


    RETURN (

        SELECT jsonb_build_object(

            'total_reportes', count(*),

            'por_estado', jsonb_build_object(

                'abierto',

                    count(*) FILTER (
                        WHERE estado = 'abierto'
                    ),

                'en_revision',

                    count(*) FILTER (
                        WHERE estado = 'en_revision'
                    ),

                'esperando_respuesta',

                    count(*) FILTER (
                        WHERE estado = 'esperando_respuesta'
                    ),

                'resuelto',

                    count(*) FILTER (
                        WHERE estado = 'resuelto'
                    ),

                'cerrado',

                    count(*) FILTER (
                        WHERE estado = 'cerrado'
                    )

            ),

            'prioridades_en_atencion',
                jsonb_build_object(

                    'baja',

                        count(*) FILTER (

                            WHERE prioridad = 'baja'

                              AND estado IN (
                                  'abierto',
                                  'en_revision',
                                  'esperando_respuesta'
                              )

                        ),

                    'media',

                        count(*) FILTER (

                            WHERE prioridad = 'media'

                              AND estado IN (
                                  'abierto',
                                  'en_revision',
                                  'esperando_respuesta'
                              )

                        ),

                    'alta',

                        count(*) FILTER (

                            WHERE prioridad = 'alta'

                              AND estado IN (
                                  'abierto',
                                  'en_revision',
                                  'esperando_respuesta'
                              )

                        ),

                    'critica',

                        count(*) FILTER (

                            WHERE prioridad = 'critica'

                              AND estado IN (
                                  'abierto',
                                  'en_revision',
                                  'esperando_respuesta'
                              )

                        )

                ),

            'sin_asignar',

                count(*) FILTER (

                    WHERE asignado_a_uid IS NULL

                      AND estado IN (
                          'abierto',
                          'en_revision',
                          'esperando_respuesta'
                      )

                ),

            'asignados_a_mi',

                count(*) FILTER (

                    WHERE asignado_a_uid = v_actor_uid

                      AND estado IN (
                          'abierto',
                          'en_revision',
                          'esperando_respuesta'
                      )

                ),

            'pendientes_atencion',

                count(*) FILTER (

                    WHERE estado IN (
                        'abierto',
                        'en_revision',
                        'esperando_respuesta'
                    )

                )

        )

        FROM admin_privado.ayuda_reportes

    );

END;
$function$;

CREATE FUNCTION public.admin_consultar_auditoria(p_limite integer DEFAULT 50, p_objetivo_uid text DEFAULT NULL::text, p_antes_en timestamp with time zone DEFAULT NULL::timestamp with time zone, p_antes_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

    -- Comprobar autoridad del titular

    PERFORM admin_privado.exigir_permiso(
        'auditoria.consultar'
    );


    -- Validar limite de resultados

    IF p_limite IS NULL
       OR p_limite NOT BETWEEN 1 AND 100
    THEN
        RAISE EXCEPTION 'Limite de resultados invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar cursor de paginacion

    IF (p_antes_en IS NULL)
        <> (p_antes_id IS NULL)
    THEN
        RAISE EXCEPTION 'Cursor incompleto'
            USING ERRCODE = '22023';
    END IF;


    -- Consultar historial

    RETURN (

        WITH candidatos AS (

            SELECT

                a.id,

                a.actor_uid,

                COALESCE(
                    actor.nombre,
                    a.actor_uid
                ) AS actor_nombre,

                a.objetivo_uid,

                COALESCE(
                    objetivo.nombre,
                    a.objetivo_uid
                ) AS objetivo_nombre,

                a.accion,

                a.motivo,

                a.datos_anteriores,

                a.datos_nuevos,

                a.creado_en

            FROM admin_privado.auditoria_administrativa a

            LEFT JOIN admin_privado.administradores actor
                ON actor.usuario_uid = a.actor_uid

            LEFT JOIN admin_privado.administradores objetivo
                ON objetivo.usuario_uid = a.objetivo_uid

            WHERE (
                p_objetivo_uid IS NULL
                OR a.objetivo_uid = p_objetivo_uid
            )

            AND (
                p_antes_en IS NULL

                OR (a.creado_en, a.id)
                   < (p_antes_en, p_antes_id)
            )

            ORDER BY
                a.creado_en DESC,
                a.id DESC

            LIMIT (p_limite + 1)

        ),

        pagina AS (

            SELECT *
            FROM candidatos
            ORDER BY creado_en DESC, id DESC
            LIMIT p_limite

        )

        SELECT jsonb_build_object(

            'registros', (

                SELECT COALESCE(
                    jsonb_agg(
                        to_jsonb(p)
                        ORDER BY p.creado_en DESC, p.id DESC
                    ),
                    '[]'::jsonb
                )

                FROM pagina p

            ),

            'hay_mas', (

                SELECT count(*) > p_limite
                FROM candidatos

            ),

            'siguiente_cursor',

                CASE

                    WHEN (
                        SELECT count(*) > p_limite
                        FROM candidatos
                    )

                    THEN (

                        SELECT jsonb_build_object(
                            'antes_en', creado_en,
                            'antes_id', id
                        )

                        FROM pagina

                        ORDER BY creado_en ASC, id ASC

                        LIMIT 1

                    )

                    ELSE NULL

                END

        )

    );

END;
$function$;

CREATE FUNCTION public.admin_consultar_solicitudes_criticas(p_estado text DEFAULT NULL::text, p_limite integer DEFAULT 50, p_antes_en timestamp with time zone DEFAULT NULL::timestamp with time zone, p_antes_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

    v_acceso_total boolean;

BEGIN

    -- Verificar acceso administrativo

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.criticas.crear'
    );

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.propias.consultar'
    );

    v_actor_uid := public.current_firebase_uid();


    -- Solo el titular puede consultar todas las solicitudes

    v_acceso_total :=
        admin_privado.tiene_permiso(
            'solicitudes.criticas.resolver'
        );


    -- Validar filtro de estado

    IF p_estado IS NOT NULL

       AND p_estado NOT IN (
           'pendiente',
           'aprobada',
           'rechazada'
       )

    THEN

        RAISE EXCEPTION 'Estado de solicitud invalido'
            USING ERRCODE = '22023';

    END IF;


    -- Validar limite de resultados

    IF p_limite IS NULL
       OR p_limite NOT BETWEEN 1 AND 100
    THEN

        RAISE EXCEPTION 'Limite de resultados invalido'
            USING ERRCODE = '22023';

    END IF;


    -- Validar cursor de paginacion

    IF (p_antes_en IS NULL)
        <> (p_antes_id IS NULL)
    THEN

        RAISE EXCEPTION 'Cursor incompleto'
            USING ERRCODE = '22023';

    END IF;


    -- Consultar solicitudes autorizadas

    RETURN (

        WITH candidatos AS (

            SELECT

                s.id,

                s.solicitado_por_uid,

                solicitante.nombre
                    AS solicitante_nombre,

                solicitante.rol
                    AS solicitante_rol_actual,

                s.accion,

                s.objetivo_uid,

                u.nombre AS objetivo_nombre,

                s.motivo,

                s.titulo_notificacion,

                s.mensaje_notificacion,

                s.estado,

                s.resuelto_por_uid,

                responsable.nombre
                    AS resuelto_por_nombre,

                s.motivo_resolucion,

                s.resuelto_en,

                s.creado_en,

                s.actualizado_en

            FROM admin_privado.solicitudes_criticas s

            JOIN admin_privado.administradores solicitante

                ON solicitante.usuario_uid =
                    s.solicitado_por_uid

            LEFT JOIN admin_privado.administradores responsable

                ON responsable.usuario_uid =
                    s.resuelto_por_uid

            LEFT JOIN public.usuarios u

                ON u.uid = s.objetivo_uid

            WHERE (

                v_acceso_total = true

                OR s.solicitado_por_uid = v_actor_uid

            )

            AND (

                p_estado IS NULL

                OR s.estado = p_estado

            )

            AND (

                p_antes_en IS NULL

                OR (s.creado_en, s.id)
                    < (p_antes_en, p_antes_id)

            )

            ORDER BY
                s.creado_en DESC,
                s.id DESC

            LIMIT (p_limite + 1)

        ),

        pagina AS (

            SELECT *

            FROM candidatos

            ORDER BY creado_en DESC, id DESC

            LIMIT p_limite

        )

        SELECT jsonb_build_object(

            'alcance',

                CASE

                    WHEN v_acceso_total
                    THEN 'todas'

                    ELSE 'propias'

                END,

            'solicitudes', (

                SELECT COALESCE(

                    jsonb_agg(
                        to_jsonb(p)
                        ORDER BY p.creado_en DESC, p.id DESC
                    ),

                    '[]'::jsonb

                )

                FROM pagina p

            ),

            'hay_mas', (

                SELECT count(*) > p_limite

                FROM candidatos

            ),

            'siguiente_cursor',

                CASE

                    WHEN (

                        SELECT count(*) > p_limite

                        FROM candidatos

                    )

                    THEN (

                        SELECT jsonb_build_object(

                            'antes_en', creado_en,

                            'antes_id', id

                        )

                        FROM pagina

                        ORDER BY creado_en ASC, id ASC

                        LIMIT 1

                    )

                    ELSE NULL

                END

        )

    );

END;
$function$;

CREATE FUNCTION public.admin_consultar_solicitudes_informacion(p_estado text DEFAULT NULL::text, p_limite integer DEFAULT 50, p_antes_en timestamp with time zone DEFAULT NULL::timestamp with time zone, p_antes_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

    v_acceso_total boolean;

BEGIN

    -- Verificar permiso administrativo

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.propias.consultar'
    );

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.informacion.crear'
    );

    v_actor_uid := public.current_firebase_uid();


    -- Determinar alcance autorizado

    v_acceso_total :=
        admin_privado.tiene_permiso(
            'solicitudes.informacion.gestionar'
        );


    -- Validar filtro de estado

    IF p_estado IS NOT NULL

       AND p_estado NOT IN (
           'pendiente',
           'respondida',
           'rechazada'
       )

    THEN

        RAISE EXCEPTION
            'Estado de solicitud invalido'
            USING ERRCODE = '22023';

    END IF;


    -- Validar limite

    IF p_limite IS NULL

       OR p_limite NOT BETWEEN 1 AND 100

    THEN

        RAISE EXCEPTION
            'Limite de resultados invalido'
            USING ERRCODE = '22023';

    END IF;


    -- Validar cursor de paginacion

    IF (p_antes_en IS NULL)
        <> (p_antes_id IS NULL)

    THEN

        RAISE EXCEPTION
            'Cursor incompleto'
            USING ERRCODE = '22023';

    END IF;


    -- Consultar exclusivamente registros autorizados

    RETURN (

        WITH candidatos AS (

            SELECT

                s.id,

                s.solicitado_por_uid,

                solicitante.nombre
                    AS solicitante_nombre,

                s.rol_solicitante,

                solicitante.rol
                    AS solicitante_rol_actual,

                s.titulo,

                s.descripcion,

                s.motivo,

                s.estado,

                s.respuesta,

                s.resuelto_por_uid,

                responsable.nombre
                    AS resuelto_por_nombre,

                s.resuelto_en,

                s.creado_en,

                s.actualizado_en

            FROM admin_privado.solicitudes_informacion s

            JOIN admin_privado.administradores solicitante

                ON solicitante.usuario_uid =
                    s.solicitado_por_uid

            LEFT JOIN admin_privado.administradores responsable

                ON responsable.usuario_uid =
                    s.resuelto_por_uid

            WHERE (

                v_acceso_total = true

                OR s.solicitado_por_uid = v_actor_uid

            )

            AND (

                p_estado IS NULL

                OR s.estado = p_estado

            )

            AND (

                p_antes_en IS NULL

                OR (s.creado_en, s.id)
                    < (p_antes_en, p_antes_id)

            )

            ORDER BY
                s.creado_en DESC,
                s.id DESC

            LIMIT (p_limite + 1)

        ),

        pagina AS (

            SELECT *

            FROM candidatos

            ORDER BY creado_en DESC, id DESC

            LIMIT p_limite

        )

        SELECT jsonb_build_object(

            'alcance',

                CASE

                    WHEN v_acceso_total
                    THEN 'todas'

                    ELSE 'propias'

                END,

            'solicitudes', (

                SELECT COALESCE(

                    jsonb_agg(
                        to_jsonb(p)
                        ORDER BY p.creado_en DESC, p.id DESC
                    ),

                    '[]'::jsonb

                )

                FROM pagina p

            ),

            'hay_mas', (

                SELECT count(*) > p_limite

                FROM candidatos

            ),

            'siguiente_cursor',

                CASE

                    WHEN (

                        SELECT count(*) > p_limite

                        FROM candidatos

                    )

                    THEN (

                        SELECT jsonb_build_object(

                            'antes_en', creado_en,

                            'antes_id', id

                        )

                        FROM pagina

                        ORDER BY creado_en ASC, id ASC

                        LIMIT 1

                    )

                    ELSE NULL

                END

        )

    );

END;
$function$;

CREATE FUNCTION public.admin_contexto_actual()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_admin admin_privado.administradores%ROWTYPE;

    v_nombre_rol text;

    v_permisos jsonb := '[]'::jsonb;

    v_responsable text;

BEGIN

    -- Verificar identidad Firebase

    IF public.is_educflow_firebase_user()
        IS NOT TRUE
    THEN
        RAISE EXCEPTION
            'Identidad Firebase no autorizada'
            USING ERRCODE = '42501';
    END IF;


    -- Consultar exclusivamente la cuenta propia

    SELECT *
    INTO v_admin

    FROM admin_privado.administradores

    WHERE usuario_uid =
        public.current_firebase_uid();


    -- Usuario sin registro administrativo

    IF NOT FOUND THEN

        RETURN jsonb_build_object(
            'tipo_cuenta', 'estudiante',
            'es_administrador', false,
            'acceso_administrativo', false,
            'rol', null,
            'es_titular', false,
            'permisos', '[]'::jsonb
        );

    END IF;


    -- Obtener nombre oficial del rol

    SELECT nombre
    INTO v_nombre_rol

    FROM admin_privado.roles_administrativos

    WHERE codigo = v_admin.rol;


    -- Obtener permisos efectivos de la cuenta

    IF v_admin.estado = 'activo' THEN

        SELECT COALESCE(
            jsonb_agg(
                p.codigo ORDER BY p.codigo
            ),
            '[]'::jsonb
        )
        INTO v_permisos

        FROM admin_privado.permisos_administrativos p

        WHERE admin_privado.tiene_permiso(
            p.codigo
        );

    END IF;


    -- Identificar responsable de la suspension

    IF v_admin.estado IN (
        'bloqueado',
        'revocado'
    ) THEN

        SELECT nombre
        INTO v_responsable

        FROM admin_privado.administradores

        WHERE usuario_uid =
            v_admin.estado_por_uid;

    END IF;


    -- Entregar contexto administrativo propio

    RETURN jsonb_build_object(

        'tipo_cuenta', 'administrativa',

        'es_administrador', true,

        'acceso_administrativo',
            v_admin.estado = 'activo',

        'usuario_uid', v_admin.usuario_uid,

        'nombre', v_admin.nombre,

        'correo', v_admin.correo,

        'rol', v_admin.rol,

        'nombre_rol', v_nombre_rol,

        'estado', v_admin.estado,

        'es_titular', v_admin.es_titular,

        'estado_por_nombre', v_responsable,

        'permisos', v_permisos

    );

END;
$function$;

CREATE FUNCTION public.admin_gestionar_administrador(p_usuario_uid text, p_accion text, p_motivo text, p_rol_nuevo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

    v_permiso text;

    v_estado_nuevo text;

    v_anterior admin_privado.administradores%ROWTYPE;

    v_nuevo admin_privado.administradores%ROWTYPE;

BEGIN

    -- Determinar permiso requerido

    v_permiso := CASE p_accion

        WHEN 'cambiar_rol'
            THEN 'administradores.asignar_rol'

        WHEN 'bloquear'
            THEN 'administradores.bloquear'

        WHEN 'reactivar'
            THEN 'administradores.reactivar'

        WHEN 'revocar'
            THEN 'administradores.revocar'

        ELSE NULL

    END;

    IF v_permiso IS NULL THEN
        RAISE EXCEPTION 'Accion administrativa invalida'
            USING ERRCODE = '22023';
    END IF;


    -- Comprobar permiso y titularidad

    PERFORM admin_privado.exigir_permiso(v_permiso);

    v_actor_uid := public.current_firebase_uid();


    -- Validar motivo obligatorio

    IF p_motivo IS NULL
       OR char_length(btrim(p_motivo))
          NOT BETWEEN 5 AND 2000
    THEN
        RAISE EXCEPTION 'Debe indicar un motivo valido'
            USING ERRCODE = '22023';
    END IF;


    -- Bloquear registro durante la operacion

    SELECT *
    INTO v_anterior

    FROM admin_privado.administradores

    WHERE usuario_uid = p_usuario_uid

    FOR UPDATE;


    IF NOT FOUND THEN
        RAISE EXCEPTION 'Administrador no encontrado'
            USING ERRCODE = 'P0002';
    END IF;


    -- Proteccion absoluta dentro del panel

    IF v_anterior.es_titular
       OR v_anterior.usuario_uid = v_actor_uid
    THEN
        RAISE EXCEPTION 'Cuenta administrativa protegida'
            USING ERRCODE = '42501';
    END IF;


    -- Validar estado actual

    IF v_anterior.estado = 'revocado' THEN
        RAISE EXCEPTION 'Los permisos ya fueron revocados'
            USING ERRCODE = '22023';
    END IF;


    -- Cambio de rol

    IF p_accion = 'cambiar_rol' THEN

        IF p_rol_nuevo IS NULL
           OR p_rol_nuevo NOT IN ('AP', 'AS', 'AN')
        THEN
            RAISE EXCEPTION 'Rol administrativo invalido'
                USING ERRCODE = '22023';
        END IF;

        IF p_rol_nuevo = v_anterior.rol THEN
            RAISE EXCEPTION 'El administrador ya tiene ese rol'
                USING ERRCODE = '22023';
        END IF;

        UPDATE admin_privado.administradores

        SET rol = p_rol_nuevo

        WHERE usuario_uid = p_usuario_uid

        RETURNING * INTO v_nuevo;


    ELSE

        IF p_rol_nuevo IS NOT NULL THEN
            RAISE EXCEPTION 'Parametro de rol no permitido'
                USING ERRCODE = '22023';
        END IF;


        -- Validar transiciones de estado

        CASE p_accion

            WHEN 'bloquear' THEN

                IF v_anterior.estado <> 'activo' THEN
                    RAISE EXCEPTION
                        'Solo se pueden bloquear cuentas activas';
                END IF;

                v_estado_nuevo := 'bloqueado';


            WHEN 'reactivar' THEN

                IF v_anterior.estado <> 'bloqueado' THEN
                    RAISE EXCEPTION
                        'Solo se pueden reactivar cuentas bloqueadas';
                END IF;

                v_estado_nuevo := 'activo';


            WHEN 'revocar' THEN

                v_estado_nuevo := 'revocado';

        END CASE;


        -- Actualizar estado administrativo

        UPDATE admin_privado.administradores

        SET
            estado = v_estado_nuevo,

            estado_motivo = btrim(p_motivo),

            estado_por_uid = v_actor_uid

        WHERE usuario_uid = p_usuario_uid

        RETURNING * INTO v_nuevo;

    END IF;


    -- Registrar auditoria dentro de la misma transaccion

    INSERT INTO admin_privado.auditoria_administrativa (

        actor_uid,

        objetivo_uid,

        accion,

        motivo,

        datos_anteriores,

        datos_nuevos

    )
    VALUES (

        v_actor_uid,

        p_usuario_uid,

        p_accion,

        btrim(p_motivo),

        jsonb_build_object(
            'rol', v_anterior.rol,
            'estado', v_anterior.estado
        ),

        jsonb_build_object(
            'rol', v_nuevo.rol,
            'estado', v_nuevo.estado
        )

    );


    -- Resultado de la operacion

    RETURN jsonb_build_object(

        'exito', true,

        'usuario_uid', v_nuevo.usuario_uid,

        'nombre', v_nuevo.nombre,

        'rol', v_nuevo.rol,

        'estado', v_nuevo.estado,

        'accion', p_accion,

        'actualizado_en', v_nuevo.actualizado_en

    );

END;
$function$;

CREATE FUNCTION public.admin_listar_administradores()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

    PERFORM admin_privado.exigir_permiso(
        'administradores.consultar'
    );

    RETURN (
        SELECT COALESCE(
            jsonb_agg(
                jsonb_build_object(

                    'usuario_uid', a.usuario_uid,

                    'nombre', a.nombre,

                    'correo', a.correo,

                    'rol', a.rol,

                    'nombre_rol', r.nombre,

                    'estado', a.estado,

                    'es_titular', a.es_titular,

                    'estado_motivo', a.estado_motivo,

                    'creado_en', a.creado_en,

                    'actualizado_en', a.actualizado_en

                )
                ORDER BY
                    a.es_titular DESC,
                    a.nombre,
                    a.usuario_uid
            ),
            '[]'::jsonb
        )

        FROM admin_privado.administradores a

        JOIN admin_privado.roles_administrativos r
            ON r.codigo = a.rol
    );

END;
$function$;

CREATE FUNCTION public.admin_resolver_solicitud_critica(p_solicitud_id uuid, p_decision text, p_motivo_resolucion text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

    v_objetivo_auditoria text;

    v_solicitante
        admin_privado.administradores%ROWTYPE;

    v_anterior
        admin_privado.solicitudes_criticas%ROWTYPE;

    v_nuevo
        admin_privado.solicitudes_criticas%ROWTYPE;

BEGIN

    -- 3. Verificar autoridad exclusiva del titular

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.criticas.resolver'
    );

    v_actor_uid := public.current_firebase_uid();


    -- 4. Validar identificador de solicitud

    IF p_solicitud_id IS NULL THEN

        RAISE EXCEPTION
            'Identificador de solicitud obligatorio'
            USING ERRCODE = '22023';

    END IF;


    -- 5. Validar decision

    IF p_decision IS NULL
       OR p_decision NOT IN (
           'aprobada',
           'rechazada'
       )
    THEN

        RAISE EXCEPTION
            'Decision administrativa invalida'
            USING ERRCODE = '22023';

    END IF;


    -- 6. Validar motivo obligatorio

    IF p_motivo_resolucion IS NULL

       OR char_length(
           btrim(p_motivo_resolucion)
       ) NOT BETWEEN 5 AND 2000

    THEN

        RAISE EXCEPTION
            'Debe indicar un motivo de resolucion valido'
            USING ERRCODE = '22023';

    END IF;


    -- 7. Bloquear solicitud durante su resolucion
    -- Impide aprobaciones o rechazos simultaneos

    SELECT *

    INTO v_anterior

    FROM admin_privado.solicitudes_criticas

    WHERE id = p_solicitud_id

    FOR UPDATE;


    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Solicitud critica no encontrada'
            USING ERRCODE = 'P0002';

    END IF;


    -- 8. Impedir modificar una resolucion existente

    IF v_anterior.estado <> 'pendiente' THEN

        RAISE EXCEPTION
            'La solicitud ya fue resuelta'
            USING ERRCODE = '22023';

    END IF;


    -- 9. Comprobaciones adicionales para aprobaciones

    IF p_decision = 'aprobada' THEN

        -- Verificar estado actual del solicitante

        SELECT *

        INTO v_solicitante

        FROM admin_privado.administradores

        WHERE usuario_uid =
            v_anterior.solicitado_por_uid

        FOR SHARE;


        IF NOT FOUND
           OR v_solicitante.estado <> 'activo'
        THEN

            RAISE EXCEPTION
                'El solicitante ya no tiene acceso administrativo'
                USING ERRCODE = '42501';

        END IF;


        -- Verificar que conserve el permiso de solicitud

        IF NOT EXISTS (

            SELECT 1

            FROM admin_privado.roles_permisos rp

            JOIN admin_privado.permisos_administrativos p

                ON p.codigo = rp.permiso

            WHERE rp.rol = v_solicitante.rol

              AND p.codigo = 'solicitudes.criticas.crear'

              AND (
                  p.solo_titular = false
                  OR v_solicitante.es_titular = true
              )

        ) THEN

            RAISE EXCEPTION
                'El solicitante ya no tiene permisos suficientes'
                USING ERRCODE = '42501';

        END IF;


        -- Verificar nuevamente el usuario afectado

        IF v_anterior.objetivo_uid IS NOT NULL THEN

            -- Impedir operaciones contra administradores

            IF EXISTS (

                SELECT 1

                FROM admin_privado.administradores

                WHERE usuario_uid =
                    v_anterior.objetivo_uid

            ) THEN

                RAISE EXCEPTION
                    'La cuenta objetivo es administrativa'
                    USING ERRCODE = '42501';

            END IF;


            -- Comprobar existencia del usuario

            IF NOT EXISTS (

                SELECT 1

                FROM public.usuarios

                WHERE uid = v_anterior.objetivo_uid

            ) THEN

                RAISE EXCEPTION
                    'El usuario objetivo ya no existe'
                    USING ERRCODE = 'P0002';

            END IF;

        END IF;

    END IF;


    -- 10. Verificar nuevamente autoridad del titular

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.criticas.resolver'
    );


    -- 11. Registrar resolucion

    UPDATE admin_privado.solicitudes_criticas

    SET

        estado = p_decision,

        resuelto_por_uid = v_actor_uid,

        motivo_resolucion =
            btrim(p_motivo_resolucion),

        resuelto_en = clock_timestamp(),

        actualizado_en = clock_timestamp()

    WHERE id = p_solicitud_id

    RETURNING * INTO v_nuevo;


    -- 12. Determinar objetivo de auditoria

    v_objetivo_auditoria := COALESCE(

        v_nuevo.objetivo_uid,

        CASE

            WHEN v_nuevo.accion IN (
                'mantenimiento.activar',
                'mantenimiento.desactivar'
            )

            THEN 'sistema:mantenimiento'

            ELSE 'sistema:notificaciones'

        END

    );


    -- 13. Registrar resolucion en auditoria

    INSERT INTO admin_privado.auditoria_administrativa (

        actor_uid,

        objetivo_uid,

        accion,

        motivo,

        datos_anteriores,

        datos_nuevos

    )
    VALUES (

        v_actor_uid,

        v_objetivo_auditoria,

        CASE

            WHEN p_decision = 'aprobada'

            THEN 'solicitud_critica_aprobada'

            ELSE 'solicitud_critica_rechazada'

        END,

        btrim(p_motivo_resolucion),

        jsonb_build_object(

            'solicitud_id', v_anterior.id,

            'accion_solicitada', v_anterior.accion,

            'solicitado_por_uid',
                v_anterior.solicitado_por_uid,

            'estado', v_anterior.estado

        ),

        jsonb_build_object(

            'solicitud_id', v_nuevo.id,

            'accion_solicitada', v_nuevo.accion,

            'solicitado_por_uid',
                v_nuevo.solicitado_por_uid,

            'estado', v_nuevo.estado,

            'resuelto_por_uid', v_actor_uid,

            'ejecutada', false

        )

    );


    -- 14. Devolver resultado

    RETURN jsonb_build_object(

        'exito', true,

        'solicitud_id', v_nuevo.id,

        'accion', v_nuevo.accion,

        'estado', v_nuevo.estado,

        'solicitado_por_uid',
            v_nuevo.solicitado_por_uid,

        'resuelto_por_uid',
            v_nuevo.resuelto_por_uid,

        'motivo_resolucion',
            v_nuevo.motivo_resolucion,

        'resuelto_en', v_nuevo.resuelto_en,

        'autorizada',
            v_nuevo.estado = 'aprobada',

        'pendiente_ejecucion',
            v_nuevo.estado = 'aprobada',

        'ejecutada', false

    );

END;
$function$;

CREATE FUNCTION public.admin_resolver_solicitud_informacion(p_solicitud_id uuid, p_decision text, p_respuesta text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

    v_fecha timestamptz;

    v_anterior
        admin_privado.solicitudes_informacion%ROWTYPE;

    v_nuevo
        admin_privado.solicitudes_informacion%ROWTYPE;

BEGIN

    -- 3. Verificar permiso de gestion

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.informacion.gestionar'
    );

    v_actor_uid := public.current_firebase_uid();


    -- 4. Validar identificador

    IF p_solicitud_id IS NULL THEN

        RAISE EXCEPTION
            'Identificador de solicitud obligatorio'
            USING ERRCODE = '22023';

    END IF;


    -- 5. Validar decision

    IF p_decision IS NULL

       OR p_decision NOT IN (
           'respondida',
           'rechazada'
       )

    THEN

        RAISE EXCEPTION
            'Decision administrativa invalida'
            USING ERRCODE = '22023';

    END IF;


    -- 6. Validar respuesta o fundamento del rechazo

    IF p_respuesta IS NULL

       OR char_length(btrim(p_respuesta))
          NOT BETWEEN 5 AND 4000

    THEN

        RAISE EXCEPTION
            'Debe indicar una respuesta valida'
            USING ERRCODE = '22023';

    END IF;


    -- 7. Bloquear solicitud durante la resolucion

    SELECT *

    INTO v_anterior

    FROM admin_privado.solicitudes_informacion

    WHERE id = p_solicitud_id

    FOR UPDATE;


    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Solicitud de informacion no encontrada'
            USING ERRCODE = 'P0002';

    END IF;


    -- 8. Impedir resoluciones duplicadas

    IF v_anterior.estado <> 'pendiente' THEN

        RAISE EXCEPTION
            'La solicitud ya fue resuelta'
            USING ERRCODE = '22023';

    END IF;


    -- 9. Proteger contra cambios simultaneos
    -- de permisos del responsable y solicitante

    PERFORM a.usuario_uid

    FROM admin_privado.administradores a

    WHERE a.usuario_uid IN (
        v_actor_uid,
        v_anterior.solicitado_por_uid
    )

    ORDER BY a.usuario_uid

    FOR SHARE;


    -- Verificar nuevamente autoridad del responsable

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.informacion.gestionar'
    );


    -- 10. Verificar acceso vigente del destinatario
    -- antes de entregar informacion

    IF p_decision = 'respondida' THEN

        IF NOT EXISTS (

            SELECT 1

            FROM admin_privado.administradores a

            JOIN admin_privado.roles_permisos rp

                ON rp.rol = a.rol

            JOIN admin_privado.permisos_administrativos p

                ON p.codigo = rp.permiso

            WHERE a.usuario_uid =
                v_anterior.solicitado_por_uid

              AND a.estado = 'activo'

              AND p.codigo =
                  'solicitudes.propias.consultar'

              AND (
                  p.solo_titular = false
                  OR a.es_titular = true
              )

        ) THEN

            RAISE EXCEPTION
                'El solicitante ya no tiene acceso autorizado'
                USING ERRCODE = '42501';

        END IF;

    END IF;


    -- 11. Registrar resolucion definitiva

    v_fecha := clock_timestamp();

    UPDATE admin_privado.solicitudes_informacion

    SET

        estado = p_decision,

        respuesta = btrim(p_respuesta),

        resuelto_por_uid = v_actor_uid,

        resuelto_en = v_fecha,

        actualizado_en = v_fecha

    WHERE id = p_solicitud_id

    RETURNING * INTO v_nuevo;


    -- 12. Registrar auditoria
    -- Sin duplicar el contenido de la respuesta

    INSERT INTO admin_privado.auditoria_administrativa (

        actor_uid,

        objetivo_uid,

        accion,

        motivo,

        datos_anteriores,

        datos_nuevos

    )
    VALUES (

        v_actor_uid,

        v_nuevo.solicitado_por_uid,

        CASE

            WHEN p_decision = 'respondida'

            THEN 'solicitud_informacion_respondida'

            ELSE 'solicitud_informacion_rechazada'

        END,

        CASE

            WHEN p_decision = 'respondida'

            THEN 'Respuesta a solicitud de informacion'

            ELSE 'Rechazo de solicitud de informacion'

        END,

        jsonb_build_object(

            'solicitud_id', v_anterior.id,

            'estado', v_anterior.estado

        ),

        jsonb_build_object(

            'solicitud_id', v_nuevo.id,

            'estado', v_nuevo.estado,

            'solicitado_por_uid',
                v_nuevo.solicitado_por_uid,

            'resuelto_por_uid',
                v_nuevo.resuelto_por_uid,

            'resuelto_en', v_nuevo.resuelto_en

        )

    );


    -- 13. Devolver resultado

    RETURN jsonb_build_object(

        'exito', true,

        'solicitud_id', v_nuevo.id,

        'titulo', v_nuevo.titulo,

        'estado', v_nuevo.estado,

        'respuesta', v_nuevo.respuesta,

        'solicitado_por_uid',
            v_nuevo.solicitado_por_uid,

        'resuelto_por_uid',
            v_nuevo.resuelto_por_uid,

        'resuelto_en', v_nuevo.resuelto_en

    );

END;
$function$;

CREATE FUNCTION public.admin_solicitar_accion_critica(p_accion text, p_motivo text, p_objetivo_uid text DEFAULT NULL::text, p_titulo_notificacion text DEFAULT NULL::text, p_mensaje_notificacion text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

    v_objetivo_auditoria text;

    v_solicitud
        admin_privado.solicitudes_criticas%ROWTYPE;

BEGIN

    -- Verificar permiso del solicitante

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.criticas.crear'
    );

    v_actor_uid := public.current_firebase_uid();


    -- Evitar cambios simultaneos en el rol
    -- o estado del solicitante

    PERFORM 1
    FROM admin_privado.administradores
    WHERE usuario_uid = v_actor_uid
    FOR SHARE;

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.criticas.crear'
    );


    -- Validar accion solicitada

    IF p_accion IS NULL
       OR p_accion NOT IN (
           'usuarios.bloquear',
           'usuarios.reactivar',
           'usuarios.eliminar',
           'mantenimiento.activar',
           'mantenimiento.desactivar',
           'notificaciones.masivas'
       )
    THEN

        RAISE EXCEPTION 'Accion critica invalida'
            USING ERRCODE = '22023';

    END IF;


    -- Validar motivo obligatorio

    IF p_motivo IS NULL
       OR char_length(btrim(p_motivo))
          NOT BETWEEN 5 AND 2000
    THEN

        RAISE EXCEPTION 'Debe indicar un motivo valido'
            USING ERRCODE = '22023';

    END IF;


    -- Validar operaciones sobre usuarios

    IF p_accion IN (
        'usuarios.bloquear',
        'usuarios.reactivar',
        'usuarios.eliminar'
    ) THEN

        IF p_objetivo_uid IS NULL
           OR char_length(btrim(p_objetivo_uid)) = 0
        THEN

            RAISE EXCEPTION 'Debe indicar un usuario'
                USING ERRCODE = '22023';

        END IF;


        -- Impedir solicitudes contra administradores

        IF EXISTS (

            SELECT 1

            FROM admin_privado.administradores

            WHERE usuario_uid = p_objetivo_uid

        ) THEN

            RAISE EXCEPTION
                'No se permiten solicitudes contra administradores'
                USING ERRCODE = '42501';

        END IF;


        -- Verificar existencia del perfil academico

        IF NOT EXISTS (

            SELECT 1

            FROM public.usuarios

            WHERE uid = p_objetivo_uid

        ) THEN

            RAISE EXCEPTION 'Usuario no encontrado'
                USING ERRCODE = 'P0002';

        END IF;

    ELSE

        IF p_objetivo_uid IS NOT NULL THEN

            RAISE EXCEPTION
                'La accion global no admite usuario objetivo'
                USING ERRCODE = '22023';

        END IF;

    END IF;


    -- Validar notificaciones masivas

    IF p_accion = 'notificaciones.masivas' THEN

        IF p_titulo_notificacion IS NULL

           OR p_mensaje_notificacion IS NULL

           OR char_length(btrim(p_titulo_notificacion))
              NOT BETWEEN 1 AND 120

           OR char_length(btrim(p_mensaje_notificacion))
              NOT BETWEEN 1 AND 1000

        THEN

            RAISE EXCEPTION
                'Contenido de notificacion invalido'
                USING ERRCODE = '22023';

        END IF;

    ELSE

        IF p_titulo_notificacion IS NOT NULL
           OR p_mensaje_notificacion IS NOT NULL
        THEN

            RAISE EXCEPTION
                'Contenido de notificacion no permitido'
                USING ERRCODE = '22023';

        END IF;

    END IF;


    -- Registrar solicitud pendiente

    INSERT INTO admin_privado.solicitudes_criticas (

        solicitado_por_uid,

        accion,

        objetivo_uid,

        motivo,

        titulo_notificacion,

        mensaje_notificacion

    )
    VALUES (

        v_actor_uid,

        p_accion,

        p_objetivo_uid,

        btrim(p_motivo),

        btrim(p_titulo_notificacion),

        btrim(p_mensaje_notificacion)

    )

    RETURNING * INTO v_solicitud;


    -- Determinar objetivo para auditoria

    v_objetivo_auditoria := COALESCE(

        p_objetivo_uid,

        CASE

            WHEN p_accion IN (
                'mantenimiento.activar',
                'mantenimiento.desactivar'
            )
            THEN 'sistema:mantenimiento'

            ELSE 'sistema:notificaciones'

        END

    );


    -- Registrar la solicitud en auditoria

    INSERT INTO admin_privado.auditoria_administrativa (

        actor_uid,

        objetivo_uid,

        accion,

        motivo,

        datos_anteriores,

        datos_nuevos

    )
    VALUES (

        v_actor_uid,

        v_objetivo_auditoria,

        'solicitud_critica_creada',

        btrim(p_motivo),

        '{}'::jsonb,

        jsonb_build_object(

            'solicitud_id', v_solicitud.id,

            'accion_solicitada', v_solicitud.accion,

            'estado', v_solicitud.estado

        )

    );


    -- Devolver resultado

    RETURN jsonb_build_object(

        'exito', true,

        'solicitud_id', v_solicitud.id,

        'accion', v_solicitud.accion,

        'estado', v_solicitud.estado,

        'requiere_autorizacion', true,

        'ejecutada', false,

        'creado_en', v_solicitud.creado_en

    );

END;
$function$;

CREATE FUNCTION public.admin_solicitar_creacion(p_nombre text, p_correo text, p_rol text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_nombre text;

    v_correo text;

    v_actor_uid text;

    v_solicitud
        admin_privado.solicitudes_alta_administrativa%ROWTYPE;

BEGIN

    -- Verificar permiso exclusivo del titular

    PERFORM admin_privado.exigir_permiso(
        'administradores.crear'
    );

    v_actor_uid := public.current_firebase_uid();


    -- Normalizar datos

    v_nombre := btrim(p_nombre);

    v_correo := lower(btrim(p_correo));


    -- Validar nombre

    IF v_nombre IS NULL
       OR char_length(v_nombre)
          NOT BETWEEN 2 AND 150
    THEN
        RAISE EXCEPTION 'Nombre administrativo invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar correo

    IF v_correo IS NULL

       OR char_length(v_correo)
          NOT BETWEEN 3 AND 254

       OR v_correo !~
          '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'

    THEN
        RAISE EXCEPTION 'Correo electronico invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar rol

    IF p_rol IS NULL
       OR p_rol NOT IN ('AP', 'AS', 'AN')
    THEN
        RAISE EXCEPTION 'Rol administrativo invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Impedir duplicacion de administradores existentes

    IF EXISTS (

        SELECT 1

        FROM admin_privado.administradores

        WHERE lower(btrim(correo)) = v_correo

    ) THEN

        RAISE EXCEPTION
            'Ya existe un administrador con este correo'
            USING ERRCODE = '23505';

    END IF;


    -- Registrar solicitud vinculada al titular

    INSERT INTO
        admin_privado.solicitudes_alta_administrativa (

            solicitado_por_uid,

            nombre,

            correo,

            rol

        )
    VALUES (

        v_actor_uid,

        v_nombre,

        v_correo,

        p_rol

    )

    RETURNING * INTO v_solicitud;


    -- Devolver identificador de la solicitud

    RETURN jsonb_build_object(

        'exito', true,

        'solicitud_id', v_solicitud.id,

        'nombre', v_solicitud.nombre,

        'correo', v_solicitud.correo,

        'rol', v_solicitud.rol,

        'estado', v_solicitud.estado,

        'es_titular', false,

        'creado_en', v_solicitud.creado_en

    );

END;
$function$;

CREATE FUNCTION public.admin_solicitar_informacion(p_titulo text, p_descripcion text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_actor_uid text;

    v_actor_rol text;

    v_solicitud
        admin_privado.solicitudes_informacion%ROWTYPE;

BEGIN

    -- Verificar permiso del solicitante

    PERFORM admin_privado.exigir_permiso(
        'solicitudes.informacion.crear'
    );

    v_actor_uid := public.current_firebase_uid();


    -- Proteger contra cambios simultaneos de rol o estado

    SELECT rol

    INTO v_actor_rol

    FROM admin_privado.administradores

    WHERE usuario_uid = v_actor_uid

    FOR SHARE;


    PERFORM admin_privado.exigir_permiso(
        'solicitudes.informacion.crear'
    );


    -- Validar titulo

    IF p_titulo IS NULL

       OR char_length(btrim(p_titulo))
          NOT BETWEEN 5 AND 150

    THEN

        RAISE EXCEPTION
            'Titulo de solicitud invalido'
            USING ERRCODE = '22023';

    END IF;


    -- Validar descripcion

    IF p_descripcion IS NULL

       OR char_length(btrim(p_descripcion))
          NOT BETWEEN 10 AND 3000

    THEN

        RAISE EXCEPTION
            'Descripcion de solicitud invalida'
            USING ERRCODE = '22023';

    END IF;


    -- Validar justificacion

    IF p_motivo IS NULL

       OR char_length(btrim(p_motivo))
          NOT BETWEEN 5 AND 2000

    THEN

        RAISE EXCEPTION
            'Justificacion de solicitud invalida'
            USING ERRCODE = '22023';

    END IF;


    -- Registrar solicitud pendiente

    INSERT INTO admin_privado.solicitudes_informacion (

        solicitado_por_uid,

        rol_solicitante,

        titulo,

        descripcion,

        motivo

    )
    VALUES (

        v_actor_uid,

        v_actor_rol,

        btrim(p_titulo),

        btrim(p_descripcion),

        btrim(p_motivo)

    )

    RETURNING * INTO v_solicitud;


    -- Registrar la operacion en auditoria
    -- sin duplicar el contenido de la solicitud

    INSERT INTO admin_privado.auditoria_administrativa (

        actor_uid,

        objetivo_uid,

        accion,

        motivo,

        datos_anteriores,

        datos_nuevos

    )
    VALUES (

        v_actor_uid,

        v_actor_uid,

        'solicitud_informacion_creada',

        'Registro de solicitud de informacion administrativa',

        '{}'::jsonb,

        jsonb_build_object(

            'solicitud_id', v_solicitud.id,

            'rol_solicitante', v_solicitud.rol_solicitante,

            'estado', v_solicitud.estado

        )

    );


    -- Devolver resultado

    RETURN jsonb_build_object(

        'exito', true,

        'solicitud_id', v_solicitud.id,

        'titulo', v_solicitud.titulo,

        'rol_solicitante', v_solicitud.rol_solicitante,

        'estado', v_solicitud.estado,

        'creado_en', v_solicitud.creado_en

    );

END;
$function$;

CREATE FUNCTION public.ayuda_consultar_estadisticas(p_mes date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_gestiona_ayuda boolean;

    v_mes_actual date;
    v_mes date;

    v_desde timestamptz;
    v_hasta timestamptz;

    v_minimo integer;

BEGIN

    -- Verificar permiso estadistico

    PERFORM admin_privado.exigir_permiso(
        'estadisticas.consultar'
    );


    -- Determinar nivel de acceso

    v_gestiona_ayuda :=
        admin_privado.tiene_permiso(
            'ayuda.gestionar'
        );


    -- Utilizar meses calendario de Chile

    v_mes_actual := date_trunc(
        'month',
        statement_timestamp()
            AT TIME ZONE 'America/Santiago'
    )::date;


    -- El Analista consulta meses completos.
    -- Soporte puede consultar el mes actual.

    v_mes := COALESCE(

        p_mes,

        CASE

            WHEN v_gestiona_ayuda
            THEN v_mes_actual

            ELSE (
                v_mes_actual - interval '1 month'
            )::date

        END

    );


    -- Validar periodo

    IF NOT isfinite(v_mes)
       OR v_mes < DATE '2000-01-01'
       OR v_mes > v_mes_actual
    THEN
        RAISE EXCEPTION 'Periodo estadistico invalido'
            USING ERRCODE = '22023';
    END IF;


    IF extract(day FROM v_mes) <> 1 THEN
        RAISE EXCEPTION
            'Debe indicar el primer dia del mes'
            USING ERRCODE = '22023';
    END IF;


    IF NOT v_gestiona_ayuda
       AND v_mes = v_mes_actual
    THEN
        RAISE EXCEPTION
            'El Analista solo puede consultar meses completos'
            USING ERRCODE = '42501';
    END IF;


    v_desde :=
        v_mes::timestamp
        AT TIME ZONE 'America/Santiago';

    v_hasta :=
        (v_mes + interval '1 month')
        AT TIME ZONE 'America/Santiago';


    -- Proteger grupos pequenos en la vista del Analista

    v_minimo := CASE

        WHEN v_gestiona_ayuda THEN 0

        ELSE 5

    END;


    RETURN (

        WITH nuevos AS (

            SELECT

                r.id,

                r.estudiante_uid,

                COALESCE(
                    inicial.datos_nuevos->>'categoria',
                    'sin_dato'
                ) AS categoria

            FROM admin_privado.ayuda_reportes r

            LEFT JOIN LATERAL (

                SELECT e.datos_nuevos

                FROM admin_privado.ayuda_eventos e

                WHERE e.reporte_id = r.id
                  AND e.evento = 'creacion'

                ORDER BY e.creado_en, e.id

                LIMIT 1

            ) inicial ON true

            WHERE r.creado_en >= v_desde
              AND r.creado_en < v_hasta

        ),

        totales AS (

            SELECT

                count(*) AS cantidad,

                count(DISTINCT estudiante_uid)
                    AS estudiantes

            FROM nuevos

        ),

        categorias AS (

            SELECT

                categoria,

                count(*) AS cantidad,

                count(DISTINCT estudiante_uid)
                    AS estudiantes

            FROM nuevos

            GROUP BY categoria

        ),

        tipos_eventos AS (

            SELECT evento

            FROM (
                VALUES
                    ('resolucion'),
                    ('cierre'),
                    ('reapertura')
            ) AS tipos(evento)

        ),

        actividad AS (

            SELECT

                t.evento,

                count(e.id) AS cantidad,

                count(DISTINCT r.estudiante_uid)
                    AS estudiantes

            FROM tipos_eventos t

            LEFT JOIN admin_privado.ayuda_eventos e

                ON e.evento = t.evento

               AND e.creado_en >= v_desde

               AND e.creado_en < v_hasta

            LEFT JOIN admin_privado.ayuda_reportes r

                ON r.id = e.reporte_id

            GROUP BY t.evento

        )

        SELECT jsonb_build_object(

            'mes', v_mes,

            'zona_horaria', 'America/Santiago',

            'mes_completo',
                v_mes < v_mes_actual,

            'alcance',

                CASE

                    WHEN v_gestiona_ayuda
                    THEN 'gestion'

                    ELSE 'analisis_agregado'

                END,

            'reportes_recibidos', (

                SELECT CASE

                    WHEN estudiantes >= v_minimo
                    THEN cantidad

                    ELSE NULL

                END

                FROM totales

            ),

            'por_categoria',

                CASE

                    WHEN v_minimo > 0

                    AND (

                        (
                            SELECT estudiantes
                            FROM totales
                        ) < v_minimo

                        OR EXISTS (

                            SELECT 1
                            FROM categorias
                            WHERE estudiantes < v_minimo

                        )

                    )

                    THEN NULL

                    ELSE (

                        SELECT COALESCE(

                            jsonb_agg(

                                jsonb_build_object(
                                    'categoria', categoria,
                                    'cantidad', cantidad
                                )

                                ORDER BY
                                    cantidad DESC,
                                    categoria

                            ),

                            '[]'::jsonb

                        )

                        FROM categorias

                    )

                END,

            'actividad', (

                SELECT jsonb_object_agg(

                    evento,

                    CASE

                        WHEN estudiantes >= v_minimo
                        THEN cantidad

                        ELSE NULL

                    END

                )

                FROM actividad

            ),

            'umbral_privacidad', v_minimo,

            'datos_restringidos',

                NOT v_gestiona_ayuda

        )

    );

END;
$function$;

CREATE FUNCTION public.ayuda_consultar_mis_reportes(p_estado text DEFAULT NULL::text, p_limite integer DEFAULT 50, p_antes_en timestamp with time zone DEFAULT NULL::timestamp with time zone, p_antes_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_uid text;

BEGIN

    -- Obtener identidad desde Firebase

    v_uid :=
        admin_privado.exigir_estudiante_ayuda();


    -- Validar filtro de estado

    IF p_estado IS NOT NULL

       AND p_estado NOT IN (
           'abierto',
           'en_revision',
           'esperando_respuesta',
           'resuelto',
           'cerrado'
       )

    THEN
        RAISE EXCEPTION 'Estado de reporte invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar limite

    IF p_limite IS NULL
       OR p_limite NOT BETWEEN 1 AND 100
    THEN
        RAISE EXCEPTION 'Limite de resultados invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar cursor

    IF (p_antes_en IS NULL)
        <> (p_antes_id IS NULL)
    THEN
        RAISE EXCEPTION 'Cursor incompleto'
            USING ERRCODE = '22023';
    END IF;


    RETURN (

        WITH candidatos AS (

            SELECT

                r.id,
                r.categoria,
                r.titulo,
                r.estado,
                r.creado_en,
                r.actualizado_en,
                r.resuelto_en,
                r.cerrado_en

            FROM admin_privado.ayuda_reportes r

            WHERE r.estudiante_uid = v_uid

              AND (
                  p_estado IS NULL
                  OR r.estado = p_estado
              )

              AND (
                  p_antes_en IS NULL

                  OR (r.creado_en, r.id)
                      < (p_antes_en, p_antes_id)
              )

            ORDER BY r.creado_en DESC, r.id DESC

            LIMIT (p_limite + 1)

        ),

        pagina AS (

            SELECT *

            FROM candidatos

            ORDER BY creado_en DESC, id DESC

            LIMIT p_limite

        )

        SELECT jsonb_build_object(

            'alcance', 'propios',

            'reportes', (

                SELECT COALESCE(

                    jsonb_agg(
                        to_jsonb(p)
                        ORDER BY p.creado_en DESC, p.id DESC
                    ),

                    '[]'::jsonb

                )

                FROM pagina p

            ),

            'hay_mas', (

                SELECT count(*) > p_limite
                FROM candidatos

            ),

            'siguiente_cursor',

                CASE

                    WHEN (
                        SELECT count(*) > p_limite
                        FROM candidatos
                    )

                    THEN (

                        SELECT jsonb_build_object(
                            'antes_en', creado_en,
                            'antes_id', id
                        )

                        FROM pagina

                        ORDER BY creado_en ASC, id ASC

                        LIMIT 1

                    )

                    ELSE NULL

                END

        )

    );

END;
$function$;

CREATE FUNCTION public.ayuda_crear_reporte(p_categoria text, p_titulo text, p_descripcion text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_uid text;

    v_titulo text;

    v_descripcion text;

    v_fecha timestamptz;

    v_reporte admin_privado.ayuda_reportes%ROWTYPE;

BEGIN

    -- Obtener identidad exclusivamente desde Firebase

    v_uid :=
        admin_privado.exigir_estudiante_ayuda();


    -- Normalizar contenido

    v_titulo :=
        btrim(p_titulo, E' \t\n\r');

    v_descripcion :=
        btrim(p_descripcion, E' \t\n\r');


    -- Validar categoria

    IF p_categoria IS NULL

       OR p_categoria NOT IN (
           'cuenta_acceso',
           'malla_curricular',
           'horario_academico',
           'calendario_tareas',
           'inteligencia_artificial',
           'notificaciones',
           'interfaz_rendimiento',
           'sugerencias',
           'otros'
       )

    THEN

        RAISE EXCEPTION
            'Categoria de reporte invalida'
            USING ERRCODE = '22023';

    END IF;


    -- Validar titulo

    IF v_titulo IS NULL

       OR char_length(v_titulo)
          NOT BETWEEN 5 AND 150

    THEN

        RAISE EXCEPTION
            'Titulo de reporte invalido'
            USING ERRCODE = '22023';

    END IF;


    -- Validar descripcion

    IF v_descripcion IS NULL

       OR char_length(v_descripcion)
          NOT BETWEEN 10 AND 5000

    THEN

        RAISE EXCEPTION
            'Descripcion de reporte invalida'
            USING ERRCODE = '22023';

    END IF;


    -- 5. Proteccion contra creaciones simultaneas

    PERFORM pg_advisory_xact_lock(

        hashtextextended(
            'educflow:ayuda:crear:' || v_uid,
            0
        )

    );


    -- Comprobar nuevamente identidad y tipo de cuenta

    v_uid :=
        admin_privado.exigir_estudiante_ayuda();

    v_fecha := clock_timestamp();


    -- 6. Limitar creacion excesiva de reportes
    -- Maximo 5 reportes por hora por estudiante

    IF (

        SELECT count(*)

        FROM admin_privado.ayuda_reportes

        WHERE estudiante_uid = v_uid

          AND creado_en >
              v_fecha - interval '1 hour'

    ) >= 5 THEN

        RAISE EXCEPTION
            'Limite temporal de reportes alcanzado'
            USING ERRCODE = 'PT429';

    END IF;


    -- 7. Registrar reporte con valores controlados
    -- exclusivamente por el servidor

    INSERT INTO admin_privado.ayuda_reportes (

        estudiante_uid,

        categoria,

        titulo,

        descripcion,

        prioridad,

        estado,

        creado_en,

        actualizado_en

    )
    VALUES (

        v_uid,

        p_categoria,

        v_titulo,

        v_descripcion,

        'media',

        'abierto',

        v_fecha,

        v_fecha

    )

    RETURNING * INTO v_reporte;


    -- 8. Registrar evento inicial del reporte

    INSERT INTO admin_privado.ayuda_eventos (

        reporte_id,

        actor_uid,

        tipo_actor,

        evento,

        datos_anteriores,

        datos_nuevos,

        creado_en

    )
    VALUES (

        v_reporte.id,

        v_uid,

        'estudiante',

        'creacion',

        '{}'::jsonb,

        jsonb_build_object(

            'estado', v_reporte.estado,

            'prioridad', v_reporte.prioridad,

            'categoria', v_reporte.categoria

        ),

        v_fecha

    );


    -- 9. Devolver resultado al estudiante

    RETURN jsonb_build_object(

        'exito', true,

        'reporte_id', v_reporte.id,

        'categoria', v_reporte.categoria,

        'titulo', v_reporte.titulo,

        'estado', v_reporte.estado,

        'creado_en', v_reporte.creado_en,

        'actualizado_en', v_reporte.actualizado_en

    );

END;
$function$;

CREATE FUNCTION public.ayuda_enviar_mensaje(p_reporte_id uuid, p_contenido text, p_mensaje_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

    RETURN admin_privado.ayuda_registrar_mensaje(

        p_reporte_id,

        p_contenido,

        false,

        false,

        p_mensaje_id

    );

END;
$function$;

CREATE FUNCTION public.ayuda_gestionar_mi_reporte(p_reporte_id uuid, p_accion text, p_detalle text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

    RETURN admin_privado.ayuda_cambiar_ciclo(
        p_reporte_id,
        p_accion,
        p_detalle,
        false
    );

END;
$function$;

CREATE FUNCTION public.ayuda_obtener_mi_reporte(p_reporte_id uuid, p_limite_mensajes integer DEFAULT 50, p_antes_en timestamp with time zone DEFAULT NULL::timestamp with time zone, p_antes_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_uid text;
    v_reporte jsonb;
    v_conversacion jsonb;

BEGIN

    -- Verificar identidad del estudiante

    v_uid :=
        admin_privado.exigir_estudiante_ayuda();


    -- Validar identificador

    IF p_reporte_id IS NULL THEN
        RAISE EXCEPTION 'Identificador obligatorio'
            USING ERRCODE = '22023';
    END IF;


    -- Validar limite de mensajes

    IF p_limite_mensajes IS NULL
       OR p_limite_mensajes NOT BETWEEN 1 AND 100
    THEN
        RAISE EXCEPTION 'Limite de mensajes invalido'
            USING ERRCODE = '22023';
    END IF;


    -- Validar cursor

    IF (p_antes_en IS NULL)
        <> (p_antes_id IS NULL)
    THEN
        RAISE EXCEPTION 'Cursor incompleto'
            USING ERRCODE = '22023';
    END IF;


    -- Consultar reporte sin revelar
    -- identidad de administradores

    SELECT jsonb_build_object(

        'id', r.id,

        'categoria', r.categoria,

        'titulo', r.titulo,

        'descripcion', r.descripcion,

        'estado', r.estado,

        'resuelto_en', r.resuelto_en,

        'cerrado_en', r.cerrado_en,

        'creado_en', r.creado_en,

        'actualizado_en', r.actualizado_en

    )

    INTO v_reporte

    FROM admin_privado.ayuda_reportes r

    WHERE r.id = p_reporte_id

      AND r.estudiante_uid = v_uid;


    -- Impedir acceso a reportes ajenos

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Reporte no encontrado'
            USING ERRCODE = 'P0002';
    END IF;


    -- Consultar conversacion con identidad protegida

    WITH candidatos AS (

        SELECT

            m.id,

            m.tipo_autor,

            CASE

                WHEN m.tipo_autor = 'administrador'

                THEN 'Soporte'

                ELSE 'Tú'

            END AS autor_nombre,

            m.contenido,

            m.solicita_respuesta,

            m.creado_en

        FROM admin_privado.ayuda_mensajes m

        WHERE m.reporte_id = p_reporte_id

          AND (
              p_antes_en IS NULL

              OR (m.creado_en, m.id)
                  < (p_antes_en, p_antes_id)
          )

        ORDER BY m.creado_en DESC, m.id DESC

        LIMIT (p_limite_mensajes + 1)

    ),

    pagina AS (

        SELECT *

        FROM candidatos

        ORDER BY creado_en DESC, id DESC

        LIMIT p_limite_mensajes

    )

    SELECT jsonb_build_object(

        'mensajes', (

            SELECT COALESCE(

                jsonb_agg(
                    to_jsonb(p)
                    ORDER BY p.creado_en ASC, p.id ASC
                ),

                '[]'::jsonb

            )

            FROM pagina p

        ),

        'hay_mas', (

            SELECT count(*) > p_limite_mensajes
            FROM candidatos

        ),

        'siguiente_cursor',

            CASE

                WHEN (
                    SELECT count(*) > p_limite_mensajes
                    FROM candidatos
                )

                THEN (

                    SELECT jsonb_build_object(

                        'antes_en', creado_en,

                        'antes_id', id

                    )

                    FROM pagina

                    ORDER BY creado_en ASC, id ASC

                    LIMIT 1

                )

                ELSE NULL

            END

    )

    INTO v_conversacion;


    RETURN jsonb_build_object(

        'reporte', v_reporte,

        'conversacion', v_conversacion

    );

END;
$function$;

CREATE TRIGGER proteger_administrador_titular BEFORE DELETE OR UPDATE ON admin_privado.administradores FOR EACH ROW EXECUTE FUNCTION admin_privado.proteger_titular();

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA admin_privado FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION
  public.admin_ayuda_consultar_reportes(text, text, text, text, integer, timestamp with time zone, uuid),
  public.admin_ayuda_enviar_mensaje(uuid, text, boolean, uuid),
  public.admin_ayuda_gestionar_reporte(uuid, text, text, text),
  public.admin_ayuda_listar_responsables(),
  public.admin_ayuda_obtener_reporte(uuid, integer, timestamp with time zone, uuid, integer, timestamp with time zone, uuid),
  public.admin_ayuda_resolver_reporte(uuid, text, text),
  public.admin_ayuda_resumen_operativo(),
  public.admin_consultar_auditoria(integer, text, timestamp with time zone, uuid),
  public.admin_consultar_solicitudes_criticas(text, integer, timestamp with time zone, uuid),
  public.admin_consultar_solicitudes_informacion(text, integer, timestamp with time zone, uuid),
  public.admin_contexto_actual(),
  public.admin_gestionar_administrador(text, text, text, text),
  public.admin_listar_administradores(),
  public.admin_resolver_solicitud_critica(uuid, text, text),
  public.admin_resolver_solicitud_informacion(uuid, text, text),
  public.admin_solicitar_accion_critica(text, text, text, text, text),
  public.admin_solicitar_creacion(text, text, text),
  public.admin_solicitar_informacion(text, text, text),
  public.ayuda_consultar_estadisticas(date),
  public.ayuda_consultar_mis_reportes(text, integer, timestamp with time zone, uuid),
  public.ayuda_crear_reporte(text, text, text),
  public.ayuda_enviar_mensaje(uuid, text, uuid),
  public.ayuda_gestionar_mi_reporte(uuid, text, text),
  public.ayuda_obtener_mi_reporte(uuid, integer, timestamp with time zone, uuid)
  FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
  public.admin_ayuda_consultar_reportes(text, text, text, text, integer, timestamp with time zone, uuid),
  public.admin_ayuda_enviar_mensaje(uuid, text, boolean, uuid),
  public.admin_ayuda_gestionar_reporte(uuid, text, text, text),
  public.admin_ayuda_listar_responsables(),
  public.admin_ayuda_obtener_reporte(uuid, integer, timestamp with time zone, uuid, integer, timestamp with time zone, uuid),
  public.admin_ayuda_resolver_reporte(uuid, text, text),
  public.admin_ayuda_resumen_operativo(),
  public.admin_consultar_auditoria(integer, text, timestamp with time zone, uuid),
  public.admin_consultar_solicitudes_criticas(text, integer, timestamp with time zone, uuid),
  public.admin_consultar_solicitudes_informacion(text, integer, timestamp with time zone, uuid),
  public.admin_contexto_actual(),
  public.admin_gestionar_administrador(text, text, text, text),
  public.admin_listar_administradores(),
  public.admin_resolver_solicitud_critica(uuid, text, text),
  public.admin_resolver_solicitud_informacion(uuid, text, text),
  public.admin_solicitar_accion_critica(text, text, text, text, text),
  public.admin_solicitar_creacion(text, text, text),
  public.admin_solicitar_informacion(text, text, text),
  public.ayuda_consultar_estadisticas(date),
  public.ayuda_consultar_mis_reportes(text, integer, timestamp with time zone, uuid),
  public.ayuda_crear_reporte(text, text, text),
  public.ayuda_enviar_mensaje(uuid, text, uuid),
  public.ayuda_gestionar_mi_reporte(uuid, text, text),
  public.ayuda_obtener_mi_reporte(uuid, integer, timestamp with time zone, uuid)
  TO authenticated;

-- Cerrar la instalación si un privilegio por defecto del entorno añadió
-- otro concesionario a los objetos de la línea base.
DO $privilegios$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_namespace n
    CROSS JOIN LATERAL aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
    WHERE n.nspname = 'admin_privado' AND a.grantee <> n.nspowner
  ) OR EXISTS (
    SELECT 1
    FROM pg_class c
    CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    WHERE c.relnamespace = 'admin_privado'::regnamespace
      AND c.relkind = 'r' AND a.grantee <> c.relowner
  ) OR EXISTS (
    SELECT 1
    FROM pg_proc p
    CROSS JOIN LATERAL aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
    WHERE (
      p.pronamespace = 'admin_privado'::regnamespace AND a.grantee <> p.proowner
    ) OR (
      p.oid IN (
        'public.admin_ayuda_consultar_reportes(text, text, text, text, integer, timestamp with time zone, uuid)'::regprocedure,
        'public.admin_ayuda_enviar_mensaje(uuid, text, boolean, uuid)'::regprocedure,
        'public.admin_ayuda_gestionar_reporte(uuid, text, text, text)'::regprocedure,
        'public.admin_ayuda_listar_responsables()'::regprocedure,
        'public.admin_ayuda_obtener_reporte(uuid, integer, timestamp with time zone, uuid, integer, timestamp with time zone, uuid)'::regprocedure,
        'public.admin_ayuda_resolver_reporte(uuid, text, text)'::regprocedure,
        'public.admin_ayuda_resumen_operativo()'::regprocedure,
        'public.admin_consultar_auditoria(integer, text, timestamp with time zone, uuid)'::regprocedure,
        'public.admin_consultar_solicitudes_criticas(text, integer, timestamp with time zone, uuid)'::regprocedure,
        'public.admin_consultar_solicitudes_informacion(text, integer, timestamp with time zone, uuid)'::regprocedure,
        'public.admin_contexto_actual()'::regprocedure,
        'public.admin_gestionar_administrador(text, text, text, text)'::regprocedure,
        'public.admin_listar_administradores()'::regprocedure,
        'public.admin_resolver_solicitud_critica(uuid, text, text)'::regprocedure,
        'public.admin_resolver_solicitud_informacion(uuid, text, text)'::regprocedure,
        'public.admin_solicitar_accion_critica(text, text, text, text, text)'::regprocedure,
        'public.admin_solicitar_creacion(text, text, text)'::regprocedure,
        'public.admin_solicitar_informacion(text, text, text)'::regprocedure,
        'public.ayuda_consultar_estadisticas(date)'::regprocedure,
        'public.ayuda_consultar_mis_reportes(text, integer, timestamp with time zone, uuid)'::regprocedure,
        'public.ayuda_crear_reporte(text, text, text)'::regprocedure,
        'public.ayuda_enviar_mensaje(uuid, text, uuid)'::regprocedure,
        'public.ayuda_gestionar_mi_reporte(uuid, text, text)'::regprocedure,
        'public.ayuda_obtener_mi_reporte(uuid, integer, timestamp with time zone, uuid)'::regprocedure
      ) AND a.grantee <> p.proowner
        AND (a.grantee <> 'authenticated'::regrole OR a.privilege_type <> 'EXECUTE' OR a.is_grantable)
    )
  ) THEN
    RAISE EXCEPTION 'Los privilegios resultantes no coinciden con la línea base administrativa';
  END IF;
END;
$privilegios$;

COMMIT;
