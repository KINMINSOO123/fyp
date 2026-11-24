BEGIN;

-- Keep existing baselines. A newly created category receives one recorded
-- random demonstration baseline in the same transaction as its category.
DO $$
DECLARE item record; source_checks integer;
BEGIN
  SELECT count(*) INTO source_checks FROM pg_catalog.pg_constraint
  WHERE conrelid = 'public.simulation_baselines'::regclass
    AND contype = 'c'
    AND pg_catalog.pg_get_constraintdef(oid) LIKE '%baseline_source%';
  IF source_checks <> 2 THEN
    RAISE EXCEPTION 'Expected the two original baseline source constraints; found %',
      source_checks;
  END IF;
  FOR item IN
    SELECT conname FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.simulation_baselines'::regclass
      AND contype = 'c'
      AND pg_catalog.pg_get_constraintdef(oid) LIKE '%baseline_source%'
  LOOP
    EXECUTE pg_catalog.format('ALTER TABLE public.simulation_baselines DROP CONSTRAINT %I', item.conname);
  END LOOP;
END $$;
ALTER TABLE public.simulation_baselines
  ADD CONSTRAINT simulation_baseline_source_check CHECK (
    baseline_source IN ('MANUAL', 'IMPORTED_HISTORICAL_AVERAGE', 'RANDOM_INITIALIZATION')
  ),
  ADD CONSTRAINT simulation_baseline_source_metadata_check CHECK (
    (baseline_source IN ('MANUAL', 'RANDOM_INITIALIZATION')
      AND imported_sample_count IS NULL AND imported_first_date IS NULL
      AND imported_last_date IS NULL AND imported_fingerprint IS NULL)
    OR (baseline_source = 'IMPORTED_HISTORICAL_AVERAGE'
      AND imported_sample_count IS NOT NULL AND imported_sample_count > 0
      AND imported_first_date IS NOT NULL AND imported_last_date IS NOT NULL
      AND imported_first_date <= imported_last_date
      AND imported_fingerprint IS NOT NULL
      AND imported_fingerprint ~ '^[0-9a-f]{32}$')
  );

CREATE TABLE public.category_creation_requests (
  request_id uuid PRIMARY KEY,
  actor_user_id uuid NOT NULL REFERENCES public.user_profiles(user_id),
  payload_hash text NOT NULL,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.category_creation_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.category_creation_requests FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.create_category_with_simulation_base(
  p_actor_user_id uuid, p_action text, p_payload jsonb,
  p_request_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE result_value jsonb; category_id uuid;
  prior public.category_creation_requests%ROWTYPE;
  payload_digest text;
BEGIN
  IF p_action IS DISTINCT FROM 'CREATE_CATEGORY' THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Create action required.';
  END IF;
  PERFORM 1 FROM public.user_profiles
    WHERE user_id = p_actor_user_id AND role = 'SYSTEM_ADMINISTRATOR'
      AND account_status = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '42501',
      MESSAGE = 'Active administrator required.';
  END IF;
  IF p_request_id IS NOT NULL THEN
    PERFORM pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('bakery-category-create:' || p_request_id::text, 0));
    payload_digest := pg_catalog.md5(p_payload::text);
    SELECT * INTO prior FROM public.category_creation_requests
      WHERE request_id = p_request_id FOR UPDATE;
    IF FOUND THEN
      IF prior.actor_user_id IS DISTINCT FROM p_actor_user_id OR
         prior.payload_hash IS DISTINCT FROM payload_digest THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
          MESSAGE = 'Creation request ID was reused with different details.';
      END IF;
      RETURN prior.result;
    END IF;
  END IF;
  result_value := public.apply_inventory_admin_change_with_audit(
    p_actor_user_id, p_action, p_payload);
  category_id := (result_value->>'id')::uuid;
  INSERT INTO public.simulation_baselines
    (bread_category_id, base_demand, baseline_source, configured_by)
  VALUES (category_id, pg_catalog.floor(pg_catalog.random() * 61)::integer + 20,
    'RANDOM_INITIALIZATION', p_actor_user_id);
  IF p_request_id IS NOT NULL THEN
    INSERT INTO public.category_creation_requests
      (request_id, actor_user_id, payload_hash, result)
    VALUES (p_request_id, p_actor_user_id, payload_digest, result_value);
  END IF;
  RETURN result_value;
END;
$$;
REVOKE ALL ON FUNCTION public.create_category_with_simulation_base(uuid,text,jsonb,uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_category_with_simulation_base(uuid,text,jsonb,uuid)
  TO service_role;

CREATE FUNCTION public.create_reviewed_ai_bread_with_simulation_base(
  p_actor_user_id uuid, p_request_id uuid, p_payload jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE result_value jsonb; category_id uuid;
BEGIN
  result_value := public.create_reviewed_ai_bread_with_audit(
    p_actor_user_id, p_request_id, p_payload);
  category_id := (result_value->>'categoryId')::uuid;
  -- A repeated request keeps its original category and original baseline.
  INSERT INTO public.simulation_baselines
    (bread_category_id, base_demand, baseline_source, configured_by)
  VALUES (category_id, pg_catalog.floor(pg_catalog.random() * 61)::integer + 20,
    'RANDOM_INITIALIZATION', p_actor_user_id)
  ON CONFLICT (bread_category_id) DO NOTHING;
  RETURN result_value;
END;
$$;
REVOKE ALL ON FUNCTION public.create_reviewed_ai_bread_with_simulation_base(uuid,uuid,jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_reviewed_ai_bread_with_simulation_base(uuid,uuid,jsonb)
  TO service_role;

-- The only intentionally replaced prediction setting is the no-history
-- fallback. Other factors, fallback options and simulation baselines remain.
UPDATE public.system_settings AS setting SET
  setting_value = pg_catalog.jsonb_set(setting.setting_value,
    '{baseQuantities}', COALESCE((
      SELECT pg_catalog.jsonb_object_agg(category.id::text, 20)
      FROM public.bread_categories AS category
    ), '{}'::jsonb), true),
  updated_at = now()
WHERE setting.setting_key = 'prediction.context_rules';

DO $$ BEGIN
  IF (SELECT count(*) FROM public.system_settings
      WHERE setting_key = 'prediction.context_rules') <> 1 OR
     EXISTS (SELECT 1 FROM public.bread_categories AS category
       WHERE (SELECT setting_value->'baseQuantities'->>category.id::text
              FROM public.system_settings
              WHERE setting_key = 'prediction.context_rules') IS DISTINCT FROM '20') THEN
    RAISE EXCEPTION 'Uniform cold-start fallback update was incomplete';
  END IF;
END $$;

COMMIT;
