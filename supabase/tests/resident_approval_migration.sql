-- Run against an empty, disposable local Postgres database with psql.
-- All fixture objects and migration changes are rolled back.
\set ON_ERROR_STOP on
BEGIN;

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
END;
$$;

-- An omitted approval value must use the new-signup default.
INSERT INTO public.profiles (id, name, role)
VALUES ('00000000-0000-0000-0000-000000000002', 'New resident', 'student');

-- The signup trigger must ignore user-editable approval/privilege metadata.
CREATE TABLE public.signup_fixture (id uuid, raw_user_meta_data jsonb);
CREATE TRIGGER signup_fixture_trigger
AFTER INSERT ON public.signup_fixture
FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
INSERT INTO public.signup_fixture (id, raw_user_meta_data)
VALUES ('00000000-0000-0000-0000-000000000003',
        '{"name":"New signup","role":"admin","is_approved":true}');

-- Re-running the migration must preserve pending residents.
\ir ../migrations/20261016000000_add_resident_approval.sql

DO $$
BEGIN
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
END;
$$;

ROLLBACK;
