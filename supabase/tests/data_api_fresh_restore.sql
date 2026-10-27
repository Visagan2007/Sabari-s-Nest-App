-- LOCAL EMPTY DATABASE ONLY. Minimal Supabase bootstrap without automatic grants.
-- Run with: psql -X -v ON_ERROR_STOP=1 -d <empty_local_db> -f supabase/tests/data_api_fresh_restore.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public')
     OR EXISTS (SELECT 1 FROM pg_namespace WHERE nspname IN ('auth', 'storage')) THEN
    RAISE EXCEPTION 'This test requires an empty local database';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;
CREATE SCHEMA auth;
CREATE SCHEMA storage;
GRANT USAGE ON SCHEMA public, auth, storage TO anon, authenticated, service_role;
CREATE TABLE auth.users (id uuid PRIMARY KEY, raw_user_meta_data jsonb DEFAULT '{}'::jsonb);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
CREATE TABLE storage.buckets (id text PRIMARY KEY, name text, public boolean);
CREATE TABLE storage.objects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), bucket_id text, name text,
  UNIQUE (bucket_id, name)
);

\ir ../combined_schema_backup.sql

BEGIN;
DO $$
DECLARE tbl record; operation text; expected text[];
BEGIN
  FOR tbl IN SELECT c.oid, c.relname, c.relrowsecurity
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind = 'r'
  LOOP
    IF NOT tbl.relrowsecurity THEN RAISE EXCEPTION 'RLS disabled: %', tbl.relname; END IF;
    expected := CASE tbl.relname
      WHEN 'profiles' THEN ARRAY['SELECT', 'UPDATE']
      WHEN 'rooms' THEN ARRAY['SELECT']
      WHEN 'beds' THEN ARRAY['SELECT']
      WHEN 'categories' THEN ARRAY['SELECT']
      WHEN 'tickets' THEN ARRAY['SELECT', 'INSERT', 'UPDATE']
      WHEN 'notifications' THEN ARRAY['SELECT', 'INSERT', 'UPDATE']
      WHEN 'ticket_comments' THEN ARRAY['SELECT', 'INSERT']
      WHEN 'ticket_activity' THEN ARRAY['SELECT', 'INSERT']
      WHEN 'mess_opt_ins' THEN ARRAY['SELECT', 'INSERT', 'DELETE']
      ELSE ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] END;
    FOREACH operation IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] LOOP
      IF has_table_privilege('anon', tbl.oid, operation) THEN
        RAISE EXCEPTION 'Unexpected anon % access: %', operation, tbl.relname;
      END IF;
      IF has_table_privilege('authenticated', tbl.oid, operation) <> (operation = ANY(expected)) THEN
        RAISE EXCEPTION 'Incorrect authenticated % access: %', operation, tbl.relname;
      END IF;
      IF NOT has_table_privilege('service_role', tbl.oid, operation) THEN
        RAISE EXCEPTION 'Missing service_role % access: %', operation, tbl.relname;
      END IF;
    END LOOP;
    RAISE NOTICE 'PASS: explicit privileges and RLS on %', tbl.relname;
  END LOOP;
END $$;

INSERT INTO auth.users(id) VALUES
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002');
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
DO $$ DECLARE tbl record; visible integer; BEGIN
  -- Run actual reads as the API role, including security-invoker views.
  FOR tbl IN SELECT tablename AS name FROM pg_tables WHERE schemaname = 'public'
    UNION ALL SELECT viewname FROM pg_views WHERE schemaname = 'public'
  LOOP
    EXECUTE format('SELECT count(*) FROM public.%I', tbl.name) INTO visible;
  END LOOP;
  SELECT count(*) INTO visible FROM public.profiles;
  IF visible <> 1 THEN RAISE EXCEPTION 'Profile ownership RLS failed'; END IF;
END $$;
-- Exercise writes and the explicit ticket sequence grant.
INSERT INTO public.notifications(user_id, title, message) VALUES (auth.uid(), 'Test', 'Own notification');
INSERT INTO public.tickets(student_id, title, description) VALUES (auth.uid(), 'Test', 'Own ticket');
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000002';
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.notifications) OR EXISTS (SELECT 1 FROM public.tickets) THEN
    RAISE EXCEPTION 'Another resident can see private rows';
  END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE anon;
DO $$ BEGIN
  BEGIN
    PERFORM 1 FROM public.profiles;
    RAISE EXCEPTION 'Anon read unexpectedly allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;
ROLLBACK;
\echo PASS: fresh restore works without automatic Data API grants
