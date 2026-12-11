BEGIN;

CREATE UNIQUE INDEX auditoria_fin_mantenimiento_por_solicitud
  ON admin_privado.auditoria_administrativa(objetivo_uid)
  WHERE accion='mantenimiento.finalizar_automatico' AND objetivo_uid<>'estado_operativo';

CREATE OR REPLACE FUNCTION admin_privado.finalizar_mantenimiento_vencido()
RETURNS boolean LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  operativo admin_privado.estado_operativo;
BEGIN
  SELECT * INTO STRICT operativo FROM admin_privado.estado_operativo WHERE unica FOR UPDATE;
  IF NOT operativo.mantenimiento_activo OR operativo.fin IS NULL OR operativo.fin>clock_timestamp() THEN
    RETURN false;
  END IF;
  UPDATE admin_privado.estado_operativo SET mantenimiento_activo=false,
    solicitud_mantenimiento_id=NULL,titulo=NULL,descripcion=NULL,inicio=NULL,fin=NULL WHERE unica;
  INSERT INTO admin_privado.auditoria_administrativa
    (actor_uid,objetivo_uid,accion,motivo,datos_anteriores,datos_nuevos)
  VALUES ('pg_cron',coalesce(operativo.solicitud_mantenimiento_id::text,'estado_operativo'),
    'mantenimiento.finalizar_automatico','Fin de la ventana autorizada',
    jsonb_build_object('mantenimiento_activo',true,'inicio',operativo.inicio,'fin',operativo.fin),
    jsonb_build_object('mantenimiento_activo',false,'ejecutada',true,'fin',operativo.fin))
  ON CONFLICT (objetivo_uid)
    WHERE accion='mantenimiento.finalizar_automatico' AND objetivo_uid<>'estado_operativo'
    DO NOTHING;
  RETURN true;
END;
$$;

COMMIT;
