BEGIN;

CREATE FUNCTION public.rotate_fcm_token(
  p_user_id uuid, p_previous_id uuid, p_token text, p_device_info text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  registration_id uuid;
BEGIN
  PERFORM 1 FROM public.user_profiles WHERE user_id = p_user_id
    AND account_status = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'An active account is required.';
  END IF;
  PERFORM 1 FROM public.fcm_tokens WHERE id = p_previous_id
    AND user_id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'Device registration not found.';
  END IF;

  INSERT INTO public.fcm_tokens AS registration (user_id, token, device_info, is_active)
    VALUES (p_user_id, p_token, p_device_info, true)
  ON CONFLICT (token) DO UPDATE
    SET is_active = true, device_info = EXCLUDED.device_info
    WHERE registration.user_id = p_user_id
  RETURNING id INTO registration_id;
  IF registration_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Device token belongs to another account.';
  END IF;
  IF registration_id <> p_previous_id THEN
    UPDATE public.fcm_tokens SET is_active = false
      WHERE id = p_previous_id AND user_id = p_user_id;
  END IF;
  RETURN registration_id;
END;
$$;

REVOKE ALL ON FUNCTION public.rotate_fcm_token(uuid, uuid, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rotate_fcm_token(uuid, uuid, text, text) TO service_role;

COMMIT;
