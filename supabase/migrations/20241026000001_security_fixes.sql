-- Security Advisories Fixes

-- 1. Fix Mutable Search Path for auto_generate_rent_invoices
ALTER FUNCTION public.auto_generate_rent_invoices() SET search_path = public;

-- 2. Revoke execute on auto_generate_rent_invoices from anon and authenticated (it's a cron job)
REVOKE EXECUTE ON FUNCTION public.auto_generate_rent_invoices() FROM public, anon, authenticated;

-- 3. Fix Mutable Search Path for delete_user_by_id (even though it wasn't explicitly flagged for search path, it's a SECURITY DEFINER)
ALTER FUNCTION public.delete_user_by_id(uuid) SET search_path = public;

-- 4. For delete_user_by_id, we MUST keep it accessible to authenticated users so Admins can delete users.
-- We explicitly revoke from anon to be safe, but keep authenticated. The warning in Supabase for authenticated is expected 
-- for an RPC that Admins call, and can be safely ignored in the Supabase Dashboard.
REVOKE EXECUTE ON FUNCTION public.delete_user_by_id(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.delete_user_by_id(uuid) TO authenticated;

-- 5. Fix Public Bucket Allows Listing on avatars
-- We drop the overly broad public policy and restrict it to authenticated users.
DROP POLICY IF EXISTS "Avatar images are publicly accessible." ON storage.objects;

CREATE POLICY "Avatar images are accessible to authenticated users" 
ON storage.objects FOR SELECT 
TO authenticated 
USING ( bucket_id = 'avatars' );
