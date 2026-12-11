BEGIN;

CREATE FUNCTION public.admin_alcance_notificacion_masiva() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM admin_privado.exigir_permiso('notificaciones.masivas');
  RETURN (SELECT jsonb_build_object('cuentas_registradas',count(*))
    FROM public.usuarios u
    LEFT JOIN admin_privado.acceso_estudiantil a ON a.uid=u.uid
    CROSS JOIN admin_privado.configuracion_panel c
    WHERE c.unica AND admin_privado.uid_es_estudiante(u.uid)
      AND (a.estado IS NULL OR a.estado IN ('activo','reactivado'))
      AND (NOT c.piloto_restringido OR (admin_privado.piloto_autorizado(u.uid)
        AND coalesce(u.nivel_educativo,'') IN ('','superior'))));
END;
$$;
REVOKE ALL ON FUNCTION public.admin_alcance_notificacion_masiva() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_alcance_notificacion_masiva() TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
