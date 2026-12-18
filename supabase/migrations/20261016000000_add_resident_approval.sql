-- ============================================================================
-- Migration: Add Resident One-Time Admin Approval
-- Description:
--   1. Adds is_approved column to public.profiles (defaults to false for new signups)
--   2. Grandfathers all existing resident accounts as approved
--   3. Updates handle_new_user() trigger to explicitly set is_approved = false
--   4. Creates partial index for rapid lookup of pending resident approvals
-- ============================================================================

-- 1. Add is_approved column if not exists
ALTER TABLE public.profiles
ADD COLUMN IF NOT EXISTS is_approved BOOLEAN;

-- 2. Grandfather all existing profiles so existing active residents are not locked out
--    (backfill must run before SET NOT NULL)
UPDATE public.profiles
SET is_approved = true
WHERE is_approved IS NULL;

-- 3. Ensure default is false and non-nullable for all subsequent inserts
ALTER TABLE public.profiles
ALTER COLUMN is_approved SET DEFAULT false,
ALTER COLUMN is_approved SET NOT NULL;

-- 4. Index for quick fetching of pending approvals
CREATE INDEX IF NOT EXISTS idx_profiles_pending_approvals
ON public.profiles (is_approved)
WHERE is_approved = false;

-- 5. Update handle_new_user() trigger function
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.profiles (
    id,
    name,
    phone,
    role,
    institution,
    guardian_name,
    guardian_phone,
    is_approved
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
