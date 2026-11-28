BEGIN;

ALTER TABLE public.user_profiles ADD COLUMN photo_path text
  CHECK (photo_path IS NULL OR photo_path ~ (
    '^profiles/' || user_id::text || '/[0-9a-f-]{36}\.jpg$'
  ));

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('profile-photos', 'profile-photos', false, 61440, ARRAY['image/jpeg'])
ON CONFLICT (id) DO UPDATE SET public = false,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

CREATE POLICY profile_photos_server_read ON storage.objects AS RESTRICTIVE
  FOR SELECT TO anon, authenticated USING (bucket_id <> 'profile-photos');
CREATE POLICY profile_photos_server_insert ON storage.objects AS RESTRICTIVE
  FOR INSERT TO anon, authenticated WITH CHECK (bucket_id <> 'profile-photos');
CREATE POLICY profile_photos_server_update ON storage.objects AS RESTRICTIVE
  FOR UPDATE TO anon, authenticated USING (bucket_id <> 'profile-photos')
  WITH CHECK (bucket_id <> 'profile-photos');
CREATE POLICY profile_photos_server_delete ON storage.objects AS RESTRICTIVE
  FOR DELETE TO anon, authenticated USING (bucket_id <> 'profile-photos');

COMMIT;
