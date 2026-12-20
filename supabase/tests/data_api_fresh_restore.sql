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
DECLARE
  tbl record;
  vw record;
  operation text;
  expected text[];
  view_names text[] := ARRAY[]::text[];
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
      WHEN 'signing_keys' THEN ARRAY['SELECT']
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

  FOR vw IN SELECT c.oid, c.relname, c.reloptions, c.relacl, c.relowner
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind = 'v'
    ORDER BY c.relname
  LOOP
    view_names := array_append(view_names, vw.relname::text);
    IF NOT ('security_invoker=true' = ANY(COALESCE(vw.reloptions, ARRAY[]::text[]))) THEN
      RAISE EXCEPTION 'Missing security_invoker=true on view: %', vw.relname;
    END IF;
    IF EXISTS (
      SELECT 1
      FROM aclexplode(COALESCE(vw.relacl, acldefault('r', vw.relowner))) a
      WHERE a.grantee = 0
    ) THEN
      RAISE EXCEPTION 'Unexpected PUBLIC privilege on view: %', vw.relname;
    END IF;
    FOREACH operation IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] LOOP
      IF has_table_privilege('anon', vw.oid, operation) THEN
        RAISE EXCEPTION 'Unexpected anon % access on view: %', operation, vw.relname;
      END IF;
      IF has_table_privilege('authenticated', vw.oid, operation) <> (operation = 'SELECT') THEN
        RAISE EXCEPTION 'Incorrect authenticated % access on view: %', operation, vw.relname;
      END IF;
      IF NOT has_table_privilege('service_role', vw.oid, operation) THEN
        RAISE EXCEPTION 'Missing service_role % access on view: %', operation, vw.relname;
      END IF;
    END LOOP;
    RAISE NOTICE 'PASS: explicit privileges and security_invoker on view %', vw.relname;
  END LOOP;

  IF view_names <> ARRAY[
    'admin_active_outpasses',
    'current_month_rent_summary',
    'occupancy_summary',
    'today_diner_summary'
  ] THEN
    RAISE EXCEPTION 'Unexpected public view set: %', view_names;
  END IF;

  IF has_function_privilege('anon', 'public.generate_monthly_rent()', 'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM pg_proc p,
            LATERAL aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
       WHERE p.oid = 'public.generate_monthly_rent()'::regprocedure
         AND a.grantee = 0
     ) THEN
    RAISE EXCEPTION 'PUBLIC or anon unexpectedly has EXECUTE on generate_monthly_rent()';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.generate_monthly_rent()', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.generate_monthly_rent()', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated/service_role missing EXECUTE on generate_monthly_rent()';
  END IF;
  RAISE NOTICE 'PASS: generate_monthly_rent() EXECUTE privileges locked down';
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

  -- Unapproved residents cannot insert notifications or tickets.
  BEGIN
    INSERT INTO public.notifications(user_id, title, message) VALUES (auth.uid(), 'Blocked', 'Unapproved');
    RAISE EXCEPTION 'Unapproved resident unexpectedly inserted notification';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    INSERT INTO public.tickets(student_id, title, description) VALUES (auth.uid(), 'Blocked', 'Unapproved');
    RAISE EXCEPTION 'Unapproved resident unexpectedly inserted ticket';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;
UPDATE public.profiles SET is_approved = true WHERE id = '00000000-0000-0000-0000-000000000001';
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
DO $$ DECLARE tbl record; visible integer; BEGIN
  -- Preserve view-read contract after approval as well.
  FOR tbl IN SELECT tablename AS name FROM pg_tables WHERE schemaname = 'public'
    UNION ALL SELECT viewname FROM pg_views WHERE schemaname = 'public'
  LOOP
    EXECUTE format('SELECT count(*) FROM public.%I', tbl.name) INTO visible;
  END LOOP;
END $$;
-- Exercise writes and the explicit ticket sequence grant for an approved resident.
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
DO $$ DECLARE vw record; BEGIN
  BEGIN
    PERFORM 1 FROM public.profiles;
    RAISE EXCEPTION 'Anon read unexpectedly allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  FOR vw IN SELECT viewname FROM pg_views WHERE schemaname = 'public' LOOP
    BEGIN
      EXECUTE format('SELECT 1 FROM public.%I LIMIT 1', vw.viewname);
      RAISE EXCEPTION 'Anon view read unexpectedly allowed on %', vw.viewname;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
  END LOOP;
END $$;
RESET ROLE;
ROLLBACK;
\echo PASS: fresh restore works without automatic Data API grants
