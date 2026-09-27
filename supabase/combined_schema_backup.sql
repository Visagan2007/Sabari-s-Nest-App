-- Add avatar_url column to profiles
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS avatar_url text;

-- Create avatars bucket
INSERT INTO storage.buckets (id, name, public) VALUES ('avatars', 'avatars', true)
ON CONFLICT (id) DO NOTHING;

-- Storage RLS Policies
-- Allow anyone to read avatars
CREATE POLICY "Avatar images are publicly accessible."
  ON storage.objects FOR SELECT
  USING ( bucket_id = 'avatars' );

-- Allow authenticated users to upload avatars
CREATE POLICY "Anyone can upload an avatar."
  ON storage.objects FOR INSERT
  WITH CHECK ( bucket_id = 'avatars' AND auth.role() = 'authenticated' );

-- Allow users to update their own avatars
CREATE POLICY "Anyone can update their own avatar."
  ON storage.objects FOR UPDATE
  USING ( bucket_id = 'avatars' AND auth.role() = 'authenticated' );
-- Add room_no and bed_no columns to profiles
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS room_no text;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS bed_no text;
-- Check RLS on profiles and allow admins to update
CREATE POLICY "Admins can update all profiles."
  ON public.profiles FOR UPDATE
  USING (
    (SELECT role FROM public.profiles WHERE id = auth.uid()) = 'admin'
  );
-- Create a function to generate monthly rent invoices for all assigned students
CREATE OR REPLACE FUNCTION generate_monthly_rent()
RETURNS void AS $$
DECLARE
    next_month_text text;
    due_date_val date;
BEGIN
    -- Generates something like 'October 2026' for the current month
    next_month_text := to_char(CURRENT_DATE, 'FMMonth YYYY');
    
    -- The due date is the 5th of the month
    due_date_val := (date_trunc('month', CURRENT_DATE) + interval '4 days')::date;

    INSERT INTO public.rent_ledger (resident_id, month_year, amount_due, amount_paid, due_date, status)
    SELECT id, next_month_text, 8500, 0, due_date_val, 'pending'
    FROM public.profiles
    WHERE role = 'student' AND room_no IS NOT NULL;
END;
$$ LANGUAGE plpgsql;

-- If your Supabase instance has pg_cron enabled, you can schedule it like this:
-- CREATE EXTENSION IF NOT EXISTS pg_cron;
-- SELECT cron.schedule('generate-monthly-rent', '0 0 1 * *', $$
--     SELECT generate_monthly_rent();
-- $$);
-- Execute this in the Supabase SQL Editor to allow admins to delete users

CREATE OR REPLACE FUNCTION delete_user_by_id(target_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  -- Verify the calling user is an admin, warden, or staff
  IF NOT EXISTS (
    SELECT 1 FROM auth.users 
    WHERE id = auth.uid() 
    AND (
      raw_user_meta_data->>'role' = 'admin' OR 
      raw_user_meta_data->>'role' = 'warden' OR 
      raw_user_meta_data->>'role' = 'staff'
    )
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Only admins can delete users';
  END IF;

  -- Prevent deleting yourself just in case
  IF auth.uid() = target_user_id THEN
    RAISE EXCEPTION 'You cannot delete your own account';
  END IF;

  -- Delete the user from auth.users
  -- (This will cascade and automatically delete their public.profiles row if the foreign key has ON DELETE CASCADE)
  DELETE FROM auth.users WHERE id = target_user_id;
END;
$$;
-- Fix: Function Search Path Mutable for delete_user_by_id
ALTER FUNCTION public.delete_user_by_id(uuid) SET search_path = public;

-- Fix: Function Search Path Mutable for handle_new_user
ALTER FUNCTION public.handle_new_user() SET search_path = public;

-- Fix: Function Search Path Mutable for generate_monthly_rent
ALTER FUNCTION public.generate_monthly_rent() SET search_path = public;

-- Fix: Public Can Execute SECURITY DEFINER Function
-- Revoke execute from public (which includes anon and authenticated)
REVOKE EXECUTE ON FUNCTION public.delete_user_by_id(uuid) FROM public;
REVOKE EXECUTE ON FUNCTION public.delete_user_by_id(uuid) FROM anon;
REVOKE EXECUTE ON FUNCTION public.delete_user_by_id(uuid) FROM authenticated;

REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM public;
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM anon;
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM authenticated;

-- For delete_user_by_id, if Admins need to call it from the app, you MUST explicitly grant execute to authenticated role,
-- BUT inside the function you must check if the caller is an Admin. Since the function is already written,
-- we'll just grant execute to authenticated and ensure your function does auth.uid() checks.
GRANT EXECUTE ON FUNCTION public.delete_user_by_id(uuid) TO authenticated;

-- Fix: Public Bucket Allows Listing
-- For the avatars bucket, the current policy likely looks like: 
-- "Avatar images are publicly accessible" FOR SELECT USING (bucket_id = 'avatars');
-- To prevent LISTING all files but still allow SELECTing a specific file if the name is known,
-- you can restrict it, but Supabase standard practice for public buckets often triggers this warning.
-- A common fix is to just let it be, or restrict the select policy using (name = ...).
-- Drop the old insecure policy that uses user_metadata
DROP POLICY IF EXISTS "Admins can read all opt-ins" ON public.mess_opt_ins;

-- Create the new secure policy using the profiles table
CREATE POLICY "Admins can read all opt-ins"
    ON public.mess_opt_ins
    FOR SELECT
    USING (
        (SELECT role FROM public.profiles WHERE id = auth.uid()) = 'admin'
    );
-- Drop the broken policy
DROP POLICY IF EXISTS "Admins can read all opt-outs" ON public.mess_opt_outs;

-- Create the fixed policy using auth.jwt() instead of querying auth.users
CREATE POLICY "Admins can read all opt-outs" 
ON public.mess_opt_outs FOR SELECT 
TO authenticated 
USING (
  (auth.jwt() -> 'user_metadata' ->> 'role') IN ('admin', 'warden', 'staff')
);
-- Create the rent_ledger table
CREATE TABLE public.rent_ledger (
    id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
    resident_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
    month_year TEXT NOT NULL, -- e.g., 'November 2026'
    amount_due NUMERIC NOT NULL,
    amount_paid NUMERIC DEFAULT 0,
    due_date DATE NOT NULL,
    status TEXT DEFAULT 'pending', -- 'pending', 'partial', 'paid'
    created_at TIMESTAMPTZ DEFAULT timezone('utc', now())
);

-- Enable RLS
ALTER TABLE public.rent_ledger ENABLE ROW LEVEL SECURITY;

-- Policies
-- Residents can read their own rent ledger
CREATE POLICY "Residents can view their own rent ledger."
    ON public.rent_ledger FOR SELECT
    USING (resident_id = auth.uid());

-- Admins can do everything
CREATE POLICY "Admins have full access to rent_ledger."
    ON public.rent_ledger FOR ALL
    USING (
        (SELECT role FROM public.profiles WHERE id = auth.uid()) = 'admin'
    );
-- Sabari's Nest - Room & Bed Configuration Seed Script
-- Execute this in the Supabase SQL Editor

-- 1. Create tables
CREATE TABLE IF NOT EXISTS public.rooms (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  floor_number INTEGER NOT NULL,
  room_number TEXT NOT NULL UNIQUE,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE IF NOT EXISTS public.beds (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  room_id UUID REFERENCES public.rooms(id) ON DELETE CASCADE,
  bed_identifier TEXT NOT NULL, -- e.g., '1', '2', 'A', 'B'
  is_occupied BOOLEAN DEFAULT false,
  resident_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT timezone('utc'::text, now()) NOT NULL,
  UNIQUE(room_id, bed_identifier)
);

-- Enable Row Level Security
ALTER TABLE public.rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.beds ENABLE ROW LEVEL SECURITY;

-- Create policies to allow authenticated users to read room and bed data
CREATE POLICY "Enable read access for all authenticated users" ON public.rooms FOR SELECT TO authenticated USING (true);
CREATE POLICY "Enable read access for all authenticated users" ON public.beds FOR SELECT TO authenticated USING (true);

-- 2. Clear existing data (optional, remove if you want to keep existing rooms)
-- TRUNCATE public.beds CASCADE;
-- TRUNCATE public.rooms CASCADE;

-- 3. Insert 1st Floor Rooms
INSERT INTO public.rooms (floor_number, room_number) VALUES 
(1, 'F1'),
(1, 'F2'),
(1, 'F3'),
(1, 'F4'),
(1, 'F5');

-- Insert beds for 1st Floor
-- F1: 4 beds
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 4) AS bed_id WHERE room_number = 'F1';

-- F2: 4 beds
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 4) AS bed_id WHERE room_number = 'F2';

-- F3: 6 beds
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 6) AS bed_id WHERE room_number = 'F3';

-- F4: 5 beds
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 5) AS bed_id WHERE room_number = 'F4';

-- F5: 8 beds
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 8) AS bed_id WHERE room_number = 'F5';


-- 4. Insert 2nd Floor Rooms
INSERT INTO public.rooms (floor_number, room_number) VALUES 
(2, 'S1'),
(2, 'S2'),
(2, 'S3');

-- Insert beds for 2nd Floor
-- S1: 5 beds
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 5) AS bed_id WHERE room_number = 'S1';

-- S2: 6 beds
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 6) AS bed_id WHERE room_number = 'S2';

-- S3: 6 beds
INSERT INTO public.beds (room_id, bed_identifier)
SELECT id, bed_id::TEXT FROM public.rooms CROSS JOIN generate_series(1, 6) AS bed_id WHERE room_number = 'S3';
