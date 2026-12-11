BEGIN;

CREATE TABLE public.estado_notificaciones (
  usuario_uid text NOT NULL REFERENCES public.usuarios(uid) ON DELETE CASCADE,
  notificacion_id text NOT NULL CHECK (length(btrim(notificacion_id)) > 0),
  leida boolean NOT NULL DEFAULT false,
  ocultada boolean NOT NULL DEFAULT false,
  actualizada_en timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (usuario_uid, notificacion_id)
);

ALTER TABLE public.estado_notificaciones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.estado_notificaciones FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.estado_notificaciones TO authenticated;

CREATE POLICY estado_notificaciones_propietario ON public.estado_notificaciones
  FOR ALL TO authenticated
  USING (usuario_uid = (SELECT public.current_firebase_uid()))
  WITH CHECK (usuario_uid = (SELECT public.current_firebase_uid()));

NOTIFY pgrst, 'reload schema';
COMMIT;
