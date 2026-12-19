-- Migration: Partial rent payment RPC, cron-safe invoice generation, and automatic notifications triggers
-- Timestamp: 2026-12-18

BEGIN;

-- ============================================================================
-- 1. Atomic Partial / Full Rent Payment RPC
-- ============================================================================
CREATE OR REPLACE FUNCTION public.record_rent_payment(
  p_invoice_id uuid,
  p_payment_amount numeric,
  p_payment_method text DEFAULT NULL,
  p_reference text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_row public.rent_ledger%ROWTYPE;
  v_new_paid numeric;
  v_next_status text;
  v_method text := NULLIF(trim(COALESCE(p_payment_method, '')), '');
  v_ref text := NULLIF(trim(COALESCE(p_reference, '')), '');
BEGIN
  PERFORM private.assert_staff_or_service('Only staff can record rent payments');

  IF p_invoice_id IS NULL OR p_payment_amount IS NULL OR p_payment_amount <= 0 THEN
    RAISE EXCEPTION 'Invoice ID and positive payment amount are required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_row
  FROM public.rent_ledger
  WHERE id = p_invoice_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice not found' USING ERRCODE = 'P0002';
  END IF;

  v_new_paid := COALESCE(v_row.amount_paid, 0) + p_payment_amount;
  v_next_status := CASE
    WHEN COALESCE(v_row.amount_due, 0) > 0 AND v_new_paid >= v_row.amount_due THEN 'paid'
    WHEN v_new_paid > 0 THEN 'partial'
    ELSE 'pending'
  END;

  UPDATE public.rent_ledger
  SET amount_paid = v_new_paid,
      status = v_next_status,
      payment_method = COALESCE(v_method, payment_method),
      upi_reference = COALESCE(v_ref, upi_reference)
  WHERE id = p_invoice_id;

  RETURN jsonb_build_object(
    'id', p_invoice_id,
    'amount_paid', v_new_paid,
    'status', v_next_status
  );
END;
$$;

REVOKE ALL ON FUNCTION public.record_rent_payment(uuid, numeric, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_rent_payment(uuid, numeric, text, text) TO authenticated, service_role;

-- ============================================================================
-- 2. Harden Monthly Rent Generation RPC for Staff + Service Role / pg_cron
-- ============================================================================
CREATE OR REPLACE FUNCTION public.generate_monthly_rent_invoices()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  inserted_count integer;
BEGIN
  PERFORM private.assert_staff_or_service('Only staff can generate invoices');

  INSERT INTO public.rent_ledger (resident_id, month_year, amount_due, amount_paid, due_date, status)
  SELECT
    p.id,
    to_char(now() AT TIME ZONE 'Asia/Kolkata', 'FMMonth YYYY'),
    COALESCE(last_invoice.amount_due, 8500),
    0,
    (date_trunc('month', now() AT TIME ZONE 'Asia/Kolkata') + interval '7 days')::date,
    'pending'
  FROM public.profiles p
  LEFT JOIN LATERAL (
    SELECT r.amount_due FROM public.rent_ledger r
    WHERE r.resident_id = p.id
    ORDER BY r.created_at DESC, r.id DESC
    LIMIT 1
  ) last_invoice ON true
  WHERE p.role IN ('student', 'professional')
    AND p.room_no IS NOT NULL
    AND trim(p.room_no) <> ''
  ON CONFLICT (resident_id, month_year) DO NOTHING;

  GET DIAGNOSTICS inserted_count = ROW_COUNT;
  RETURN inserted_count;
END;
$$;

REVOKE ALL ON FUNCTION public.generate_monthly_rent_invoices() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_monthly_rent_invoices() TO authenticated, service_role;

-- ============================================================================
-- 3. Automatic In-App Notification Triggers
-- ============================================================================
CREATE OR REPLACE FUNCTION private.notify_on_profile_approval()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF OLD.is_approved IS DISTINCT FROM NEW.is_approved
     AND NEW.is_approved = true
     AND NEW.role IN ('student', 'professional') THEN
    INSERT INTO public.notifications (user_id, title, message)
    VALUES (
      NEW.id,
      'Account Approved',
      'Your hostel resident account is now active.'
    );
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.notify_on_profile_approval() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_profile_approval ON public.profiles;
CREATE TRIGGER trg_notify_profile_approval
  AFTER UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION private.notify_on_profile_approval();

CREATE OR REPLACE FUNCTION private.notify_on_outpass_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_status text := lower(trim(COALESCE(NEW.status, '')));
BEGIN
  IF OLD.status IS DISTINCT FROM NEW.status
     AND v_status IN ('approved', 'rejected', 'expired')
     AND NEW.student_id IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, title, message)
    VALUES (
      NEW.student_id,
      'Outpass ' || initcap(v_status),
      'Your outpass to ' || COALESCE(NULLIF(trim(NEW.destination), ''), 'your destination') || ' is ' || v_status || '.'
    );
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.notify_on_outpass_change() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_outpass_change ON public.outpasses;
CREATE TRIGGER trg_notify_outpass_change
  AFTER UPDATE ON public.outpasses
  FOR EACH ROW
  EXECUTE FUNCTION private.notify_on_outpass_change();

CREATE OR REPLACE FUNCTION private.notify_on_ticket_status()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF OLD.status IS DISTINCT FROM NEW.status AND NEW.student_id IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, title, message)
    VALUES (
      NEW.student_id,
      'Ticket Update',
      'Issue "' || COALESCE(NULLIF(trim(NEW.title), ''), 'Support ticket') || '" is now ' || COALESCE(NULLIF(trim(NEW.status), ''), 'updated') || '.'
    );
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.notify_on_ticket_status() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_ticket_status ON public.tickets;
CREATE TRIGGER trg_notify_ticket_status
  AFTER UPDATE ON public.tickets
  FOR EACH ROW
  EXECUTE FUNCTION private.notify_on_ticket_status();

CREATE OR REPLACE FUNCTION private.notify_on_ticket_comment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_ticket record;
BEGIN
  IF COALESCE(NEW.is_internal, false) THEN
    RETURN NEW;
  END IF;

  SELECT student_id, title INTO v_ticket
  FROM public.tickets
  WHERE id = NEW.ticket_id;

  IF NOT FOUND OR v_ticket.student_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF NEW.user_id IS DISTINCT FROM v_ticket.student_id THEN
    INSERT INTO public.notifications (user_id, title, message)
    VALUES (
      v_ticket.student_id,
      'New Reply on Ticket',
      'Hostel staff replied to "' || COALESCE(NULLIF(trim(v_ticket.title), ''), 'your ticket') || '".'
    );
  ELSE
    INSERT INTO public.notifications (user_id, title, message)
    SELECT
      p.id,
      'Resident Reply on Ticket',
      'New reply on "' || COALESCE(NULLIF(trim(v_ticket.title), ''), 'support ticket') || '".'
    FROM public.profiles p
    WHERE p.role IN ('admin', 'warden', 'staff')
      AND p.is_approved = true;
  END IF;

  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.notify_on_ticket_comment() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_ticket_comment ON public.ticket_comments;
CREATE TRIGGER trg_notify_ticket_comment
  AFTER INSERT ON public.ticket_comments
  FOR EACH ROW
  EXECUTE FUNCTION private.notify_on_ticket_comment();

CREATE OR REPLACE FUNCTION private.notify_on_rent_ledger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.resident_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.notifications (user_id, title, message)
    VALUES (
      NEW.resident_id,
      'New Rent Invoice',
      'Invoice for ' || COALESCE(NEW.month_year, 'this month') || ' (Rs. ' || round(COALESCE(NEW.amount_due, 0))::text || ') has been generated.'
    );
  ELSIF TG_OP = 'UPDATE'
     AND OLD.amount_paid IS DISTINCT FROM NEW.amount_paid
     AND COALESCE(NEW.amount_paid, 0) > COALESCE(OLD.amount_paid, 0) THEN
    INSERT INTO public.notifications (user_id, title, message)
    VALUES (
      NEW.resident_id,
      'Payment Recorded',
      'Payment recorded for ' || COALESCE(NEW.month_year, 'rent') || '. Status: ' || COALESCE(NULLIF(trim(NEW.status), ''), 'updated') || '.'
    );
  END IF;

  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.notify_on_rent_ledger() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_rent_ledger ON public.rent_ledger;
CREATE TRIGGER trg_notify_rent_ledger
  AFTER INSERT OR UPDATE ON public.rent_ledger
  FOR EACH ROW
  EXECUTE FUNCTION private.notify_on_rent_ledger();

-- ============================================================================
-- 4. Realtime Publication + Monthly pg_cron Schedule
-- ============================================================================
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
     AND EXISTS (
       SELECT 1 FROM information_schema.tables
       WHERE table_schema = 'public' AND table_name = 'notifications'
     ) THEN
    EXECUTE 'ALTER TABLE public.notifications REPLICA IDENTITY FULL';
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'notifications'
    ) THEN
      EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications';
    END IF;
  END IF;
END $$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    BEGIN
      IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'generate-monthly-rent-invoices') THEN
        PERFORM cron.unschedule('generate-monthly-rent-invoices');
      END IF;
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
    PERFORM cron.schedule(
      'generate-monthly-rent-invoices',
      '5 0 1 * *',
      'SELECT public.generate_monthly_rent_invoices();'
    );
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'Skipping monthly rent cron setup: %', SQLERRM;
END $$;

COMMIT;
