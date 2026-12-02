-- 004 · Ingresos de efectivo (cambio para el vuelto) y retiros de efectivo de los socios.
--
-- No borra ni cambia ningún dato existente. Se puede ejecutar más de una vez.
--
-- - Retiro de efectivo: es un egreso con categoría 'retiro' a cargo de un socio
--   (por ejemplo Ema). Sale de la caja y se descuenta de la parte de ese socio,
--   no de la sociedad. Los retiros de los barberos se siguen cargando como
--   adelanto de sueldo.
-- - Ingreso de efectivo: plata que entra a la caja sin ser una venta (por
--   ejemplo, cambio para dar vuelto). La carga la administración y la ve todo el
--   equipo. Suma al efectivo de la caja, pero no a las ventas ni a las liquidaciones.

BEGIN;

ALTER TABLE public.expenses DROP CONSTRAINT IF EXISTS expenses_category_check;
ALTER TABLE public.expenses ADD CONSTRAINT expenses_category_check
  CHECK (category IN ('insumos', 'agua', 'limpieza', 'varios', 'retiro'));

ALTER TABLE public.expenses DROP CONSTRAINT IF EXISTS expenses_retiro_socio_check;
ALTER TABLE public.expenses ADD CONSTRAINT expenses_retiro_socio_check
  CHECK (category <> 'retiro' OR charged_to_barber_id IS NOT NULL);

CREATE TABLE IF NOT EXISTS public.cash_deposits (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  movement_date DATE NOT NULL DEFAULT public.bf_today(),
  amount NUMERIC(12,2) NOT NULL CHECK (amount > 0),
  note TEXT NOT NULL DEFAULT '',
  voided BOOLEAN NOT NULL DEFAULT false,
  void_reason TEXT,
  voided_by UUID,
  voided_at TIMESTAMPTZ,
  edit_reason TEXT,
  created_by UUID,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_by UUID,
  updated_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS cash_deposits_date_idx ON public.cash_deposits (movement_date);

-- Quién y cuándo, mes cerrado, anulación con motivo e historial: lo mismo que el resto.
DROP TRIGGER IF EXISTS bf_guard ON public.cash_deposits;
CREATE TRIGGER bf_guard BEFORE INSERT OR UPDATE OR DELETE ON public.cash_deposits
  FOR EACH ROW EXECUTE FUNCTION public.bf_guard();

ALTER TABLE public.cash_deposits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.cash_deposits FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.cash_deposits TO authenticated;

DROP POLICY IF EXISTS "equipo ve ingresos de efectivo" ON public.cash_deposits;
DROP POLICY IF EXISTS "admin carga ingresos de efectivo" ON public.cash_deposits;
DROP POLICY IF EXISTS "admin corrige ingresos de efectivo" ON public.cash_deposits;
CREATE POLICY "equipo ve ingresos de efectivo" ON public.cash_deposits FOR SELECT TO authenticated USING ((SELECT public.bf_is_active_user()));
CREATE POLICY "admin carga ingresos de efectivo" ON public.cash_deposits FOR INSERT TO authenticated WITH CHECK ((SELECT public.bf_is_admin()));
CREATE POLICY "admin corrige ingresos de efectivo" ON public.cash_deposits FOR UPDATE TO authenticated USING ((SELECT public.bf_is_admin())) WITH CHECK ((SELECT public.bf_is_admin()));

-- La conciliación de caja suma los ingresos de efectivo.
CREATE OR REPLACE FUNCTION public.bf_money_flows(p_kind TEXT, p_from DATE, p_to DATE)
RETURNS JSONB
LANGUAGE PLPGSQL
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_in_method TEXT := CASE p_kind WHEN 'caja' THEN 'efectivo' WHEN 'banco' THEN 'transferencia' END;
  v_out_method TEXT := CASE p_kind WHEN 'caja' THEN 'efectivo' WHEN 'banco' THEN 'banco' END;
  v_sales NUMERIC;
  v_deposits NUMERIC := 0;
  v_expenses NUMERIC;
  v_advances NUMERIC;
  v_payments NUMERIC;
  v_fixed NUMERIC;
BEGIN
  IF NOT public.bf_is_admin() THEN
    RAISE EXCEPTION 'No autorizado';
  END IF;
  IF v_in_method IS NULL THEN
    RAISE EXCEPTION 'Tipo de conciliación inválido';
  END IF;

  SELECT COALESCE(sum(amount + tip), 0) INTO v_sales FROM public.sales
  WHERE NOT voided AND payment_method = v_in_method AND movement_date BETWEEN p_from AND p_to;
  IF p_kind = 'caja' THEN
    SELECT COALESCE(sum(amount), 0) INTO v_deposits FROM public.cash_deposits
    WHERE NOT voided AND movement_date BETWEEN p_from AND p_to;
  END IF;
  SELECT COALESCE(sum(amount), 0) INTO v_expenses FROM public.expenses
  WHERE NOT voided AND payment_method = v_out_method AND movement_date BETWEEN p_from AND p_to;
  SELECT COALESCE(sum(amount), 0) INTO v_advances FROM public.salary_advances
  WHERE NOT voided AND payment_method = v_out_method AND movement_date BETWEEN p_from AND p_to;
  SELECT COALESCE(sum(amount), 0) INTO v_payments FROM public.barber_payments
  WHERE NOT voided AND payment_method = v_out_method AND movement_date BETWEEN p_from AND p_to;
  SELECT COALESCE(sum(amount), 0) INTO v_fixed FROM public.fixed_expenses
  WHERE payment_method = v_out_method AND movement_date BETWEEN p_from AND p_to;

  RETURN jsonb_build_object(
    'sales_in', v_sales,
    'deposits_in', v_deposits,
    'expenses_out', v_expenses,
    'advances_out', v_advances,
    'payments_out', v_payments,
    'fixed_out', v_fixed,
    'net', v_sales + v_deposits - v_expenses - v_advances - v_payments - v_fixed
  );
END;
$$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (
       SELECT 1 FROM pg_publication_tables
       WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'cash_deposits'
     ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.cash_deposits;
  END IF;
END;
$$;

COMMIT;
