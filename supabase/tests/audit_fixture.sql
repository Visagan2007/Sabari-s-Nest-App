-- Synthetic schema fixture matching the audited deployed columns and policies.
-- LOCAL EMPTY DATABASE ONLY. Never run this fixture against a live project.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth;
CREATE SCHEMA storage;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT current_user::text $$;
GRANT USAGE ON SCHEMA auth,storage,public TO authenticated,anon,service_role;
CREATE TABLE auth.users (id uuid PRIMARY KEY, raw_user_meta_data jsonb DEFAULT '{}'::jsonb);
CREATE TABLE public.profiles (
  "id" uuid PRIMARY KEY,
  "created_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "deposit_paid" boolean DEFAULT false,
  "security_deposit" integer DEFAULT 10000,
  "name" text,
  "phone" text,
  "role" text,
  "institution" text,
  "guardian_name" text,
  "guardian_phone" text,
  "avatar_url" text,
  "room_no" text,
  "bed_no" text,
  "is_approved" boolean NOT NULL DEFAULT false
);
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.profiles TO authenticated;
CREATE TABLE public.rent_ledger (
  "room_rent" numeric,
  "mess_charges" numeric,
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "resident_id" uuid,
  "amount_due" numeric,
  "amount_paid" numeric DEFAULT 0,
  "due_date" date,
  "created_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "payment_method" text,
  "upi_reference" text,
  "month_year" text,
  "status" text DEFAULT 'pending'::text
);
ALTER TABLE public.rent_ledger ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.rent_ledger TO authenticated;
CREATE TABLE public.outpasses (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "student_id" uuid,
  "departure_time" timestamp with time zone,
  "return_time" timestamp with time zone,
  "approved_by" uuid,
  "created_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "updated_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "leave_type" text DEFAULT 'Day Out'::text,
  "destination" text,
  "purpose" text,
  "status" text DEFAULT 'pending'::text,
  "qr_code_data" text
);
ALTER TABLE public.outpasses ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.outpasses TO authenticated;
CREATE TABLE public.tickets (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "student_id" uuid,
  "category_id" uuid,
  "assigned_to" uuid,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "resolved_at" timestamp with time zone,
  "location" text,
  "priority" text DEFAULT 'Medium'::text,
  "status" text DEFAULT 'Open'::text,
  "display_id" text DEFAULT ('TKT-'::text || (floor((random() * (1000000)::double precision)))::text),
  "title" text,
  "description" text
);
ALTER TABLE public.tickets ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.tickets TO authenticated;
CREATE TABLE public.ticket_activity (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "ticket_id" uuid,
  "actor_id" uuid,
  "created_at" timestamp with time zone DEFAULT now(),
  "action" text,
  "old_value" text,
  "new_value" text
);
ALTER TABLE public.ticket_activity ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ticket_activity TO authenticated;
CREATE TABLE public.ticket_comments (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "ticket_id" uuid,
  "user_id" uuid,
  "is_internal" boolean DEFAULT false,
  "created_at" timestamp with time zone DEFAULT now(),
  "message" text
);
ALTER TABLE public.ticket_comments ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ticket_comments TO authenticated;
CREATE TABLE public.complaints (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "student_id" uuid,
  "assigned_to" uuid,
  "created_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "updated_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "category" text DEFAULT 'Other'::text,
  "title" text,
  "description" text,
  "priority" text DEFAULT 'medium'::text,
  "status" text DEFAULT 'open'::text,
  "resolution_notes" text
);
ALTER TABLE public.complaints ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.complaints TO authenticated;
CREATE TABLE public.mess_opt_ins (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "resident_id" uuid,
  "opt_in_date" date,
  "created_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "meal_type" text
);
ALTER TABLE public.mess_opt_ins ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.mess_opt_ins TO authenticated;
CREATE TABLE public.rooms (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "floor_number" integer,
  "created_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "room_number" text
);
ALTER TABLE public.rooms ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.rooms TO authenticated;
CREATE TABLE public.beds (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "room_id" uuid,
  "is_occupied" boolean DEFAULT false,
  "resident_id" uuid,
  "created_at" timestamp with time zone DEFAULT timezone('utc'::text, now()),
  "bed_identifier" text
);
ALTER TABLE public.beds ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.beds TO authenticated;
CREATE TABLE public.categories (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "default_sla_hours" integer DEFAULT 48,
  "created_at" timestamp with time zone DEFAULT now(),
  "name" text
);
ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.categories TO authenticated;
CREATE TABLE public.notifications (
  "id" uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "user_id" uuid,
  "is_read" boolean DEFAULT false,
  "created_at" timestamp with time zone DEFAULT now(),
  "title" text,
  "message" text
);
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.notifications TO authenticated;
ALTER TABLE public.profiles ADD FOREIGN KEY(id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE public.tickets ADD FOREIGN KEY(student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;
ALTER TABLE public.outpasses ADD FOREIGN KEY(student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;
ALTER TABLE public.rent_ledger ADD FOREIGN KEY(resident_id) REFERENCES public.profiles(id) ON DELETE CASCADE;
ALTER TABLE public.ticket_comments ADD FOREIGN KEY(ticket_id) REFERENCES public.tickets(id) ON DELETE CASCADE;
ALTER TABLE public.ticket_activity ADD FOREIGN KEY(ticket_id) REFERENCES public.tickets(id) ON DELETE CASCADE;
ALTER TABLE public.mess_opt_ins ADD CONSTRAINT "mess_opt_ins_meal_type_check" CHECK ((meal_type = ANY (ARRAY['breakfast'::text, 'lunch'::text, 'dinner'::text])));
ALTER TABLE public.tickets ADD CONSTRAINT "tickets_priority_check" CHECK ((priority = ANY (ARRAY['Low'::text, 'Medium'::text, 'High'::text, 'Urgent'::text])));
ALTER TABLE public.tickets ADD CONSTRAINT "tickets_status_check" CHECK ((status = ANY (ARRAY['Open'::text, 'Assigned'::text, 'In Progress'::text, 'Resolved'::text, 'Closed'::text, 'On Hold'::text, 'Rejected'::text])));
ALTER TABLE public.beds ADD CONSTRAINT "beds_room_id_bed_identifier_key" UNIQUE (room_id, bed_identifier);
ALTER TABLE public.categories ADD CONSTRAINT "categories_name_key" UNIQUE (name);
ALTER TABLE public.mess_opt_ins ADD CONSTRAINT "mess_opt_ins_resident_date_meal_key" UNIQUE (resident_id, opt_in_date, meal_type);
ALTER TABLE public.profiles ADD CONSTRAINT "profiles_room_bed_key" UNIQUE (room_no, bed_no);
ALTER TABLE public.rooms ADD CONSTRAINT "rooms_room_number_key" UNIQUE (room_number);
ALTER TABLE public.tickets ADD CONSTRAINT "tickets_display_id_key" UNIQUE (display_id);
CREATE OR REPLACE FUNCTION public.delete_user_by_id(target_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  -- Verify the person calling this function is actually staff/admin
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Unauthorized: Only staff can delete users.';
  END IF;

  -- Proceed with deletion
  DELETE FROM auth.users WHERE id = target_user_id;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.expire_all_due_outpasses()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  updated_count integer;
BEGIN
  UPDATE public.outpasses
  SET status = 'completed', updated_at = timezone('utc', now())
  WHERE status = 'approved'
    AND return_time < timezone('utc', now());
  
  GET DIAGNOSTICS updated_count = ROW_COUNT;
  RETURN updated_count;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.generate_monthly_rent_invoices()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  current_month text := trim(to_char(timezone('utc', now()), 'Month')) || ' ' || to_char(timezone('utc', now()), 'YYYY');
  due_date_val date := (date_trunc('month', timezone('utc', now())) + interval '7 days')::date;
  inserted_count integer := 0;
  resident_record record;
BEGIN
  -- ADMIN CHECK: caller must be staff/admin/warden
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Insufficient privileges: admin only';
  END IF;

  -- Loop students who don't have an invoice for this month
  FOR resident_record IN
    SELECT p.id,
           COALESCE(
             (SELECT amount_due
              FROM public.rent_ledger rl
              WHERE rl.resident_id = p.id
              ORDER BY rl.created_at DESC
              LIMIT 1),
             8500
           ) AS last_amount
    FROM public.profiles p
    WHERE p.role IN ('student', 'professional')
      AND p.room_no IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM public.rent_ledger rl2
        WHERE rl2.resident_id = p.id AND rl2.month_year = current_month
      )
  LOOP
    INSERT INTO public.rent_ledger (resident_id, month_year, amount_due, amount_paid, due_date, status)
    VALUES (resident_record.id, current_month, resident_record.last_amount, 0, due_date_val, 'pending');
    inserted_count := inserted_count + 1;
  END LOOP;
  RETURN inserted_count;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.get_my_payment_summary()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_profile jsonb;
  v_invoices jsonb;
  v_total_due numeric := 0;
  v_total_paid numeric := 0;
BEGIN
  -- Security check: caller must be authenticated
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  -- 1. Fetch resident profile metadata
  SELECT jsonb_build_object(
    'name', p.name,
    'room_no', p.room_no,
    'bed_no', p.bed_no,
    'deposit_paid', COALESCE(p.deposit_paid, false),
    'security_deposit', p.security_deposit
  ) INTO v_profile
  FROM public.profiles p
  WHERE p.id = v_user_id;

  -- 2. Fetch invoice rows and compute balances atomically
  WITH student_invoices AS (
    SELECT 
      id,
      status,
      amount_due,
      COALESCE(amount_paid, 0) AS amount_paid,
      month_year,
      due_date,
      created_at,
      room_rent,
      mess_charges
    FROM public.rent_ledger
    WHERE resident_id = v_user_id
    ORDER BY created_at DESC
  )
  SELECT 
    COALESCE(jsonb_agg(to_jsonb(i)), '[]'::jsonb),
    COALESCE(SUM(
      CASE 
        WHEN LOWER(TRIM(i.status)) != 'paid' THEN GREATEST(i.amount_due - i.amount_paid, 0)
        ELSE 0
      END
    ), 0),
    COALESCE(SUM(
      CASE 
        WHEN LOWER(TRIM(i.status)) = 'paid' THEN 
          CASE WHEN i.amount_paid > 0 THEN i.amount_paid ELSE i.amount_due END
        ELSE GREATEST(i.amount_paid, 0)
      END
    ), 0)
  INTO v_invoices, v_total_due, v_total_paid
  FROM student_invoices i;

  -- 3. Return consolidated payload
  RETURN jsonb_build_object(
    'profile', COALESCE(v_profile, '{}'::jsonb),
    'total_due', v_total_due,
    'total_paid', v_total_paid,
    'invoices', v_invoices
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.profiles (id, name, phone, role, institution, guardian_name, guardian_phone)
  values (
    new.id,
    new.raw_user_meta_data->>'name',
    new.raw_user_meta_data->>'phone',
    new.raw_user_meta_data->>'role',
    new.raw_user_meta_data->>'institution',
    new.raw_user_meta_data->>'guardian_name',
    new.raw_user_meta_data->>'guardian_phone'
  );
  return new;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.is_staff()
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles 
    WHERE id = auth.uid() 
    AND role IN ('admin', 'staff', 'warden')
  );
$function$
;
CREATE OR REPLACE FUNCTION public.trg_outpass_auto_expire()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  -- If status is 'approved' and return_time is in the past, force 'completed'
  IF NEW.status = 'approved' AND NEW.return_time < timezone('utc', now()) THEN
    NEW.status := 'completed';
    NEW.updated_at := timezone('utc', now());
  END IF;
  RETURN NEW;
END;
$function$
;
CREATE POLICY "Enable read access for all authenticated users" ON public.beds FOR SELECT TO authenticated USING (true);
CREATE POLICY "Categories are readable by everyone" ON public.categories FOR SELECT TO PUBLIC USING ((auth.role() = 'authenticated'::text));
CREATE POLICY "Admins can delete complaints" ON public.complaints FOR DELETE TO PUBLIC USING ((( SELECT profiles.role
   FROM profiles
  WHERE (profiles.id = auth.uid())) = ANY (ARRAY['admin'::text, 'warden'::text, 'staff'::text])));
CREATE POLICY "Admins can update complaints" ON public.complaints FOR UPDATE TO PUBLIC USING ((( SELECT profiles.role
   FROM profiles
  WHERE (profiles.id = auth.uid())) = ANY (ARRAY['admin'::text, 'warden'::text, 'staff'::text])));
CREATE POLICY "Admins can view complaints" ON public.complaints FOR SELECT TO PUBLIC USING ((( SELECT profiles.role
   FROM profiles
  WHERE (profiles.id = auth.uid())) = ANY (ARRAY['admin'::text, 'warden'::text, 'staff'::text])));
CREATE POLICY "Students can create complaints" ON public.complaints FOR INSERT TO PUBLIC WITH CHECK ((student_id = auth.uid()));
CREATE POLICY "Students can view their own complaints" ON public.complaints FOR SELECT TO PUBLIC USING ((student_id = auth.uid()));
CREATE POLICY "Admins can read all opt-ins" ON public.mess_opt_ins FOR SELECT TO PUBLIC USING ((( SELECT profiles.role
   FROM profiles
  WHERE (profiles.id = auth.uid())) = 'admin'::text));
CREATE POLICY "Residents can delete own opt-ins" ON public.mess_opt_ins FOR DELETE TO authenticated USING ((auth.uid() = resident_id));
CREATE POLICY "Residents can insert own opt-ins" ON public.mess_opt_ins FOR INSERT TO authenticated WITH CHECK ((auth.uid() = resident_id));
CREATE POLICY "Residents can read own opt-ins" ON public.mess_opt_ins FOR SELECT TO authenticated USING ((auth.uid() = resident_id));
CREATE POLICY "Users can insert their own notifications" ON public.notifications FOR INSERT TO PUBLIC WITH CHECK ((auth.uid() = user_id));
CREATE POLICY "Users can update their own notifications" ON public.notifications FOR UPDATE TO PUBLIC USING ((auth.uid() = user_id));
CREATE POLICY "Users can view their own notifications" ON public.notifications FOR SELECT TO PUBLIC USING ((auth.uid() = user_id));
CREATE POLICY "Admins have full access to outpasses" ON public.outpasses FOR ALL TO PUBLIC USING ((( SELECT profiles.role
   FROM profiles
  WHERE (profiles.id = auth.uid())) = ANY (ARRAY['admin'::text, 'warden'::text, 'staff'::text])));
CREATE POLICY "Students can create their own outpass requests" ON public.outpasses FOR INSERT TO PUBLIC WITH CHECK ((student_id = auth.uid()));
CREATE POLICY "Students can view their own outpasses" ON public.outpasses FOR SELECT TO PUBLIC USING ((student_id = auth.uid()));
CREATE POLICY "Admins can update all profiles." ON public.profiles FOR UPDATE TO PUBLIC USING ((( SELECT profiles_1.role
   FROM profiles profiles_1
  WHERE (profiles_1.id = auth.uid())) = 'admin'::text));
CREATE POLICY "Allow individual update" ON public.profiles FOR UPDATE TO PUBLIC USING ((auth.uid() = id));
CREATE POLICY "Allow read access to profiles" ON public.profiles FOR SELECT TO PUBLIC USING (true);
CREATE POLICY "Admins have full access to rent_ledger." ON public.rent_ledger FOR ALL TO PUBLIC USING ((( SELECT profiles.role
   FROM profiles
  WHERE (profiles.id = auth.uid())) = 'admin'::text));
CREATE POLICY "Residents can view their own rent ledger." ON public.rent_ledger FOR SELECT TO PUBLIC USING ((resident_id = auth.uid()));
CREATE POLICY "Enable read access for all authenticated users" ON public.rooms FOR SELECT TO authenticated USING (true);
CREATE POLICY "Staff can insert activity log" ON public.ticket_activity FOR INSERT TO PUBLIC WITH CHECK (is_staff());
CREATE POLICY "Staff can view activity log" ON public.ticket_activity FOR SELECT TO PUBLIC USING (is_staff());
CREATE POLICY "Students can insert activity log" ON public.ticket_activity FOR INSERT TO PUBLIC WITH CHECK ((auth.uid() = actor_id));
CREATE POLICY "Users can insert comments" ON public.ticket_comments FOR INSERT TO PUBLIC WITH CHECK ((auth.uid() = user_id));
CREATE POLICY "Users can view comments on accessible tickets" ON public.ticket_comments FOR SELECT TO PUBLIC USING ((((NOT is_internal) AND (EXISTS ( SELECT 1
   FROM tickets
  WHERE ((tickets.id = ticket_comments.ticket_id) AND (tickets.student_id = auth.uid()))))) OR is_staff()));
CREATE POLICY "Staff can update tickets" ON public.tickets FOR UPDATE TO PUBLIC USING (is_staff());
CREATE POLICY "Staff can view all tickets" ON public.tickets FOR SELECT TO PUBLIC USING (is_staff());
CREATE POLICY "Students can create tickets" ON public.tickets FOR INSERT TO PUBLIC WITH CHECK ((auth.uid() = student_id));
CREATE POLICY "Students can update own tickets" ON public.tickets FOR UPDATE TO PUBLIC USING ((auth.uid() = student_id));
CREATE POLICY "Students can view own tickets" ON public.tickets FOR SELECT TO PUBLIC USING ((auth.uid() = student_id));
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
CREATE TRIGGER trg_outpass_auto_expire BEFORE INSERT OR UPDATE ON public.outpasses FOR EACH ROW EXECUTE FUNCTION public.trg_outpass_auto_expire();
CREATE TABLE IF NOT EXISTS storage.buckets (
  id text PRIMARY KEY,
  name text,
  public boolean
);
CREATE TABLE storage.objects(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),bucket_id text,name text, UNIQUE(bucket_id,name));
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON storage.objects TO authenticated;
