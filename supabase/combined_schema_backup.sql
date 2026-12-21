-- ============================================================================
-- SABARI'S NEST — COMPLETE COMBINED SCHEMA BACKUP
-- ============================================================================
-- Combines and reconciles all migrations:
--   - 20241026000000_add_unique_constraints.sql
--   - 20241026000001_security_fixes.sql
--   - 20241026000002_final_security_fixes.sql
--   - outpasses_and_complaints.sql
--   - 20261003_optimizations.sql
--   - 20261003104501_fix_linter_warnings_final.sql
--   - 20261003110500_fix_search_path.sql
--   - 20261003120000_student_payments_rpc_and_itemisation.sql
--   - 20261007111143_audit_hardening.sql
--   - 20261007120000_enable_realtime.sql
--   - 20261016000000_add_resident_approval.sql
--   - 20261214000000_audit_hardening_and_bed_rpcs.sql
--   - 20261218000000_notifications_cron_and_rent_payment.sql
--   - 20261219000000_rust_worker_outbox_and_signatures.sql
--   - 20261220000000_avatar_thumb_rls.sql
--   - 20261221000000_outpass_signing_queue.sql
--   - 20261222000000_scheduler_markers.sql
--
-- Includes base tables, relations, indexes, security-hardened RPCs, triggers,
-- IST-aware views, consolidated RLS policies, seed configuration, and Realtime publication.
-- ============================================================================

BEGIN;

-- ============================================================================
-- 1. EXTENSIONS & SCHEMAS
-- ============================================================================

CREATE SCHEMA IF NOT EXISTS extensions;
DO $$ BEGIN
  CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'pg_net extension not supported in this environment, skipping.';
END $$;

DO $$ BEGIN
  CREATE EXTENSION IF NOT EXISTS pg_cron;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'pg_cron extension not supported in this environment, skipping.';
END $$;

CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

-- ============================================================================
-- 2. SEQUENCES
-- ============================================================================

CREATE SEQUENCE IF NOT EXISTS public.ticket_display_sequence;
REVOKE ALL ON SEQUENCE public.ticket_display_sequence FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SEQUENCE public.ticket_display_sequence TO authenticated;
GRANT ALL ON SEQUENCE public.ticket_display_sequence TO service_role;

-- ============================================================================
-- 3. BASE TABLES
-- ============================================================================

-- 3.1 Profiles
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  name TEXT,
  phone TEXT,
  role TEXT NOT NULL DEFAULT 'student'
    CONSTRAINT profiles_role_check CHECK (role IN ('student', 'professional', 'admin', 'warden', 'staff')),
  institution TEXT,
  guardian_name TEXT,
  guardian_phone TEXT,
  avatar_url TEXT,
  room_no TEXT,
  bed_no TEXT,
  deposit_paid BOOLEAN DEFAULT false,
  security_deposit INTEGER DEFAULT 10000,
  is_approved BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL,
  CONSTRAINT profiles_security_deposit_nonnegative CHECK (security_deposit IS NULL OR security_deposit >= 0)
);

-- 3.2 Rooms & Beds
CREATE TABLE IF NOT EXISTS public.rooms (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  floor_number INTEGER NOT NULL,
  room_number TEXT NOT NULL UNIQUE,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

CREATE TABLE IF NOT EXISTS public.beds (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  room_id UUID REFERENCES public.rooms(id) ON DELETE CASCADE,
  bed_identifier TEXT NOT NULL,
  is_occupied BOOLEAN DEFAULT false,
  resident_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL,
  CONSTRAINT beds_room_id_bed_identifier_key UNIQUE (room_id, bed_identifier)
);

-- 3.3 Ticket Categories
CREATE TABLE IF NOT EXISTS public.categories (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  default_sla_hours INTEGER DEFAULT 48,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

-- 3.4 Rent Ledger
CREATE TABLE IF NOT EXISTS public.rent_ledger (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  resident_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  month_year TEXT NOT NULL,
  amount_due NUMERIC NOT NULL,
  amount_paid NUMERIC DEFAULT 0,
  room_rent NUMERIC,
  mess_charges NUMERIC,
  due_date DATE NOT NULL,
  status TEXT DEFAULT 'pending',
  payment_method TEXT,
  upi_reference TEXT,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

-- 3.5 Outpasses
CREATE TABLE IF NOT EXISTS public.outpasses (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  leave_type TEXT NOT NULL DEFAULT 'Day Out',
  destination TEXT NOT NULL,
  purpose TEXT,
  departure_time TIMESTAMPTZ NOT NULL,
  return_time TIMESTAMPTZ NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending'
    CONSTRAINT outpasses_status_check CHECK (lower(status) IN ('pending', 'approved', 'rejected', 'completed', 'expired')),
  qr_code_data TEXT,
  qr_signature TEXT,
  signed_kid TEXT,
  approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT now() NOT NULL,
  CONSTRAINT outpasses_time_order_check CHECK (return_time > departure_time)
);

-- 3.6 Complaints (Maintenance & General Issues)
CREATE TABLE IF NOT EXISTS public.complaints (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  category TEXT NOT NULL DEFAULT 'Other',
  title TEXT NOT NULL,
  description TEXT,
  priority TEXT NOT NULL DEFAULT 'medium'
    CONSTRAINT complaints_priority_check CHECK (lower(priority) IN ('low', 'medium', 'high', 'urgent')),
  status TEXT NOT NULL DEFAULT 'open'
    CONSTRAINT complaints_status_check CHECK (lower(status) IN ('open', 'assigned', 'in_progress', 'in progress', 'on_hold', 'on hold', 'resolved', 'closed', 'rejected')),
  assigned_to UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  resolution_notes TEXT,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

-- 3.7 Tickets (Help Desk & Support)
CREATE TABLE IF NOT EXISTS public.tickets (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  display_id TEXT DEFAULT ('TKT-' || nextval('public.ticket_display_sequence')::text) UNIQUE,
  student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  category_id UUID REFERENCES public.categories(id) ON DELETE SET NULL,
  title TEXT NOT NULL,
  description TEXT,
  location TEXT,
  priority TEXT NOT NULL DEFAULT 'Medium'
    CHECK (priority IN ('Low', 'Medium', 'High', 'Urgent')),
  status TEXT NOT NULL DEFAULT 'Open'
    CHECK (status IN ('Open', 'Assigned', 'In Progress', 'Resolved', 'Closed', 'On Hold', 'Rejected')),
  assigned_to UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  resolved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

-- Align sequence default with existing tickets if any
SELECT setval(
  'public.ticket_display_sequence',
  greatest(1000, COALESCE((SELECT max(substring(display_id FROM '^TKT-([0-9]+)$')::bigint) FROM public.tickets), 0) + 1),
  false
);

-- 3.8 Ticket Comments & Activity
CREATE TABLE IF NOT EXISTS public.ticket_comments (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  ticket_id UUID NOT NULL REFERENCES public.tickets(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  message TEXT NOT NULL,
  is_internal BOOLEAN DEFAULT false,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

CREATE TABLE IF NOT EXISTS public.ticket_activity (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  ticket_id UUID NOT NULL REFERENCES public.tickets(id) ON DELETE CASCADE,
  actor_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  action TEXT NOT NULL,
  old_value TEXT,
  new_value TEXT,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

-- 3.9 Mess Opt-Ins
CREATE TABLE IF NOT EXISTS public.mess_opt_ins (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  resident_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  opt_in_date DATE NOT NULL,
  meal_type TEXT NOT NULL CHECK (meal_type IN ('breakfast', 'lunch', 'dinner')),
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL,
  CONSTRAINT mess_opt_ins_resident_date_meal_key UNIQUE (resident_id, opt_in_date, meal_type)
);

-- 3.10 In-App Notifications
CREATE TABLE IF NOT EXISTS public.notifications (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id UUID REFERENCES auth.users(id) ON DELETE CASCADE,
  title TEXT,
  message TEXT,
  is_read BOOLEAN DEFAULT false,
  created_at TIMESTAMPTZ DEFAULT now() NOT NULL
);

-- 3.11 Ed25519 Signing Keys Registry
CREATE TABLE IF NOT EXISTS public.signing_keys (
  kid TEXT PRIMARY KEY CHECK (length(trim(kid)) > 0),
  algorithm TEXT NOT NULL DEFAULT 'ed25519'
    CHECK (algorithm = 'ed25519'),
  public_key_b64 TEXT NOT NULL
    CHECK (length(trim(public_key_b64)) > 0),
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3.12 Private Worker Outbox & Webhook Idempotency Log
CREATE TABLE IF NOT EXISTS private.push_outbox (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  notification_id UUID REFERENCES public.notifications(id) ON DELETE CASCADE,
  user_id UUID,
  title TEXT,
  message TEXT,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'sent', 'failed')),
  attempts INTEGER NOT NULL DEFAULT 0
    CHECK (attempts >= 0),
  next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS private.payment_webhook_events (
  provider TEXT NOT NULL CHECK (length(trim(provider)) > 0),
  event_id TEXT NOT NULL CHECK (length(trim(event_id)) > 0),
  invoice_id UUID REFERENCES public.rent_ledger(id) ON DELETE SET NULL,
  amount NUMERIC CHECK (
    amount IS NULL OR (
      amount >= 0 AND amount::text NOT IN ('NaN', 'Infinity', '-Infinity')
    )
  ),
  received_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (provider, event_id)
);

CREATE TABLE IF NOT EXISTS private.outpass_signing_queue (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  outpass_id UUID UNIQUE NOT NULL REFERENCES public.outpasses(id) ON DELETE CASCADE,
  student_id UUID NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'signed', 'failed')),
  attempts INTEGER NOT NULL DEFAULT 0
    CHECK (attempts >= 0),
  next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  leased_until TIMESTAMPTZ,
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS private.scheduler_sent_markers (
  marker_key TEXT PRIMARY KEY CHECK (length(trim(marker_key)) > 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3.13 Storage Buckets
INSERT INTO storage.buckets (id, name, public)
VALUES ('avatars', 'avatars', true)
ON CONFLICT (id) DO NOTHING;

-- ============================================================================
-- 4. SEED DATA (INITIAL CATEGORIES & ROOM SETUP)
-- ============================================================================

INSERT INTO public.categories (name, default_sla_hours) VALUES
  ('Plumbing', 24),
  ('Electrical', 24),
  ('Wi-Fi', 12),
  ('Cleaning', 24),
  ('Food', 12),
  ('Furniture', 48),
  ('Doors & Locks', 24),
  ('Other', 48)
ON CONFLICT (name) DO NOTHING;

-- Rooms (1st Floor)
INSERT INTO public.rooms (floor_number, room_number) VALUES
  (1, 'F1'),
  (1, 'F2'),
  (1, 'F3'),
  (1, 'F4'),
  (1, 'F5')
ON CONFLICT (room_number) DO NOTHING;

-- Beds (1st Floor)
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 4) AS bed_id WHERE room_number = 'F1'
ON CONFLICT (room_id, bed_identifier) DO NOTHING;

INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 4) AS bed_id WHERE room_number = 'F2'
ON CONFLICT (room_id, bed_identifier) DO NOTHING;

INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 6) AS bed_id WHERE room_number = 'F3'
ON CONFLICT (room_id, bed_identifier) DO NOTHING;

INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 5) AS bed_id WHERE room_number = 'F4'
ON CONFLICT (room_id, bed_identifier) DO NOTHING;

INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 8) AS bed_id WHERE room_number = 'F5'
ON CONFLICT (room_id, bed_identifier) DO NOTHING;

-- Rooms (2nd Floor)
INSERT INTO public.rooms (floor_number, room_number) VALUES
  (2, 'S1'),
  (2, 'S2'),
  (2, 'S3')
ON CONFLICT (room_number) DO NOTHING;

-- Beds (2nd Floor)
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 5) AS bed_id WHERE room_number = 'S1'
ON CONFLICT (room_id, bed_identifier) DO NOTHING;

INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 6) AS bed_id WHERE room_number = 'S2'
ON CONFLICT (room_id, bed_identifier) DO NOTHING;

INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 6) AS bed_id WHERE room_number = 'S3'
ON CONFLICT (room_id, bed_identifier) DO NOTHING;

-- ============================================================================
-- 5. CONSTRAINTS & PERFORMANCE INDEXES
-- ============================================================================

-- Canonical Bed Uniqueness (maps 'A'->'1', '01'->'1', preventing concurrent alias collision)
DROP INDEX IF EXISTS public.profiles_canonical_room_bed_unique;
CREATE UNIQUE INDEX IF NOT EXISTS profiles_canonical_room_bed_unique
ON public.profiles (
  lower(trim(room_no)),
  (CASE WHEN trim(bed_no) ~ '^[A-Za-z]$'
    THEN (ascii(upper(trim(bed_no))) - 64)::text
    WHEN trim(bed_no) ~ '^0*[1-9][0-9]*$'
    THEN ltrim(trim(bed_no), '0')
    ELSE trim(bed_no) END)
)
WHERE room_no IS NOT NULL
  AND bed_no IS NOT NULL
  AND trim(room_no) <> ''
  AND trim(bed_no) <> '';

DROP INDEX IF EXISTS public.idx_profiles_room_no;
CREATE INDEX IF NOT EXISTS idx_profiles_room_no
  ON public.profiles (room_no) WHERE room_no IS NOT NULL AND trim(room_no) <> '';

CREATE INDEX IF NOT EXISTS idx_profiles_pending_approvals
  ON public.profiles (is_approved) WHERE is_approved = false;

CREATE INDEX IF NOT EXISTS idx_profiles_role
  ON public.profiles (role);

-- Beds Indexes
CREATE INDEX IF NOT EXISTS idx_beds_resident_id
  ON public.beds (resident_id);

-- Rent Ledger Constraints & Indexes
ALTER TABLE public.rent_ledger DROP CONSTRAINT IF EXISTS audit_rent_nonnegative;
ALTER TABLE public.rent_ledger ADD CONSTRAINT audit_rent_nonnegative
CHECK (
  amount_due IS NOT NULL AND amount_due >= 0 AND COALESCE(amount_paid, 0) >= 0
  AND COALESCE(room_rent, 0) >= 0 AND COALESCE(mess_charges, 0) >= 0
  AND amount_due::text NOT IN ('NaN', 'Infinity', '-Infinity')
  AND COALESCE(amount_paid, 0)::text NOT IN ('NaN', 'Infinity', '-Infinity')
  AND COALESCE(room_rent, 0)::text NOT IN ('NaN', 'Infinity', '-Infinity')
  AND COALESCE(mess_charges, 0)::text NOT IN ('NaN', 'Infinity', '-Infinity')
);

CREATE UNIQUE INDEX IF NOT EXISTS rent_ledger_resident_month_unique
  ON public.rent_ledger (resident_id, month_year);

CREATE INDEX IF NOT EXISTS idx_rent_ledger_resident_status
  ON public.rent_ledger (resident_id, status);

DROP INDEX IF EXISTS public.idx_rent_ledger_resident_month;
CREATE INDEX IF NOT EXISTS idx_rent_ledger_resident_created_desc
  ON public.rent_ledger (resident_id, created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS rent_ledger_month_idx
  ON public.rent_ledger (month_year);

-- Outpasses Indexes
CREATE UNIQUE INDEX IF NOT EXISTS outpasses_one_active_per_resident
  ON public.outpasses (student_id)
  WHERE lower(status) IN ('pending', 'approved');

DROP INDEX IF EXISTS public.idx_outpasses_student_id;

CREATE INDEX IF NOT EXISTS idx_outpasses_student_status
  ON public.outpasses (student_id, status);

CREATE INDEX IF NOT EXISTS outpasses_student_created_idx
  ON public.outpasses (student_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_outpasses_return_time_approved
  ON public.outpasses (return_time)
  WHERE status = 'approved';

CREATE INDEX IF NOT EXISTS idx_outpasses_approved_by
  ON public.outpasses (approved_by);

CREATE INDEX IF NOT EXISTS idx_outpasses_active_due
  ON public.outpasses (return_time)
  WHERE lower(status) IN ('approved', 'pending');

-- Tickets & Activity Indexes
CREATE INDEX IF NOT EXISTS idx_tickets_student_status
  ON public.tickets (student_id, status);

CREATE INDEX IF NOT EXISTS tickets_student_created_idx
  ON public.tickets (student_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_tickets_category_id
  ON public.tickets (category_id);

CREATE INDEX IF NOT EXISTS idx_tickets_assigned_to
  ON public.tickets (assigned_to);

CREATE INDEX IF NOT EXISTS idx_tickets_created_id_desc
  ON public.tickets (created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_tickets_lower_status
  ON public.tickets (lower(status));

CREATE INDEX IF NOT EXISTS ticket_comments_ticket_created_idx
  ON public.ticket_comments (ticket_id, created_at);

CREATE INDEX IF NOT EXISTS idx_ticket_comments_user_id
  ON public.ticket_comments (user_id);

CREATE INDEX IF NOT EXISTS ticket_activity_ticket_created_idx
  ON public.ticket_activity (ticket_id, created_at);

CREATE INDEX IF NOT EXISTS idx_ticket_activity_actor_id
  ON public.ticket_activity (actor_id);

-- Complaints Indexes
CREATE INDEX IF NOT EXISTS idx_complaints_student_id
  ON public.complaints (student_id);

CREATE INDEX IF NOT EXISTS idx_complaints_status
  ON public.complaints (status);

CREATE INDEX IF NOT EXISTS idx_complaints_assigned_to
  ON public.complaints (assigned_to);

-- Mess Opt-Ins Indexes
DROP INDEX IF EXISTS public.mess_opt_ins_date_idx;

CREATE INDEX IF NOT EXISTS idx_mess_opt_ins_date_meal
  ON public.mess_opt_ins (opt_in_date, meal_type);

-- Notifications Indexes
CREATE INDEX IF NOT EXISTS idx_notifications_user_id
  ON public.notifications (user_id);

-- Private Worker Queue & Webhook Indexes
CREATE INDEX IF NOT EXISTS idx_push_outbox_pending
  ON private.push_outbox (next_attempt_at, created_at)
  WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_push_outbox_notification_id
  ON private.push_outbox (notification_id);

CREATE INDEX IF NOT EXISTS idx_payment_webhook_events_invoice_id
  ON private.payment_webhook_events (invoice_id);

CREATE INDEX IF NOT EXISTS idx_outpass_signing_queue_pending
  ON private.outpass_signing_queue (next_attempt_at, created_at)
  WHERE status = 'pending';

-- ============================================================================
-- 6. FUNCTIONS & TRIGGERS
-- ============================================================================

-- 6.1 Staff Privilege, Approval & Bed Key Helpers
CREATE OR REPLACE FUNCTION private.is_staff()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = (SELECT auth.uid())
      AND lower(coalesce(role, '')) IN ('admin', 'warden', 'staff')
  );
$$;
REVOKE ALL ON FUNCTION private.is_staff() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_staff() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.is_approved_or_staff()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = (SELECT auth.uid())
      AND (
        p.is_approved = true
        OR lower(coalesce(p.role, '')) IN ('admin', 'warden', 'staff')
      )
  );
$$;
REVOKE ALL ON FUNCTION private.is_approved_or_staff() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_approved_or_staff() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.canonical_bed_key(p_bed text)
RETURNS text LANGUAGE sql IMMUTABLE STRICT SET search_path = ''
AS $$
  SELECT CASE
    WHEN trim(p_bed) ~ '^[A-Za-z]$'
      THEN (ascii(upper(trim(p_bed))) - 64)::text
    WHEN trim(p_bed) ~ '^0*[1-9][0-9]*$'
      THEN ltrim(trim(p_bed), '0')
    ELSE trim(p_bed)
  END;
$$;
REVOKE ALL ON FUNCTION private.canonical_bed_key(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.canonical_bed_key(text) TO service_role;

CREATE OR REPLACE FUNCTION private.assert_staff_or_service(p_message text)
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_role text := COALESCE(NULLIF(current_setting('role', true), ''), 'none');
  v_is_superuser boolean := false;
BEGIN
  IF v_role IN ('service_role', 'postgres', 'supabase_admin') THEN
    RETURN;
  END IF;

  IF v_role = 'none' THEN
    IF SESSION_USER IN ('service_role', 'postgres', 'supabase_admin') THEN
      RETURN;
    END IF;
    SELECT r.rolsuper INTO v_is_superuser
    FROM pg_catalog.pg_roles r
    WHERE r.rolname = SESSION_USER;
    IF COALESCE(v_is_superuser, false) THEN
      RETURN;
    END IF;
  END IF;

  IF (SELECT auth.uid()) IS NULL OR NOT private.is_staff() THEN
    RAISE EXCEPTION '%', p_message USING ERRCODE = '42501';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION private.assert_staff_or_service(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.assert_staff_or_service(text) TO service_role;

CREATE OR REPLACE FUNCTION private.resolve_room_bed(
  p_room text,
  p_bed text,
  OUT o_room_id uuid,
  OUT o_canonical_room text,
  OUT o_bed_id uuid
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_room_trimmed text := trim(p_room);
  v_bed_trimmed  text := trim(p_bed);
BEGIN
  SELECT r.id, r.room_number
  INTO o_room_id, o_canonical_room
  FROM public.rooms r
  WHERE lower(trim(r.room_number)) = lower(v_room_trimmed);

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Room % not found', v_room_trimmed USING ERRCODE = 'P0002';
  END IF;

  SELECT b.id
  INTO o_bed_id
  FROM public.beds b
  WHERE b.room_id = o_room_id
    AND (
      b.bed_identifier = v_bed_trimmed
      OR private.canonical_bed_key(b.bed_identifier) = private.canonical_bed_key(v_bed_trimmed)
    )
  ORDER BY (b.bed_identifier = v_bed_trimmed) DESC, b.id
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Bed % in room % not found', v_bed_trimmed, o_canonical_room USING ERRCODE = 'P0002';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION private.resolve_room_bed(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.resolve_room_bed(text, text) TO service_role;

CREATE OR REPLACE FUNCTION public.is_staff()
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.is_staff(); $$;
REVOKE ALL ON FUNCTION public.is_staff() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_staff() TO authenticated;

-- 6.2 New User Signup Handler (Protects against privilege escalation from metadata)
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.profiles (
    id, name, phone, role, institution, guardian_name, guardian_phone, is_approved
  )
  VALUES (
    NEW.id,
    NEW.raw_user_meta_data->>'name',
    NEW.raw_user_meta_data->>'phone',
    CASE WHEN NEW.raw_user_meta_data->>'role' = 'professional' THEN 'professional' ELSE 'student' END,
    NEW.raw_user_meta_data->>'institution',
    NEW.raw_user_meta_data->>'guardian_name',
    NEW.raw_user_meta_data->>'guardian_phone',
    false
  );
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
AFTER INSERT ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- 6.3 Profile Modification Guard
CREATE OR REPLACE FUNCTION private.guard_profile_update()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF CURRENT_USER NOT IN ('authenticated', 'anon') THEN RETURN NEW; END IF;
  IF NEW.id IS DISTINCT FROM OLD.id THEN
    RAISE EXCEPTION 'Profile identity cannot be changed' USING ERRCODE = '42501';
  END IF;

  IF private.is_staff() THEN
    IF NEW.role IS DISTINCT FROM OLD.role AND NOT EXISTS (
      SELECT 1 FROM public.profiles WHERE id = (SELECT auth.uid()) AND role = 'admin'
    ) THEN
      RAISE EXCEPTION 'Only an admin can change roles' USING ERRCODE = '42501';
    END IF;
  ELSIF (to_jsonb(NEW) - ARRAY['name','phone','institution','guardian_name','guardian_phone','avatar_url'])
      IS DISTINCT FROM
      (to_jsonb(OLD) - ARRAY['name','phone','institution','guardian_name','guardian_phone','avatar_url']) THEN
    RAISE EXCEPTION 'Room, role and finance fields require staff privileges' USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_profile_update() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS audit_profile_guard ON public.profiles;
CREATE TRIGGER audit_profile_guard
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION private.guard_profile_update();

-- 6.4 Roommates Lookup (Returns only contact information needed for room screen)
CREATE OR REPLACE FUNCTION public.get_my_roommates()
RETURNS TABLE (id uuid, name text, phone text, institution text, room_no text, bed_no text, avatar_url text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT p.id, p.name, p.phone, p.institution, p.room_no, p.bed_no, p.avatar_url
  FROM public.profiles p
  JOIN public.profiles me ON me.id = (SELECT auth.uid())
  WHERE (
      me.is_approved = true
      OR lower(coalesce(me.role, '')) IN ('admin', 'warden', 'staff')
    )
    AND trim(coalesce(me.room_no, '')) <> ''
    AND trim(coalesce(p.room_no, '')) <> ''
    AND lower(trim(p.room_no)) = lower(trim(me.room_no))
    AND p.role IN ('student', 'professional')
  ORDER BY p.bed_no;
$$;
REVOKE ALL ON FUNCTION public.get_my_roommates() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_roommates() TO authenticated;
COMMENT ON FUNCTION public.get_my_roommates() IS '@supabase-linter-ignore authenticated_security_definer_function_executable';

-- 6.4b Atomic Bed Management RPCs & Bed Vacancy Triggers
CREATE OR REPLACE FUNCTION private.sync_bed_vacancy_on_clear()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF NEW.resident_id IS NULL AND OLD.resident_id IS NOT NULL THEN
    NEW.is_occupied := false;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.sync_bed_vacancy_on_clear() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_beds_sync_vacancy_on_clear ON public.beds;
CREATE TRIGGER trg_beds_sync_vacancy_on_clear
BEFORE UPDATE OF resident_id ON public.beds
FOR EACH ROW EXECUTE FUNCTION private.sync_bed_vacancy_on_clear();

CREATE OR REPLACE FUNCTION private.clear_bed_on_profile_delete()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  UPDATE public.beds
  SET is_occupied = false,
      resident_id = NULL
  WHERE resident_id = OLD.id
     OR (
       NULLIF(trim(COALESCE(OLD.room_no, '')), '') IS NOT NULL
       AND NULLIF(trim(COALESCE(OLD.bed_no, '')), '') IS NOT NULL
       AND room_id IN (
         SELECT r.id FROM public.rooms r
         WHERE lower(trim(r.room_number)) = lower(trim(OLD.room_no))
       )
       AND (
         bed_identifier = trim(OLD.bed_no)
         OR private.canonical_bed_key(bed_identifier) = private.canonical_bed_key(OLD.bed_no)
       )
       AND (resident_id IS NULL OR resident_id = OLD.id)
     );
  RETURN OLD;
END;
$$;
REVOKE ALL ON FUNCTION private.clear_bed_on_profile_delete() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_profiles_clear_bed_on_delete ON public.profiles;
CREATE TRIGGER trg_profiles_clear_bed_on_delete
BEFORE DELETE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION private.clear_bed_on_profile_delete();

CREATE OR REPLACE FUNCTION public.assign_bed(
  p_resident_id uuid,
  p_room_number text,
  p_bed_identifier text
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_room_in text := NULLIF(trim(COALESCE(p_room_number, '')), '');
  v_bed_in  text := NULLIF(trim(COALESCE(p_bed_identifier, '')), '');
  v_profile public.profiles%ROWTYPE;
  v_room_id uuid;
  v_canonical_room text;
  v_bed_id uuid;
  v_bed public.beds%ROWTYPE;
BEGIN
  PERFORM private.assert_staff_or_service('Only staff can assign beds');

  IF p_resident_id IS NULL OR v_room_in IS NULL OR v_bed_in IS NULL THEN
    RAISE EXCEPTION 'Resident, room number, and bed identifier are required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_profile
  FROM public.profiles
  WHERE id = p_resident_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Resident profile not found' USING ERRCODE = 'P0002';
  END IF;

  IF lower(coalesce(v_profile.role, '')) NOT IN ('student', 'professional') THEN
    RAISE EXCEPTION 'Beds can only be assigned to residents' USING ERRCODE = '42501';
  END IF;

  IF v_profile.is_approved IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Resident must be approved before bed assignment' USING ERRCODE = '42501';
  END IF;

  IF NULLIF(trim(COALESCE(v_profile.room_no, '')), '') IS NOT NULL
     OR NULLIF(trim(COALESCE(v_profile.bed_no, '')), '') IS NOT NULL THEN
    RAISE EXCEPTION 'Resident is already assigned to room % bed %',
      v_profile.room_no, v_profile.bed_no USING ERRCODE = '23505';
  END IF;

  SELECT r.o_room_id, r.o_canonical_room, r.o_bed_id
  INTO v_room_id, v_canonical_room, v_bed_id
  FROM private.resolve_room_bed(v_room_in, v_bed_in) r;

  SELECT * INTO v_bed
  FROM public.beds
  WHERE id = v_bed_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Bed % in room % not found', v_bed_in, v_canonical_room USING ERRCODE = 'P0002';
  END IF;

  IF COALESCE(v_bed.is_occupied, false) OR v_bed.resident_id IS NOT NULL THEN
    RAISE EXCEPTION 'Bed % in room % is already occupied', v_bed.bed_identifier, v_canonical_room
      USING ERRCODE = '23505';
  END IF;

  UPDATE public.profiles
  SET room_no = v_canonical_room,
      bed_no = v_bed.bed_identifier
  WHERE id = p_resident_id;

  UPDATE public.beds
  SET is_occupied = true,
      resident_id = p_resident_id
  WHERE id = v_bed.id;
END;
$$;
REVOKE ALL ON FUNCTION public.assign_bed(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_bed(uuid, text, text) TO authenticated, service_role;
COMMENT ON FUNCTION public.assign_bed(uuid, text, text) IS '@supabase-linter-ignore authenticated_security_definer_function_executable';

CREATE OR REPLACE FUNCTION public.vacate_bed(
  p_resident_id uuid,
  p_expected_room text,
  p_expected_bed text
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_exp_room text := NULLIF(trim(COALESCE(p_expected_room, '')), '');
  v_exp_bed  text := NULLIF(trim(COALESCE(p_expected_bed, '')), '');
  v_profile public.profiles%ROWTYPE;
  v_cur_room text;
  v_cur_bed  text;
  v_bed public.beds%ROWTYPE;
BEGIN
  PERFORM private.assert_staff_or_service('Only staff can vacate beds');

  IF p_resident_id IS NULL OR v_exp_room IS NULL OR v_exp_bed IS NULL THEN
    RAISE EXCEPTION 'Resident, expected room, and expected bed are required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_profile
  FROM public.profiles
  WHERE id = p_resident_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Resident profile not found' USING ERRCODE = 'P0002';
  END IF;

  v_cur_room := NULLIF(trim(COALESCE(v_profile.room_no, '')), '');
  v_cur_bed  := NULLIF(trim(COALESCE(v_profile.bed_no, '')), '');

  IF v_cur_room IS NULL OR v_cur_bed IS NULL THEN
    RAISE EXCEPTION 'Resident is not currently assigned to any bed' USING ERRCODE = 'P0002';
  END IF;

  IF lower(v_cur_room) <> lower(v_exp_room)
     OR private.canonical_bed_key(v_cur_bed) <> private.canonical_bed_key(v_exp_bed) THEN
    RAISE EXCEPTION 'Resident assignment mismatch (expected room % bed %, found room % bed %)',
      v_exp_room, v_exp_bed, v_cur_room, v_cur_bed USING ERRCODE = 'P0001';
  END IF;

  SELECT b.*
  INTO v_bed
  FROM public.beds b
  JOIN public.rooms r ON r.id = b.room_id
  WHERE lower(trim(r.room_number)) = lower(v_cur_room)
    AND (
      b.bed_identifier = v_cur_bed
      OR private.canonical_bed_key(b.bed_identifier) = private.canonical_bed_key(v_cur_bed)
    )
  ORDER BY (b.bed_identifier = v_cur_bed) DESC, b.id
  LIMIT 1
  FOR UPDATE OF b;

  IF FOUND THEN
    IF v_bed.resident_id IS NOT NULL AND v_bed.resident_id <> p_resident_id THEN
      RAISE EXCEPTION 'Bed % in room % is assigned to another resident',
        v_bed.bed_identifier, v_cur_room USING ERRCODE = 'P0001';
    END IF;
    UPDATE public.beds
    SET is_occupied = false,
        resident_id = NULL
    WHERE id = v_bed.id;
  END IF;

  UPDATE public.beds
  SET is_occupied = false,
      resident_id = NULL
  WHERE resident_id = p_resident_id;

  UPDATE public.profiles
  SET room_no = NULL,
      bed_no = NULL
  WHERE id = p_resident_id;
END;
$$;
REVOKE ALL ON FUNCTION public.vacate_bed(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.vacate_bed(uuid, text, text) TO authenticated, service_role;
COMMENT ON FUNCTION public.vacate_bed(uuid, text, text) IS '@supabase-linter-ignore authenticated_security_definer_function_executable';

CREATE OR REPLACE FUNCTION public.transfer_bed(
  p_resident_id uuid,
  p_from_room text,
  p_from_bed text,
  p_to_room text,
  p_to_bed text
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_from_room text := NULLIF(trim(COALESCE(p_from_room, '')), '');
  v_from_bed_in text := NULLIF(trim(COALESCE(p_from_bed, '')), '');
  v_to_room   text := NULLIF(trim(COALESCE(p_to_room, '')), '');
  v_to_bed_in text := NULLIF(trim(COALESCE(p_to_bed, '')), '');
  v_profile public.profiles%ROWTYPE;
  v_cur_room text;
  v_cur_bed  text;
  v_to_room_canonical text;
  v_from_bed_id uuid;
  v_to_bed_id   uuid;
  v_from_bed public.beds%ROWTYPE;
  v_to_bed   public.beds%ROWTYPE;
BEGIN
  PERFORM private.assert_staff_or_service('Only staff can transfer beds');

  IF p_resident_id IS NULL OR v_from_room IS NULL OR v_from_bed_in IS NULL
     OR v_to_room IS NULL OR v_to_bed_in IS NULL THEN
    RAISE EXCEPTION 'Resident, source bed, and destination bed are required' USING ERRCODE = '22023';
  END IF;

  IF lower(v_from_room) = lower(v_to_room)
     AND private.canonical_bed_key(v_from_bed_in) = private.canonical_bed_key(v_to_bed_in) THEN
    RAISE EXCEPTION 'Source and destination beds must differ' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_profile
  FROM public.profiles
  WHERE id = p_resident_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Resident profile not found' USING ERRCODE = 'P0002';
  END IF;

  IF lower(coalesce(v_profile.role, '')) NOT IN ('student', 'professional') THEN
    RAISE EXCEPTION 'Only residents can be transferred between beds' USING ERRCODE = '42501';
  END IF;

  IF v_profile.is_approved IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Resident must be approved before bed transfer' USING ERRCODE = '42501';
  END IF;

  v_cur_room := NULLIF(trim(COALESCE(v_profile.room_no, '')), '');
  v_cur_bed  := NULLIF(trim(COALESCE(v_profile.bed_no, '')), '');

  IF v_cur_room IS NULL OR v_cur_bed IS NULL THEN
    RAISE EXCEPTION 'Resident is not currently assigned to a bed' USING ERRCODE = 'P0002';
  END IF;

  IF lower(v_cur_room) <> lower(v_from_room)
     OR private.canonical_bed_key(v_cur_bed) <> private.canonical_bed_key(v_from_bed_in) THEN
    RAISE EXCEPTION 'Source bed mismatch (expected room % bed %, found room % bed %)',
      v_from_room, v_from_bed_in, v_cur_room, v_cur_bed USING ERRCODE = 'P0001';
  END IF;

  SELECT r.o_bed_id INTO v_from_bed_id
  FROM private.resolve_room_bed(v_cur_room, v_cur_bed) r;

  SELECT r.o_canonical_room, r.o_bed_id INTO v_to_room_canonical, v_to_bed_id
  FROM private.resolve_room_bed(v_to_room, v_to_bed_in) r;

  IF v_from_bed_id = v_to_bed_id THEN
    RAISE EXCEPTION 'Source and destination beds must differ' USING ERRCODE = '22023';
  END IF;

  -- Acquire bed locks in deterministic UUID order to prevent deadlocks
  PERFORM 1
  FROM public.beds b
  WHERE b.id IN (v_from_bed_id, v_to_bed_id)
  ORDER BY b.id
  FOR UPDATE;

  SELECT * INTO v_from_bed FROM public.beds WHERE id = v_from_bed_id;
  SELECT * INTO v_to_bed FROM public.beds WHERE id = v_to_bed_id;

  IF v_from_bed.is_occupied IS DISTINCT FROM true
     OR v_from_bed.resident_id IS DISTINCT FROM p_resident_id THEN
    RAISE EXCEPTION 'Source bed % in room % is not occupied by this resident',
      v_from_bed.bed_identifier, v_cur_room USING ERRCODE = 'P0001';
  END IF;

  IF COALESCE(v_to_bed.is_occupied, false) OR v_to_bed.resident_id IS NOT NULL THEN
    RAISE EXCEPTION 'Destination bed % in room % is already occupied',
      v_to_bed.bed_identifier, v_to_room_canonical USING ERRCODE = '23505';
  END IF;

  UPDATE public.beds
  SET is_occupied = false,
      resident_id = NULL
  WHERE id = v_from_bed_id;

  UPDATE public.beds
  SET is_occupied = true,
      resident_id = p_resident_id
  WHERE id = v_to_bed_id;

  UPDATE public.profiles
  SET room_no = v_to_room_canonical,
      bed_no = v_to_bed.bed_identifier
  WHERE id = p_resident_id;
END;
$$;
REVOKE ALL ON FUNCTION public.transfer_bed(uuid, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.transfer_bed(uuid, text, text, text, text) TO authenticated, service_role;
COMMENT ON FUNCTION public.transfer_bed(uuid, text, text, text, text) IS '@supabase-linter-ignore authenticated_security_definer_function_executable';

-- 6.5 User Deletion RPC (Admin/Warden only; cannot delete caller or other staff)
CREATE OR REPLACE FUNCTION public.delete_user_by_id(target_user_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF (SELECT auth.uid()) IS NULL OR NOT private.is_staff() THEN
    RAISE EXCEPTION 'Only staff can delete accounts' USING ERRCODE = '42501';
  END IF;

  IF target_user_id = (SELECT auth.uid()) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = target_user_id AND role IN ('student', 'professional')
  ) THEN
    RAISE EXCEPTION 'Only a different resident account may be deleted' USING ERRCODE = '42501';
  END IF;

  UPDATE public.beds
  SET is_occupied = false,
      resident_id = NULL
  WHERE resident_id = target_user_id;

  DELETE FROM auth.users WHERE id = target_user_id;
END;
$$;
REVOKE ALL ON FUNCTION public.delete_user_by_id(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_user_by_id(uuid) TO authenticated;
COMMENT ON FUNCTION public.delete_user_by_id(uuid) IS '@supabase-linter-ignore authenticated_security_definer_function_executable';

-- 6.6 Rent Settlement RPC
CREATE OR REPLACE FUNCTION public.mark_rent_paid(invoice_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF NOT private.is_staff() THEN
    RAISE EXCEPTION 'Only staff can record payments' USING ERRCODE = '42501';
  END IF;

  UPDATE public.rent_ledger
  SET status = 'paid',
      amount_paid = greatest(amount_due, COALESCE(amount_paid, 0))
  WHERE id = invoice_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice not found' USING ERRCODE = 'P0002';
  END IF;
END $$;
REVOKE ALL ON FUNCTION public.mark_rent_paid(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_rent_paid(uuid) TO authenticated;

-- 6.6b Atomic Partial / Full Rent Payment RPC
CREATE OR REPLACE FUNCTION public.record_rent_payment(
  p_invoice_id uuid,
  p_payment_amount numeric,
  p_payment_method text DEFAULT NULL,
  p_reference text DEFAULT NULL
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
END $$;
REVOKE ALL ON FUNCTION public.record_rent_payment(uuid, numeric, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_rent_payment(uuid, numeric, text, text) TO authenticated, service_role;

-- 6.7 Update Resident Finances RPC (Atomic rent and deposit updates)
CREATE OR REPLACE FUNCTION public.update_resident_finances(
  target_resident_id uuid,
  target_invoice_id uuid,
  rent_amount numeric,
  deposit_amount integer,
  deposit_is_paid boolean
)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF NOT private.is_staff() THEN
    RAISE EXCEPTION 'Only staff can edit finances' USING ERRCODE = '42501';
  END IF;

  IF rent_amount IS NULL OR rent_amount < 0 OR rent_amount::text IN ('NaN', 'Infinity', '-Infinity') OR
      deposit_amount IS NULL OR deposit_amount < 0 OR deposit_is_paid IS NULL THEN
    RAISE EXCEPTION 'Invalid amount supplied' USING ERRCODE = '22023';
  END IF;

  PERFORM 1 FROM public.profiles
  WHERE id = target_resident_id AND role IN ('student', 'professional')
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Resident not found' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.rent_ledger
  SET amount_paid = CASE WHEN lower(trim(COALESCE(status, ''))) = 'paid'
        THEN greatest(COALESCE(amount_paid, 0), amount_due)
        ELSE COALESCE(amount_paid, 0) END,
      status = CASE WHEN (CASE WHEN lower(trim(COALESCE(status, ''))) = 'paid'
        THEN greatest(COALESCE(amount_paid, 0), amount_due)
        ELSE COALESCE(amount_paid, 0) END) >= rent_amount THEN 'paid' ELSE 'pending' END,
      amount_due = rent_amount
  WHERE id = target_invoice_id AND resident_id = target_resident_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Resident invoice not found' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.profiles
  SET security_deposit = deposit_amount,
      deposit_paid = deposit_is_paid
  WHERE id = target_resident_id;
END $$;
REVOKE ALL ON FUNCTION public.update_resident_finances(uuid, uuid, numeric, integer, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_resident_finances(uuid, uuid, numeric, integer, boolean) TO authenticated;

-- 6.8 Consolidated Payment Summary RPC (Resident View)
CREATE OR REPLACE FUNCTION public.get_my_payment_summary()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  result jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = v_uid) THEN
    RAISE EXCEPTION 'Resident profile not found' USING ERRCODE = '42501';
  END IF;

  WITH invoices AS (
    SELECT * FROM public.rent_ledger WHERE resident_id = v_uid
  )
  SELECT jsonb_build_object(
    'profile', (
      SELECT jsonb_build_object(
        'name', p.name,
        'room_no', p.room_no,
        'bed_no', p.bed_no,
        'deposit_paid', COALESCE(p.deposit_paid, false),
        'security_deposit', p.security_deposit
      )
      FROM public.profiles p WHERE p.id = v_uid
    ),
    'invoices', COALESCE(jsonb_agg(to_jsonb(i) ORDER BY i.created_at DESC, i.id DESC), '[]'::jsonb),
    'total_due', COALESCE(sum(
      CASE WHEN lower(trim(COALESCE(i.status, ''))) = 'paid' THEN 0
      ELSE greatest(COALESCE(i.amount_due, 0) - COALESCE(i.amount_paid, 0), 0) END
    ), 0),
    'total_paid', COALESCE(sum(
      CASE WHEN lower(trim(COALESCE(i.status, ''))) = 'paid'
      THEN greatest(COALESCE(i.amount_paid, 0), COALESCE(i.amount_due, 0))
      ELSE greatest(COALESCE(i.amount_paid, 0), 0) END
    ), 0)
  ) INTO result FROM invoices i;

  RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.get_my_payment_summary() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_payment_summary() TO authenticated;

-- 6.9 Monthly Rent Generation (Set-based, Idempotent)
CREATE OR REPLACE FUNCTION public.generate_monthly_rent_invoices()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
END $$;
REVOKE ALL ON FUNCTION public.generate_monthly_rent_invoices() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_monthly_rent_invoices() TO authenticated, service_role;

-- Compatibility alias for legacy callers
CREATE OR REPLACE FUNCTION public.generate_monthly_rent()
RETURNS void LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT public.generate_monthly_rent_invoices(); $$;
REVOKE ALL ON FUNCTION public.generate_monthly_rent() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_monthly_rent() TO authenticated, service_role;

-- 6.10 Meal Timing Helper (IST Cutoff Verification)
CREATE OR REPLACE FUNCTION private.can_edit_meal(meal_date date, meal text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT meal_date = (now() AT TIME ZONE 'Asia/Kolkata')::date + 1 OR
    (meal_date = (now() AT TIME ZONE 'Asia/Kolkata')::date AND meal = 'dinner'
      AND (now() AT TIME ZONE 'Asia/Kolkata')::time < time '16:00');
$$;
REVOKE ALL ON FUNCTION private.can_edit_meal(date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.can_edit_meal(date, text) TO authenticated;

-- 6.11 Ticket Status & Timestamp Triggers
CREATE OR REPLACE FUNCTION private.guard_resident_ticket_update()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF CURRENT_USER IN ('authenticated', 'anon') AND NOT private.is_staff() AND
    (lower(COALESCE(OLD.status, '')) <> 'open'
      OR NEW.status <> 'Closed'
      OR (to_jsonb(NEW) - ARRAY['status', 'updated_at']) IS DISTINCT FROM
         (to_jsonb(OLD) - ARRAY['status', 'updated_at'])) THEN
    RAISE EXCEPTION 'Residents may only close their own open tickets' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.guard_resident_ticket_update() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS audit_ticket_guard ON public.tickets;
CREATE TRIGGER audit_ticket_guard
BEFORE UPDATE ON public.tickets
FOR EACH ROW EXECUTE FUNCTION private.guard_resident_ticket_update();

CREATE OR REPLACE FUNCTION private.touch_ticket()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  NEW.updated_at := now();
  IF NEW.status = 'Resolved' AND OLD.status IS DISTINCT FROM 'Resolved' THEN
    NEW.resolved_at := now();
  ELSIF NEW.status IN ('Open', 'Assigned', 'In Progress') THEN
    NEW.resolved_at := NULL;
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.touch_ticket() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS audit_ticket_touch ON public.tickets;
CREATE TRIGGER audit_ticket_touch
BEFORE UPDATE ON public.tickets
FOR EACH ROW EXECUTE FUNCTION private.touch_ticket();

-- 6.12 Outpass Expiry & Preparation Triggers
CREATE OR REPLACE FUNCTION private.guard_outpass_update()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF CURRENT_USER IN ('authenticated', 'anon') AND NOT private.is_staff() AND
    (lower(OLD.status) <> 'pending' OR lower(NEW.status) <> 'rejected' OR
      (to_jsonb(NEW) - ARRAY['status', 'updated_at']) IS DISTINCT FROM (to_jsonb(OLD) - ARRAY['status', 'updated_at'])) THEN
    RAISE EXCEPTION 'Residents may only withdraw pending requests' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.guard_outpass_update() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS audit_outpass_guard ON public.outpasses;
CREATE TRIGGER audit_outpass_guard
BEFORE UPDATE ON public.outpasses
FOR EACH ROW EXECUTE FUNCTION private.guard_outpass_update();

CREATE OR REPLACE FUNCTION private.touch_outpass()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.touch_outpass() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS audit_outpass_touch ON public.outpasses;
CREATE TRIGGER audit_outpass_touch
BEFORE UPDATE ON public.outpasses
FOR EACH ROW EXECUTE FUNCTION private.touch_outpass();

CREATE OR REPLACE FUNCTION public.expire_outpass_if_due(p_outpass_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  UPDATE public.outpasses
  SET status = CASE WHEN lower(status) = 'approved' THEN 'completed' ELSE 'expired' END,
      updated_at = now()
  WHERE id = p_outpass_id
    AND lower(status) IN ('approved', 'pending')
    AND return_time <= now();
END;
$$;
REVOKE ALL ON FUNCTION public.expire_outpass_if_due(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.expire_outpass_if_due(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.expire_all_due_outpasses()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  changed integer;
BEGIN
  UPDATE public.outpasses
  SET status = CASE WHEN lower(status) = 'approved' THEN 'completed' ELSE 'expired' END,
      updated_at = now()
  WHERE lower(status) IN ('approved', 'pending')
    AND return_time <= now();
  GET DIAGNOSTICS changed = ROW_COUNT;
  RETURN changed;
END $$;
REVOKE ALL ON FUNCTION public.expire_all_due_outpasses() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.expire_all_due_outpasses() TO service_role;

CREATE OR REPLACE FUNCTION public.trg_outpass_auto_expire()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF lower(NEW.status) IN ('approved', 'pending') AND NEW.return_time <= now() THEN
    NEW.status := CASE WHEN lower(NEW.status) = 'approved' THEN 'completed' ELSE 'expired' END;
    NEW.updated_at := now();
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.trg_outpass_auto_expire() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_outpass_auto_expire ON public.outpasses;
CREATE TRIGGER trg_outpass_auto_expire
BEFORE INSERT OR UPDATE ON public.outpasses
FOR EACH ROW EXECUTE FUNCTION public.trg_outpass_auto_expire();

CREATE OR REPLACE FUNCTION private.prepare_outpass_insert()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NEW.student_id <> auth.uid() AND NOT private.is_staff() THEN
    RAISE EXCEPTION 'Cannot request another resident outpass' USING ERRCODE = '42501';
  END IF;

  PERFORM 1 FROM public.profiles WHERE id = NEW.student_id FOR UPDATE;

  UPDATE public.outpasses
  SET status = CASE WHEN lower(status) = 'approved' THEN 'completed' ELSE 'expired' END,
      updated_at = now()
  WHERE student_id = NEW.student_id
    AND lower(status) IN ('pending', 'approved')
    AND return_time <= now();

  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.prepare_outpass_insert() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS audit_outpass_prepare ON public.outpasses;
CREATE TRIGGER audit_outpass_prepare
BEFORE INSERT ON public.outpasses
FOR EACH ROW EXECUTE FUNCTION private.prepare_outpass_insert();

CREATE OR REPLACE FUNCTION private.notify_on_profile_approval()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
END $$;
REVOKE ALL ON FUNCTION private.notify_on_profile_approval() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_profile_approval ON public.profiles;
CREATE TRIGGER trg_notify_profile_approval
AFTER UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION private.notify_on_profile_approval();

CREATE OR REPLACE FUNCTION private.notify_on_outpass_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
END $$;
REVOKE ALL ON FUNCTION private.notify_on_outpass_change() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_outpass_change ON public.outpasses;
CREATE TRIGGER trg_notify_outpass_change
AFTER UPDATE ON public.outpasses
FOR EACH ROW EXECUTE FUNCTION private.notify_on_outpass_change();

CREATE OR REPLACE FUNCTION private.notify_on_ticket_status()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
END $$;
REVOKE ALL ON FUNCTION private.notify_on_ticket_status() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_ticket_status ON public.tickets;
CREATE TRIGGER trg_notify_ticket_status
AFTER UPDATE ON public.tickets
FOR EACH ROW EXECUTE FUNCTION private.notify_on_ticket_status();

CREATE OR REPLACE FUNCTION private.notify_on_ticket_comment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
END $$;
REVOKE ALL ON FUNCTION private.notify_on_ticket_comment() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_ticket_comment ON public.ticket_comments;
CREATE TRIGGER trg_notify_ticket_comment
AFTER INSERT ON public.ticket_comments
FOR EACH ROW EXECUTE FUNCTION private.notify_on_ticket_comment();

CREATE OR REPLACE FUNCTION private.notify_on_rent_ledger()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
END $$;
REVOKE ALL ON FUNCTION private.notify_on_rent_ledger() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notify_rent_ledger ON public.rent_ledger;
CREATE TRIGGER trg_notify_rent_ledger
AFTER INSERT OR UPDATE ON public.rent_ledger
FOR EACH ROW EXECUTE FUNCTION private.notify_on_rent_ledger();

CREATE OR REPLACE FUNCTION private.enqueue_push_outbox()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
FOR EACH ROW EXECUTE FUNCTION private.enqueue_push_outbox();

CREATE OR REPLACE FUNCTION private.enqueue_outpass_signing()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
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
FOR EACH ROW EXECUTE FUNCTION private.enqueue_outpass_signing();

CREATE OR REPLACE FUNCTION public.count_pending_outpasses()
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT COUNT(*)::integer
  FROM public.outpasses
  WHERE lower(status) = 'pending' AND return_time > now();
$$;
REVOKE ALL ON FUNCTION public.count_pending_outpasses() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.count_pending_outpasses() TO service_role;

-- ============================================================================
-- 7. VIEWS (SECURITY INVOKER & IST AWARE)
-- ============================================================================

CREATE OR REPLACE VIEW public.current_month_rent_summary WITH (security_invoker = true) AS
SELECT
  to_char(now() AT TIME ZONE 'Asia/Kolkata', 'FMMonth YYYY') AS month_year,
  COALESCE(sum(CASE WHEN lower(trim(COALESCE(status, ''))) = 'paid'
    THEN greatest(COALESCE(amount_due, 0), COALESCE(amount_paid, 0))
    ELSE greatest(COALESCE(amount_paid, 0), 0) END), 0) AS collected_amount,
  COALESCE(sum(CASE WHEN lower(trim(COALESCE(status, ''))) = 'paid' THEN 0
    ELSE greatest(COALESCE(amount_due, 0) - COALESCE(amount_paid, 0), 0) END), 0) AS pending_amount,
  count(*) FILTER (WHERE lower(trim(COALESCE(status, ''))) = 'paid' OR COALESCE(amount_paid, 0) >= COALESCE(amount_due, 0)) AS paid_count,
  count(*) FILTER (WHERE lower(trim(COALESCE(status, ''))) <> 'paid' AND COALESCE(amount_paid, 0) < COALESCE(amount_due, 0)) AS pending_count
FROM public.rent_ledger
WHERE month_year = to_char(now() AT TIME ZONE 'Asia/Kolkata', 'FMMonth YYYY');

CREATE OR REPLACE VIEW public.today_diner_summary WITH (security_invoker = true) AS
WITH total_res AS (
  SELECT count(*) AS total FROM public.profiles WHERE role IN ('student', 'professional')
),
opt_ins AS (
  SELECT
    count(*) FILTER (WHERE meal_type = 'breakfast') AS breakfast,
    count(*) FILTER (WHERE meal_type = 'lunch') AS lunch,
    count(*) FILTER (WHERE meal_type = 'dinner') AS dinner,
    count(DISTINCT resident_id) AS diners
  FROM public.mess_opt_ins
  WHERE opt_in_date = (now() AT TIME ZONE 'Asia/Kolkata')::date
)
SELECT
  total_res.total AS total_residents,
  opt_ins.breakfast,
  opt_ins.lunch,
  opt_ins.dinner,
  greatest(total_res.total - opt_ins.diners, 0) AS opted_out
FROM total_res, opt_ins;

CREATE OR REPLACE VIEW public.occupancy_summary WITH (security_invoker = true) AS
SELECT count(*) AS occupied_beds
FROM public.profiles
WHERE role IN ('student', 'professional')
  AND room_no IS NOT NULL AND trim(room_no) <> '';

CREATE OR REPLACE VIEW public.admin_active_outpasses WITH (security_invoker = true) AS
SELECT id, student_id, leave_type, destination, purpose, departure_time, return_time, status, qr_code_data, approved_by, created_at, updated_at
FROM public.outpasses
WHERE lower(status) IN ('pending', 'approved') AND return_time > now();

-- ============================================================================
-- 8. ROW LEVEL SECURITY (RLS) & AUDITED ACCESS POLICIES
-- ============================================================================

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.beds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rent_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.outpasses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.complaints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ticket_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ticket_activity ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.mess_opt_ins ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.signing_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.push_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.payment_webhook_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.outpass_signing_queue ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.scheduler_sent_markers ENABLE ROW LEVEL SECURITY;
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;

-- Clean drop of previous/legacy policies on all application tables
DO $$ DECLARE pol record; BEGIN
  FOR pol IN SELECT tablename, policyname FROM pg_policies
    WHERE schemaname = 'public' AND tablename IN (
      'profiles', 'rooms', 'beds', 'categories', 'rent_ledger', 'outpasses',
      'complaints', 'tickets', 'ticket_comments', 'ticket_activity',
      'mess_opt_ins', 'notifications', 'signing_keys'
    )
  LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, pol.tablename);
  END LOOP;
END $$;

-- 8.1 Profiles
CREATE POLICY profiles_read ON public.profiles FOR SELECT TO authenticated
  USING (id = (SELECT auth.uid()) OR (SELECT private.is_staff()));

CREATE POLICY profiles_update ON public.profiles FOR UPDATE TO authenticated
  USING (id = (SELECT auth.uid()) OR (SELECT private.is_staff()))
  WITH CHECK (id = (SELECT auth.uid()) OR (SELECT private.is_staff()));

-- 8.2 Rooms & Beds
CREATE POLICY "Enable read access for all authenticated users" ON public.rooms FOR SELECT TO authenticated USING (true);
CREATE POLICY "Enable read access for all authenticated users" ON public.beds FOR SELECT TO authenticated USING (true);
CREATE POLICY "Categories are readable by everyone" ON public.categories FOR SELECT TO authenticated USING (true);

-- 8.3 Rent Ledger
CREATE POLICY rent_read ON public.rent_ledger FOR SELECT TO authenticated
  USING (resident_id = (SELECT auth.uid()) OR (SELECT private.is_staff()));

CREATE POLICY rent_staff_insert ON public.rent_ledger FOR INSERT TO authenticated
  WITH CHECK ((SELECT private.is_staff()));

CREATE POLICY rent_staff_update ON public.rent_ledger FOR UPDATE TO authenticated
  USING ((SELECT private.is_staff())) WITH CHECK ((SELECT private.is_staff()));

CREATE POLICY rent_staff_delete ON public.rent_ledger FOR DELETE TO authenticated
  USING ((SELECT private.is_staff()));

-- 8.4 Outpasses
CREATE POLICY outpasses_read ON public.outpasses FOR SELECT TO authenticated
  USING (student_id = (SELECT auth.uid()) OR (SELECT private.is_staff()));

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

CREATE POLICY outpasses_withdraw ON public.outpasses FOR UPDATE TO authenticated
  USING (student_id = (SELECT auth.uid()) AND lower(status) = 'pending')
  WITH CHECK (student_id = (SELECT auth.uid()) AND lower(status) = 'rejected');

CREATE POLICY outpasses_staff_insert ON public.outpasses FOR INSERT TO authenticated
  WITH CHECK ((SELECT private.is_staff()));

CREATE POLICY outpasses_staff_update ON public.outpasses FOR UPDATE TO authenticated
  USING ((SELECT private.is_staff())) WITH CHECK ((SELECT private.is_staff()));

CREATE POLICY outpasses_staff_delete ON public.outpasses FOR DELETE TO authenticated
  USING ((SELECT private.is_staff()));

-- 8.5 Complaints
CREATE POLICY complaints_read ON public.complaints FOR SELECT TO authenticated
  USING (student_id = (SELECT auth.uid()) OR (SELECT private.is_staff()));

CREATE POLICY complaints_insert ON public.complaints FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.is_approved_or_staff())
    AND student_id = (SELECT auth.uid())
    AND lower(status) = 'open'
    AND assigned_to IS NULL
    AND resolution_notes IS NULL
  );

CREATE POLICY complaints_staff_update ON public.complaints FOR UPDATE TO authenticated
  USING ((SELECT private.is_staff())) WITH CHECK ((SELECT private.is_staff()));

CREATE POLICY complaints_staff_delete ON public.complaints FOR DELETE TO authenticated
  USING ((SELECT private.is_staff()));

-- 8.6 Tickets
CREATE POLICY tickets_read ON public.tickets FOR SELECT TO authenticated
  USING (student_id = (SELECT auth.uid()) OR (SELECT private.is_staff()));

CREATE POLICY tickets_insert ON public.tickets FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.is_approved_or_staff())
    AND student_id = (SELECT auth.uid())
    AND status = 'Open'
    AND assigned_to IS NULL
    AND resolved_at IS NULL
  );

CREATE POLICY tickets_update ON public.tickets FOR UPDATE TO authenticated
  USING (student_id = (SELECT auth.uid()) OR (SELECT private.is_staff()))
  WITH CHECK (student_id = (SELECT auth.uid()) OR (SELECT private.is_staff()));

-- 8.7 Ticket Comments
CREATE POLICY comments_read ON public.ticket_comments FOR SELECT TO authenticated
  USING ((SELECT private.is_staff()) OR (NOT is_internal AND EXISTS (
    SELECT 1 FROM public.tickets t WHERE t.id = ticket_id AND t.student_id = (SELECT auth.uid())
  )));

CREATE POLICY comments_insert ON public.ticket_comments FOR INSERT TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()) AND ((SELECT private.is_staff()) OR (NOT is_internal AND EXISTS (
    SELECT 1 FROM public.tickets t WHERE t.id = ticket_id AND t.student_id = (SELECT auth.uid())
  ))));

-- 8.8 Ticket Activity
CREATE POLICY activity_read ON public.ticket_activity FOR SELECT TO authenticated
  USING ((SELECT private.is_staff()) OR EXISTS (
    SELECT 1 FROM public.tickets t WHERE t.id = ticket_id AND t.student_id = (SELECT auth.uid())
  ));

CREATE POLICY activity_insert ON public.ticket_activity FOR INSERT TO authenticated
  WITH CHECK (actor_id = (SELECT auth.uid()) AND ((SELECT private.is_staff()) OR EXISTS (
    SELECT 1 FROM public.tickets t WHERE t.id = ticket_id AND t.student_id = (SELECT auth.uid())
      AND new_value = t.status AND ((action = 'ticket_created' AND t.status = 'Open')
        OR (action = 'status_changed' AND t.status = 'Closed'))
  )));

-- 8.9 Mess Opt-Ins
CREATE POLICY mess_read ON public.mess_opt_ins FOR SELECT TO authenticated
  USING (resident_id = (SELECT auth.uid()) OR (SELECT private.is_staff()));

CREATE POLICY mess_insert ON public.mess_opt_ins FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.is_approved_or_staff())
    AND resident_id = (SELECT auth.uid())
    AND private.can_edit_meal(opt_in_date, meal_type)
  );

CREATE POLICY mess_delete ON public.mess_opt_ins FOR DELETE TO authenticated
  USING (
    (SELECT private.is_approved_or_staff())
    AND resident_id = (SELECT auth.uid())
    AND private.can_edit_meal(opt_in_date, meal_type)
  );

-- 8.10 In-App Notifications
CREATE POLICY notifications_select ON public.notifications FOR SELECT TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    AND (SELECT private.is_approved_or_staff())
  );

CREATE POLICY notifications_insert ON public.notifications FOR INSERT TO authenticated
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND (SELECT private.is_approved_or_staff())
  );

CREATE POLICY notifications_update ON public.notifications FOR UPDATE TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    AND (SELECT private.is_approved_or_staff())
  )
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND (SELECT private.is_approved_or_staff())
  );

-- 8.11 Ed25519 Signing Keys (read-only active keys for approved residents & staff)
CREATE POLICY signing_keys_read ON public.signing_keys FOR SELECT TO authenticated
  USING ((SELECT private.is_approved_or_staff()) AND is_active = true);

-- 8.12 Storage Objects (Strict Avatar Scoping)
DO $$ DECLARE pol record; BEGIN
  FOR pol IN SELECT policyname FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname LIKE 'avatars_%'
  LOOP
    EXECUTE format('DROP POLICY %I ON storage.objects', pol.policyname);
  END LOOP;
END $$;

CREATE POLICY avatars_read_own ON storage.objects FOR SELECT TO authenticated
  USING (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  );

CREATE POLICY avatars_insert_own ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  );

CREATE POLICY avatars_update_own ON storage.objects FOR UPDATE TO authenticated
  USING (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  );

CREATE POLICY avatars_delete_own ON storage.objects FOR DELETE TO authenticated
  USING (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  );

-- ============================================================================
-- 9. PERMISSIONS & ROLES
-- ============================================================================

-- Explicit Data API access for fresh restores after 2026-10-30. Revoke default
-- table/sequence privileges first so Supabase images with permissive default
-- privileges cannot expose anon or excess authenticated grants (e.g. TRUNCATE).
REVOKE ALL ON SEQUENCE public.ticket_display_sequence FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SEQUENCE public.ticket_display_sequence TO authenticated;
GRANT ALL ON SEQUENCE public.ticket_display_sequence TO service_role;

REVOKE ALL ON
  public.profiles,
  public.rooms,
  public.beds,
  public.categories,
  public.rent_ledger,
  public.outpasses,
  public.complaints,
  public.tickets,
  public.ticket_comments,
  public.ticket_activity,
  public.mess_opt_ins,
  public.notifications,
  public.signing_keys FROM PUBLIC, anon, authenticated;

GRANT SELECT, UPDATE ON public.profiles TO authenticated;
GRANT SELECT ON public.rooms, public.beds, public.categories, public.signing_keys TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON
  public.rent_ledger, public.outpasses, public.complaints TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.tickets, public.notifications TO authenticated;
GRANT SELECT, INSERT ON public.ticket_comments, public.ticket_activity TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.mess_opt_ins TO authenticated;

REVOKE ALL ON TABLE private.push_outbox, private.payment_webhook_events, private.outpass_signing_queue, private.scheduler_sent_markers
  FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE private.push_outbox, private.payment_webhook_events, private.outpass_signing_queue, private.scheduler_sent_markers TO service_role;

REVOKE ALL ON
  public.current_month_rent_summary,
  public.today_diner_summary,
  public.occupancy_summary,
  public.admin_active_outpasses FROM PUBLIC, anon, authenticated;

GRANT SELECT ON public.current_month_rent_summary,
                public.today_diner_summary,
                public.occupancy_summary,
                public.admin_active_outpasses TO authenticated, service_role;

-- Ensure service_role has access to all tables
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;

-- ============================================================================
-- 10. REALTIME CONFIGURATION (PUBLICATION & REPLICA IDENTITY)
-- ============================================================================

DO $$
DECLARE
  tbl text;
  tables_to_add text[] := ARRAY[
    'profiles',
    'outpasses',
    'tickets',
    'ticket_activity',
    'ticket_comments',
    'complaints',
    'rent_ledger',
    'mess_opt_ins',
    'notifications'
  ];
BEGIN
  -- 1. Ensure supabase_realtime publication exists
  IF NOT EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    CREATE PUBLICATION supabase_realtime;
  END IF;

  -- 2. Configure REPLICA IDENTITY FULL and add each active table
  FOREACH tbl IN ARRAY tables_to_add LOOP
    IF EXISTS (
      SELECT 1 FROM information_schema.tables 
      WHERE table_schema = 'public' AND table_name = tbl
    ) THEN
      EXECUTE format('ALTER TABLE public.%I REPLICA IDENTITY FULL', tbl);

      IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables 
        WHERE pubname = 'supabase_realtime' 
          AND schemaname = 'public' 
          AND tablename = tbl
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
      END IF;
    END IF;
  END LOOP;
END $$;

-- ============================================================================
-- 11. SCHEDULED MAINTENANCE (PG_CRON)
-- ============================================================================

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    BEGIN
      IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'expire-due-outpasses') THEN
        PERFORM cron.unschedule('expire-due-outpasses');
      END IF;
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
    PERFORM cron.schedule(
      'expire-due-outpasses',
      '*/15 * * * *',
      'SELECT public.expire_all_due_outpasses();'
    );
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
  RAISE NOTICE 'Skipping cron schedule setup: %', SQLERRM;
END $$;

COMMIT;

