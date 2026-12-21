-- Migration: Private outpass signing queue & enqueue trigger for Rust worker
-- Timestamp: 2026-12-21

BEGIN;

-- ============================================================================
-- 1. PRIVATE OUTPASS SIGNING QUEUE
-- ============================================================================
CREATE TABLE IF NOT EXISTS private.outpass_signing_queue (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  outpass_id uuid UNIQUE NOT NULL REFERENCES public.outpasses(id) ON DELETE CASCADE,
  student_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'signed', 'failed')),
  attempts integer NOT NULL DEFAULT 0
    CHECK (attempts >= 0),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  leased_until timestamptz,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_outpass_signing_queue_pending
  ON private.outpass_signing_queue (next_attempt_at, created_at)
  WHERE status = 'pending';

ALTER TABLE private.outpass_signing_queue ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.outpass_signing_queue FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE private.outpass_signing_queue TO service_role;

-- ============================================================================
-- 2. OUTPASSES -> SIGNING QUEUE TRIGGER + LISTEN/NOTIFY WAKEUP
-- ============================================================================
CREATE OR REPLACE FUNCTION private.enqueue_outpass_signing()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF lower(NEW.status) = 'approved'
     AND NEW.qr_signature IS NULL
     AND NEW.return_time > now()
     AND NEW.student_id IS NOT NULL THEN
    INSERT INTO private.outpass_signing_queue (outpass_id, student_id, status)
    VALUES (NEW.id, NEW.student_id, 'pending')
    ON CONFLICT (outpass_id) DO NOTHING;

    IF FOUND THEN
      PERFORM pg_catalog.pg_notify('outpass_sign_wakeup', NEW.id::text);
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.enqueue_outpass_signing() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.enqueue_outpass_signing() TO service_role;

DROP TRIGGER IF EXISTS trg_outpasses_enqueue_signing ON public.outpasses;
CREATE TRIGGER trg_outpasses_enqueue_signing
  AFTER INSERT OR UPDATE ON public.outpasses
  FOR EACH ROW
  EXECUTE FUNCTION private.enqueue_outpass_signing();

COMMIT;
