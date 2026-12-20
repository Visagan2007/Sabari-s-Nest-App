-- Migration: Private push outbox, payment webhook idempotency log, Ed25519 signing keys,
--            and outpass signature columns + forge guard
-- Timestamp: 2026-12-19

BEGIN;

-- ============================================================================
-- 1. PRIVATE SCHEMA GUARD
-- ============================================================================
-- Keep USAGE granted to authenticated so existing RLS helper functions
-- (private.is_staff, private.is_approved_or_staff, private.can_edit_meal)
-- continue to resolve. New private tables and trigger functions below revoke
-- ALL privileges from PUBLIC, anon, and authenticated.
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

-- ============================================================================
-- 2. PRIVATE PUSH OUTBOX (RUST WORKER QUEUE)
-- ============================================================================
CREATE TABLE IF NOT EXISTS private.push_outbox (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  notification_id uuid REFERENCES public.notifications(id) ON DELETE CASCADE,
  user_id uuid,
  title text,
  message text,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'sent', 'failed')),
  attempts integer NOT NULL DEFAULT 0
    CHECK (attempts >= 0),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_push_outbox_pending
  ON private.push_outbox (next_attempt_at, created_at)
  WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_push_outbox_notification_id
  ON private.push_outbox (notification_id);

ALTER TABLE private.push_outbox ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.push_outbox FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE private.push_outbox TO service_role;

-- ============================================================================
-- 3. PRIVATE PAYMENT WEBHOOK IDEMPOTENCY LOG
-- ============================================================================
CREATE TABLE IF NOT EXISTS private.payment_webhook_events (
  provider text NOT NULL CHECK (length(trim(provider)) > 0),
  event_id text NOT NULL CHECK (length(trim(event_id)) > 0),
  invoice_id uuid REFERENCES public.rent_ledger(id) ON DELETE SET NULL,
  amount numeric CHECK (
    amount IS NULL OR (
      amount >= 0 AND amount::text NOT IN ('NaN', 'Infinity', '-Infinity')
    )
  ),
  received_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (provider, event_id)
);

CREATE INDEX IF NOT EXISTS idx_payment_webhook_events_invoice_id
  ON private.payment_webhook_events (invoice_id);

ALTER TABLE private.payment_webhook_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.payment_webhook_events FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE private.payment_webhook_events TO service_role;

-- ============================================================================
-- 4. PUBLIC ED25519 SIGNING KEYS REGISTRY (READ-ONLY ACTIVE KEYS FOR APPROVED)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.signing_keys (
  kid text PRIMARY KEY CHECK (length(trim(kid)) > 0),
  algorithm text NOT NULL DEFAULT 'ed25519'
    CHECK (algorithm = 'ed25519'),
  public_key_b64 text NOT NULL
    CHECK (length(trim(public_key_b64)) > 0),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.signing_keys ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS signing_keys_read ON public.signing_keys;
CREATE POLICY signing_keys_read ON public.signing_keys
  FOR SELECT TO authenticated
  USING ((SELECT private.is_approved_or_staff()) AND is_active = true);

REVOKE ALL ON TABLE public.signing_keys FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.signing_keys TO authenticated;
GRANT ALL ON TABLE public.signing_keys TO service_role;

-- ============================================================================
-- 5. OUTPASS SIGNATURE METADATA & RESIDENT FORGE GUARD
-- ============================================================================
ALTER TABLE public.outpasses
  ADD COLUMN IF NOT EXISTS qr_signature text;
ALTER TABLE public.outpasses
  ADD COLUMN IF NOT EXISTS signed_kid text;

DROP POLICY IF EXISTS outpasses_insert ON public.outpasses;
CREATE POLICY outpasses_insert ON public.outpasses FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.is_approved_or_staff())
    AND student_id = (SELECT auth.uid())
    AND lower(status) = 'pending'
    AND approved_by IS NULL
    AND qr_signature IS NULL
    AND signed_kid IS NULL
    AND return_time > departure_time
    AND return_time > now()
    AND departure_time >= now() - interval '1 minute'
  );

-- ============================================================================
-- 6. NOTIFICATIONS -> PUSH OUTBOX TRIGGER + LISTEN/NOTIFY WAKEUP
-- ============================================================================
CREATE OR REPLACE FUNCTION private.enqueue_push_outbox()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO private.push_outbox (notification_id, user_id, title, message, status)
  VALUES (NEW.id, NEW.user_id, NEW.title, NEW.message, 'pending');

  PERFORM pg_catalog.pg_notify('push_outbox_wakeup', NEW.id::text);
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.enqueue_push_outbox() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.enqueue_push_outbox() TO service_role;

DROP TRIGGER IF EXISTS trg_notifications_enqueue_push_outbox ON public.notifications;
CREATE TRIGGER trg_notifications_enqueue_push_outbox
  AFTER INSERT ON public.notifications
  FOR EACH ROW
  EXECUTE FUNCTION private.enqueue_push_outbox();

COMMIT;
