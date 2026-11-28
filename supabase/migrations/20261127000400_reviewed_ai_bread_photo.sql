BEGIN;

CREATE FUNCTION public.create_reviewed_ai_bread_with_photo(
  p_actor_user_id uuid, p_request_id uuid, p_payload jsonb, p_photo_path text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  result_value jsonb;
  repeated boolean;
BEGIN
  PERFORM 1 FROM public.user_profiles
    WHERE user_id = p_actor_user_id AND role = 'SYSTEM_ADMINISTRATOR'
      AND account_status = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Active administrator required.';
  END IF;
  IF p_photo_path IS NULL OR p_photo_path !~ '^categories/[0-9a-f-]{36}\.jpg$'
     OR coalesce(p_payload->>'photoSha256', '') !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid reviewed bread photo.';
  END IF;

  -- Share the original creation lock so the retry check and first photo
  -- attachment are serialized with both the photo and text-only save paths.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('smart-bakery-inventory-master', 0));
  SELECT EXISTS (SELECT 1 FROM public.reviewed_ai_bread_requests
    WHERE request_id = p_request_id) INTO repeated;
  result_value := public.create_reviewed_ai_bread_with_simulation_base(
    p_actor_user_id, p_request_id, p_payload);
  IF NOT repeated THEN
    UPDATE public.bread_categories SET photo_path = p_photo_path
      WHERE id = (result_value->>'categoryId')::uuid;
  END IF;
  RETURN result_value || pg_catalog.jsonb_build_object('reusedRequest', repeated);
END;
$$;

REVOKE ALL ON FUNCTION public.create_reviewed_ai_bread_with_photo(uuid, uuid, jsonb, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_reviewed_ai_bread_with_photo(uuid, uuid, jsonb, text)
  TO service_role;

COMMIT;
