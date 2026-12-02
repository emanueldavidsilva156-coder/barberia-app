-- 005 · Cerrar las sesiones de todo el equipo después de una actualización.
--
-- No borra ni cambia ningún dato existente. Se puede ejecutar más de una vez.
--
-- La administración toca "Cerrar todas las sesiones" en Configuración. Cada
-- celular que tenga la app abierta (o la abra después) ve que la sesión es
-- anterior a ese momento, cierra la sesión y recarga la página, así baja la
-- versión nueva. La sesión de quien tocó el botón no se cierra.

BEGIN;

CREATE TABLE IF NOT EXISTS public.app_control (
  id BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
  sessions_reset_at TIMESTAMPTZ,
  sessions_reset_by UUID
);
INSERT INTO public.app_control (id) VALUES (true) ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.app_control ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.app_control FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.app_control TO authenticated;

DROP POLICY IF EXISTS "equipo ve el control de la app" ON public.app_control;
CREATE POLICY "equipo ve el control de la app" ON public.app_control FOR SELECT TO authenticated USING ((SELECT public.bf_is_active_user()));

CREATE OR REPLACE FUNCTION public.bf_force_logout()
RETURNS TIMESTAMPTZ
LANGUAGE PLPGSQL
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_at TIMESTAMPTZ := now();
  v_changer TEXT;
BEGIN
  IF NOT public.bf_is_admin() THEN
    RAISE EXCEPTION 'Solo la administración puede cerrar las sesiones.';
  END IF;

  UPDATE public.app_control SET sessions_reset_at = v_at, sessions_reset_by = auth.uid() WHERE id;

  SELECT display_name INTO v_changer FROM public.profiles WHERE user_id = auth.uid();
  INSERT INTO public.audit_log (table_name, record_id, action, new_data, reason, changed_by, changed_by_name)
  VALUES ('app_control', 'sesiones', 'UPDATE', jsonb_build_object('sessions_reset_at', v_at),
          'Cerró las sesiones de todos para actualizar la app', auth.uid(), COALESCE(v_changer, 'Sistema'));
  RETURN v_at;
END;
$$;

REVOKE ALL ON FUNCTION public.bf_force_logout() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bf_force_logout() TO authenticated;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (
       SELECT 1 FROM pg_publication_tables
       WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'app_control'
     ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.app_control;
  END IF;
END;
$$;

COMMIT;
