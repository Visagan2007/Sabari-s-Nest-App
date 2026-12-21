-- Migration: Allow owner-scoped *_avatar_thumb.png alongside *_avatar.png in avatars bucket
-- Timestamp: 2026-12-20

BEGIN;

DROP POLICY IF EXISTS avatars_read_own ON storage.objects;
CREATE POLICY avatars_read_own ON storage.objects FOR SELECT TO authenticated
  USING (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  );

DROP POLICY IF EXISTS avatars_insert_own ON storage.objects;
CREATE POLICY avatars_insert_own ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  );

DROP POLICY IF EXISTS avatars_update_own ON storage.objects;
CREATE POLICY avatars_update_own ON storage.objects FOR UPDATE TO authenticated
  USING (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  );

DROP POLICY IF EXISTS avatars_delete_own ON storage.objects;
CREATE POLICY avatars_delete_own ON storage.objects FOR DELETE TO authenticated
  USING (
    bucket_id = 'avatars'
    AND name IN (
      (SELECT auth.uid())::text || '_avatar.png',
      (SELECT auth.uid())::text || '_avatar_thumb.png'
    )
  );

COMMIT;
