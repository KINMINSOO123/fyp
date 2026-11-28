BEGIN;

ALTER TABLE public.bread_categories ADD COLUMN photo_path text
  CHECK (photo_path IS NULL OR photo_path ~ '^categories/[0-9a-f-]{36}\.jpg$');

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('bread-category-images', 'bread-category-images', false, 61440, ARRAY['image/jpeg'])
ON CONFLICT (id) DO NOTHING;

-- Photo changes go through the administrator API, even if the project
-- already has more general Storage policies.
CREATE POLICY bread_category_photos_server_insert ON storage.objects AS RESTRICTIVE
  FOR INSERT TO anon, authenticated WITH CHECK (bucket_id <> 'bread-category-images');
CREATE POLICY bread_category_photos_server_update ON storage.objects AS RESTRICTIVE
  FOR UPDATE TO anon, authenticated USING (bucket_id <> 'bread-category-images')
  WITH CHECK (bucket_id <> 'bread-category-images');
CREATE POLICY bread_category_photos_server_delete ON storage.objects AS RESTRICTIVE
  FOR DELETE TO anon, authenticated USING (bucket_id <> 'bread-category-images');

CREATE FUNCTION public.save_bread_category_photo(
  p_actor_user_id uuid, p_action text, p_payload jsonb,
  p_request_id uuid, p_photo_path text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  saved jsonb;
  category_id uuid;
  previous_path text;
  repeated_create boolean := false;
BEGIN
  IF p_action = 'CREATE_CATEGORY' THEN
    PERFORM pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('bakery-category-create:' || p_request_id::text, 0));
    SELECT EXISTS (SELECT 1 FROM public.category_creation_requests
      WHERE request_id = p_request_id) INTO repeated_create;
    saved := public.create_category_with_simulation_base(
      p_actor_user_id, p_action, p_payload, p_request_id);
    IF repeated_create THEN
      RETURN saved || pg_catalog.jsonb_build_object('obsoletePhotoPath', p_photo_path);
    END IF;
  ELSIF p_action = 'UPDATE_CATEGORY' THEN
    saved := public.apply_inventory_admin_change_with_audit(
      p_actor_user_id, p_action, p_payload);
  ELSE
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid category photo action.';
  END IF;
  category_id := (saved->>'id')::uuid;
  SELECT photo_path INTO previous_path FROM public.bread_categories WHERE id = category_id;
  UPDATE public.bread_categories SET photo_path = p_photo_path WHERE id = category_id;
  RETURN saved || pg_catalog.jsonb_build_object('obsoletePhotoPath', previous_path);
END;
$$;

REVOKE ALL ON FUNCTION public.save_bread_category_photo(uuid,text,jsonb,uuid,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.save_bread_category_photo(uuid,text,jsonb,uuid,text)
  TO service_role;

COMMIT;
