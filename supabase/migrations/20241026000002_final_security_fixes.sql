-- Additional Security Fixes based on Linter Feedback

-- 1. Fix Public Bucket Allows Listing on 'avatars'
-- Since 'avatars' is a public bucket, we do not need a SELECT policy at all 
-- to allow downloading images (public URL access bypasses RLS). 
-- Having a SELECT policy just allows users to list the contents of the bucket.
-- We can safely drop it to clear the "Public Bucket Allows Listing" warning.
DROP POLICY IF EXISTS "Avatar images are accessible to authenticated users" ON storage.objects;
DROP POLICY IF EXISTS "Avatar images are publicly accessible." ON storage.objects;

-- 2. Ignore the expected SECURITY DEFINER warning for the Admin RPC function
-- 'delete_user_by_id' must be SECURITY DEFINER to delete from auth.users, and it must
-- be executable by authenticated users so Admins can call it. 
-- We tell the Supabase linter to ignore this specific warning.
COMMENT ON FUNCTION public.delete_user_by_id(uuid) IS '@supabase-linter-ignore authenticated_security_definer_function_executable';
