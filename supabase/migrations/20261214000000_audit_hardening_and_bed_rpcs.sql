-- ============================================================================
-- Migration: Audit Hardening, Atomic Bed RPCs, Constraints, Indexes & pg_cron
-- ============================================================================
-- 1. Enforce profiles.is_approved NOT NULL DEFAULT false (backfill first) &
--    explicitly set is_approved = false inside handle_new_user().
-- 2. Add private.is_approved_or_staff() & private.canonical_bed_key(), lock down
--    public.beds direct writes, and provide atomic assign_bed / vacate_bed /
--    transfer_bed RPCs plus resident-deletion bed vacancy cleanup.
-- 3. Tighten generate_monthly_rent() privileges, gate resident writes/reads on
--    approved status (or staff), restrict resident ticket closing to Open tickets,
--    and split multiple_permissive_policies on rent_ledger & outpasses.
-- 4. Fix count_pending_outpasses(), get_my_payment_summary() initPlan,
--    get_my_roommates() normalization/approval, outpasses updated_at trigger,
--    profiles_canonical_room_bed_unique partial predicate, CHECK constraints,
--    stale @supabase-linter-ignore comments, seeded ticket categories, FK &
--    hot-path indexes (dropping redundant ones), 4-view privileges, and pg_cron.
-- ============================================================================

-- ============================================================================
-- 1. PRIVATE SCHEMA & HELPERS
-- ============================================================================

CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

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

-- ============================================================================
-- 2. PROFILES APPROVAL, NORMALIZATION & SIGNUP TRIGGER
-- ============================================================================

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS is_approved BOOLEAN;
UPDATE public.profiles SET is_approved = true WHERE is_approved IS NULL;
ALTER TABLE public.profiles ALTER COLUMN is_approved SET DEFAULT false;
ALTER TABLE public.profiles ALTER COLUMN is_approved SET NOT NULL;

UPDATE public.profiles
SET room_no = NULLIF(trim(room_no), ''),
    bed_no = NULLIF(trim(bed_no), '')
WHERE (room_no IS NOT NULL AND room_no <> COALESCE(NULLIF(trim(room_no), ''), ''))
   OR (bed_no IS NOT NULL AND bed_no <> COALESCE(NULLIF(trim(bed_no), ''), ''))
   OR room_no = ''
   OR bed_no = '';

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

-- Reconcile profiles.guard_profile_update with (SELECT auth.uid())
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

-- ============================================================================
-- 3. SEED MISSING TICKET CATEGORIES
-- ============================================================================

INSERT INTO public.categories (name, default_sla_hours)
SELECT v.name, v.default_sla_hours
FROM (VALUES
  ('Plumbing', 24),
  ('Electrical', 24),
  ('Wi-Fi', 12),
  ('Cleaning', 24),
  ('Food', 12),
  ('Furniture', 48),
  ('Doors & Locks', 24),
  ('Other', 48)
) AS v(name, default_sla_hours)
WHERE NOT EXISTS (
  SELECT 1 FROM public.categories c WHERE c.name = v.name
);

-- ============================================================================
-- 4. CHECK CONSTRAINTS & PARTIAL CANONICAL BED INDEX
-- ============================================================================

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
  ON public.profiles (room_no)
  WHERE room_no IS NOT NULL AND trim(room_no) <> '';

ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_role_check;
ALTER TABLE public.profiles ADD CONSTRAINT profiles_role_check
  CHECK (role IN ('student', 'professional', 'admin', 'warden', 'staff'));

ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_security_deposit_nonnegative;
ALTER TABLE public.profiles ADD CONSTRAINT profiles_security_deposit_nonnegative
  CHECK (security_deposit IS NULL OR security_deposit >= 0);

ALTER TABLE public.outpasses DROP CONSTRAINT IF EXISTS outpasses_time_order_check;
ALTER TABLE public.outpasses ADD CONSTRAINT outpasses_time_order_check
  CHECK (return_time > departure_time);

ALTER TABLE public.outpasses DROP CONSTRAINT IF EXISTS outpasses_status_check;
ALTER TABLE public.outpasses ADD CONSTRAINT outpasses_status_check
  CHECK (lower(status) IN ('pending', 'approved', 'rejected', 'completed', 'expired'));

ALTER TABLE public.complaints DROP CONSTRAINT IF EXISTS complaints_priority_check;
ALTER TABLE public.complaints ADD CONSTRAINT complaints_priority_check
  CHECK (lower(priority) IN ('low', 'medium', 'high', 'urgent'));

ALTER TABLE public.complaints DROP CONSTRAINT IF EXISTS complaints_status_check;
ALTER TABLE public.complaints ADD CONSTRAINT complaints_status_check
  CHECK (lower(status) IN ('open', 'assigned', 'in_progress', 'in progress', 'on_hold', 'on hold', 'resolved', 'closed', 'rejected'));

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

-- ============================================================================
-- 5. ATOMIC BED MANAGEMENT RPCS & INTEGRITY TRIGGERS
-- ============================================================================

-- Reconcile any orphaned or stale beds rows before RPC enforcement
UPDATE public.beds b
SET resident_id = NULL,
    is_occupied = false
WHERE (
    b.resident_id IS NULL
    AND COALESCE(b.is_occupied, false) = true
  )
  OR (
    b.resident_id IS NOT NULL
    AND NOT EXISTS (
      SELECT 1
      FROM public.profiles p
      JOIN public.rooms r ON r.id = b.room_id
      WHERE p.id = b.resident_id
        AND p.is_approved = true
        AND lower(coalesce(p.role, '')) IN ('student', 'professional')
        AND NULLIF(trim(COALESCE(p.room_no, '')), '') IS NOT NULL
        AND NULLIF(trim(COALESCE(p.bed_no, '')), '') IS NOT NULL
        AND lower(trim(r.room_number)) = lower(trim(p.room_no))
        AND (
          b.bed_identifier = trim(p.bed_no)
          OR private.canonical_bed_key(b.bed_identifier) = private.canonical_bed_key(p.bed_no)
        )
    )
  );

UPDATE public.beds b
SET is_occupied = true,
    resident_id = p.id
FROM public.profiles p,
     public.rooms r
WHERE b.room_id = r.id
  AND p.is_approved = true
  AND lower(coalesce(p.role, '')) IN ('student', 'professional')
  AND NULLIF(trim(COALESCE(p.room_no, '')), '') IS NOT NULL
  AND NULLIF(trim(COALESCE(p.bed_no, '')), '') IS NOT NULL
  AND lower(trim(r.room_number)) = lower(trim(p.room_no))
  AND (
    b.bed_identifier = trim(p.bed_no)
    OR private.canonical_bed_key(b.bed_identifier) = private.canonical_bed_key(p.bed_no)
  )
  AND (b.resident_id IS NULL OR b.resident_id = p.id)
  AND (COALESCE(b.is_occupied, false) = false OR b.resident_id IS NULL);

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

-- Update delete_user_by_id to clear bed assignment before deleting auth.users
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

-- ============================================================================
-- 6. HARDENED FUNCTIONS, TRIGGERS, VIEWS & LINTER COMMENTS
-- ============================================================================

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

CREATE OR REPLACE FUNCTION public.generate_monthly_rent_invoices()
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  inserted_count integer;
BEGIN
  IF NOT private.is_staff() THEN
    RAISE EXCEPTION 'Only staff can generate invoices' USING ERRCODE = '42501';
  END IF;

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

CREATE OR REPLACE FUNCTION public.generate_monthly_rent()
RETURNS void LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT public.generate_monthly_rent_invoices(); $$;
REVOKE ALL ON FUNCTION public.generate_monthly_rent() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_monthly_rent() TO authenticated, service_role;

-- Remove stale @supabase-linter-ignore comments on SECURITY INVOKER functions
COMMENT ON FUNCTION public.is_staff() IS NULL;
COMMENT ON FUNCTION public.get_my_payment_summary() IS NULL;
COMMENT ON FUNCTION public.generate_monthly_rent_invoices() IS NULL;

-- Only allow residents to close their own currently Open tickets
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

-- Maintain outpasses.updated_at automatically on UPDATE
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

CREATE OR REPLACE FUNCTION public.count_pending_outpasses()
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT COUNT(*)::integer
  FROM public.outpasses
  WHERE lower(status) = 'pending' AND return_time > now();
$$;
REVOKE ALL ON FUNCTION public.count_pending_outpasses() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.count_pending_outpasses() TO service_role;

-- Refresh occupancy_summary so whitespace-only room_no never counts
CREATE OR REPLACE VIEW public.occupancy_summary WITH (security_invoker = true) AS
SELECT count(*) AS occupied_beds
FROM public.profiles
WHERE role IN ('student', 'professional')
  AND room_no IS NOT NULL AND trim(room_no) <> '';

-- Ensure all 4 views preserve security_invoker = true and exact read-only authenticated access
ALTER VIEW public.current_month_rent_summary SET (security_invoker = true);
ALTER VIEW public.today_diner_summary SET (security_invoker = true);
ALTER VIEW public.occupancy_summary SET (security_invoker = true);
ALTER VIEW public.admin_active_outpasses SET (security_invoker = true);

REVOKE ALL ON
  public.current_month_rent_summary,
  public.today_diner_summary,
  public.occupancy_summary,
  public.admin_active_outpasses FROM PUBLIC, anon, authenticated;

GRANT SELECT ON
  public.current_month_rent_summary,
  public.today_diner_summary,
  public.occupancy_summary,
  public.admin_active_outpasses TO authenticated, service_role;

-- ============================================================================
-- 7. ROW LEVEL SECURITY POLICIES & PRIVILEGE LOCKDOWN
-- ============================================================================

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
  public.notifications FROM PUBLIC, anon, authenticated;

GRANT SELECT, UPDATE ON public.profiles TO authenticated;
GRANT SELECT ON public.rooms, public.beds, public.categories TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON
  public.rent_ledger, public.outpasses, public.complaints TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.tickets, public.notifications TO authenticated;
GRANT SELECT, INSERT ON public.ticket_comments, public.ticket_activity TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.mess_opt_ins TO authenticated;
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;

-- Rent Ledger: split FOR ALL into explicit INSERT/UPDATE/DELETE staff policies
DROP POLICY IF EXISTS rent_staff_write ON public.rent_ledger;
DROP POLICY IF EXISTS rent_staff_insert ON public.rent_ledger;
DROP POLICY IF EXISTS rent_staff_update ON public.rent_ledger;
DROP POLICY IF EXISTS rent_staff_delete ON public.rent_ledger;

CREATE POLICY rent_staff_insert ON public.rent_ledger FOR INSERT TO authenticated
  WITH CHECK ((SELECT private.is_staff()));
CREATE POLICY rent_staff_update ON public.rent_ledger FOR UPDATE TO authenticated
  USING ((SELECT private.is_staff())) WITH CHECK ((SELECT private.is_staff()));
CREATE POLICY rent_staff_delete ON public.rent_ledger FOR DELETE TO authenticated
  USING ((SELECT private.is_staff()));

-- Outpasses: gate resident insert on approval + split outpasses_staff FOR ALL
DROP POLICY IF EXISTS outpasses_insert ON public.outpasses;
CREATE POLICY outpasses_insert ON public.outpasses FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.is_approved_or_staff())
    AND student_id = (SELECT auth.uid())
    AND lower(status) = 'pending'
    AND approved_by IS NULL
    AND return_time > departure_time
    AND return_time > now()
    AND departure_time >= now() - interval '1 minute'
  );

DROP POLICY IF EXISTS outpasses_staff ON public.outpasses;
DROP POLICY IF EXISTS outpasses_staff_insert ON public.outpasses;
DROP POLICY IF EXISTS outpasses_staff_update ON public.outpasses;
DROP POLICY IF EXISTS outpasses_staff_delete ON public.outpasses;

CREATE POLICY outpasses_staff_insert ON public.outpasses FOR INSERT TO authenticated
  WITH CHECK ((SELECT private.is_staff()));
CREATE POLICY outpasses_staff_update ON public.outpasses FOR UPDATE TO authenticated
  USING ((SELECT private.is_staff())) WITH CHECK ((SELECT private.is_staff()));
CREATE POLICY outpasses_staff_delete ON public.outpasses FOR DELETE TO authenticated
  USING ((SELECT private.is_staff()));

-- Complaints: gate resident insert on approval
DROP POLICY IF EXISTS complaints_insert ON public.complaints;
CREATE POLICY complaints_insert ON public.complaints FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.is_approved_or_staff())
    AND student_id = (SELECT auth.uid())
    AND lower(status) = 'open'
    AND assigned_to IS NULL
    AND resolution_notes IS NULL
  );

-- Tickets: gate resident insert on approval
DROP POLICY IF EXISTS tickets_insert ON public.tickets;
CREATE POLICY tickets_insert ON public.tickets FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.is_approved_or_staff())
    AND student_id = (SELECT auth.uid())
    AND status = 'Open'
    AND assigned_to IS NULL
    AND resolved_at IS NULL
  );

-- Mess Opt-Ins: gate insert/delete on approval
DROP POLICY IF EXISTS mess_insert ON public.mess_opt_ins;
CREATE POLICY mess_insert ON public.mess_opt_ins FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.is_approved_or_staff())
    AND resident_id = (SELECT auth.uid())
    AND private.can_edit_meal(opt_in_date, meal_type)
  );

DROP POLICY IF EXISTS mess_delete ON public.mess_opt_ins;
CREATE POLICY mess_delete ON public.mess_opt_ins FOR DELETE TO authenticated
  USING (
    (SELECT private.is_approved_or_staff())
    AND resident_id = (SELECT auth.uid())
    AND private.can_edit_meal(opt_in_date, meal_type)
  );

-- In-App Notifications: gate read/insert/update on approval
DROP POLICY IF EXISTS notifications_select ON public.notifications;
CREATE POLICY notifications_select ON public.notifications FOR SELECT TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    AND (SELECT private.is_approved_or_staff())
  );

DROP POLICY IF EXISTS notifications_insert ON public.notifications;
CREATE POLICY notifications_insert ON public.notifications FOR INSERT TO authenticated
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND (SELECT private.is_approved_or_staff())
  );

DROP POLICY IF EXISTS notifications_update ON public.notifications;
CREATE POLICY notifications_update ON public.notifications FOR UPDATE TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    AND (SELECT private.is_approved_or_staff())
  )
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND (SELECT private.is_approved_or_staff())
  );

-- ============================================================================
-- 8. PERFORMANCE & FOREIGN KEY INDEXES
-- ============================================================================

-- Drop 3 redundant prefix/duplicate indexes
DROP INDEX IF EXISTS public.idx_outpasses_student_id;
DROP INDEX IF EXISTS public.mess_opt_ins_date_idx;
DROP INDEX IF EXISTS public.idx_rent_ledger_resident_month;

-- 8 Missing Foreign Key Indexes (non-partial for planner/linter FK coverage)
CREATE INDEX IF NOT EXISTS idx_beds_resident_id
  ON public.beds (resident_id);
CREATE INDEX IF NOT EXISTS idx_outpasses_approved_by
  ON public.outpasses (approved_by);
CREATE INDEX IF NOT EXISTS idx_complaints_assigned_to
  ON public.complaints (assigned_to);
CREATE INDEX IF NOT EXISTS idx_tickets_category_id
  ON public.tickets (category_id);
CREATE INDEX IF NOT EXISTS idx_tickets_assigned_to
  ON public.tickets (assigned_to);
CREATE INDEX IF NOT EXISTS idx_ticket_comments_user_id
  ON public.ticket_comments (user_id);
CREATE INDEX IF NOT EXISTS idx_ticket_activity_actor_id
  ON public.ticket_activity (actor_id);
CREATE INDEX IF NOT EXISTS idx_notifications_user_id
  ON public.notifications (user_id);

-- Hot-path Query Indexes
CREATE INDEX IF NOT EXISTS idx_profiles_pending_approvals
  ON public.profiles (is_approved)
  WHERE is_approved = false;
CREATE INDEX IF NOT EXISTS idx_profiles_role
  ON public.profiles (role);
CREATE INDEX IF NOT EXISTS idx_outpasses_active_due
  ON public.outpasses (return_time)
  WHERE lower(status) IN ('approved', 'pending');
CREATE INDEX IF NOT EXISTS idx_tickets_created_id_desc
  ON public.tickets (created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_tickets_lower_status
  ON public.tickets (lower(status));
CREATE INDEX IF NOT EXISTS idx_rent_ledger_resident_created_desc
  ON public.rent_ledger (resident_id, created_at DESC, id DESC);

-- ============================================================================
-- 9. SCHEDULED MAINTENANCE (PG_CRON)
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
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'Skipping cron schedule setup: %', SQLERRM;
END $$;
