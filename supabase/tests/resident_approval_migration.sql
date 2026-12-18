-- Run against an empty, disposable local Postgres database with psql.
-- All fixture objects and migration changes are rolled back.
\set ON_ERROR_STOP on
BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END;
$$;

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  name text,
  phone text,
  role text,
  institution text,
  guardian_name text,
  guardian_phone text
);
INSERT INTO public.profiles (id, name, role)
VALUES ('00000000-0000-0000-0000-000000000001', 'Existing resident', 'student');

\ir ../migrations/20261016000000_add_resident_approval.sql

DO $$
BEGIN
  IF (SELECT is_approved FROM public.profiles
      WHERE id = '00000000-0000-0000-0000-000000000001') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Existing residents must retain access';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'profiles'
      AND a.attname = 'is_approved'
      AND a.attnotnull = true
  ) THEN
    RAISE EXCEPTION 'profiles.is_approved must be NOT NULL after backfill';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname = 'public'
      AND tablename = 'profiles'
      AND indexname = 'idx_profiles_pending_approvals'
  ) THEN
    RAISE EXCEPTION 'idx_profiles_pending_approvals index missing';
  END IF;
  BEGIN
    INSERT INTO public.profiles (id, name, role, is_approved)
    VALUES ('00000000-0000-0000-0000-000000000099', 'Null approval', 'student', NULL);
    RAISE EXCEPTION 'NULL is_approved unexpectedly allowed';
  EXCEPTION WHEN not_null_violation THEN
    NULL;
  END;
  IF has_function_privilege('anon', 'public.handle_new_user()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.handle_new_user()', 'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM pg_proc p,
            LATERAL aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
       WHERE p.oid = 'public.handle_new_user()'::regprocedure
         AND a.grantee = 0
     ) THEN
    RAISE EXCEPTION 'handle_new_user() must not be executable by PUBLIC, anon, or authenticated';
  END IF;
END;
$$;

-- An omitted approval value must use the new-signup default.
INSERT INTO public.profiles (id, name, role)
VALUES ('00000000-0000-0000-0000-000000000002', 'New resident', 'student');

-- Explicitly approved resident created after initial migration.
INSERT INTO public.profiles (id, name, role, is_approved)
VALUES ('00000000-0000-0000-0000-000000000004', 'Approved resident', 'professional', true);

-- The signup trigger must ignore user-editable approval/privilege metadata.
CREATE TABLE public.signup_fixture (id uuid, raw_user_meta_data jsonb);
CREATE TRIGGER signup_fixture_trigger
AFTER INSERT ON public.signup_fixture
FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
INSERT INTO public.signup_fixture (id, raw_user_meta_data)
VALUES ('00000000-0000-0000-0000-000000000003',
        '{"name":"New signup","role":"admin","is_approved":true}');

-- Re-running the migration must preserve both pending and already-approved residents.
\ir ../migrations/20261016000000_add_resident_approval.sql

DO $$
BEGIN
  IF (SELECT is_approved FROM public.profiles
      WHERE id = '00000000-0000-0000-0000-000000000001') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Grandfathered approved resident must remain approved after re-run';
  END IF;
  IF (SELECT is_approved FROM public.profiles
      WHERE id = '00000000-0000-0000-0000-000000000004') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Approved resident must remain approved after re-run';
  END IF;
  IF (SELECT is_approved FROM public.profiles
      WHERE id = '00000000-0000-0000-0000-000000000002') IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'New residents must await approval';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = '00000000-0000-0000-0000-000000000003'
      AND is_approved = false AND role = 'student'
  ) THEN
    RAISE EXCEPTION 'Signup metadata must not grant approval or staff access';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname = 'public'
      AND tablename = 'profiles'
      AND indexname = 'idx_profiles_pending_approvals'
  ) THEN
    RAISE EXCEPTION 'idx_profiles_pending_approvals index missing after re-run';
  END IF;
END;
$$;

ROLLBACK;
\echo PASS: resident approval migration verified
