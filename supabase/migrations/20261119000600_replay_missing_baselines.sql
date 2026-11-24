BEGIN;

DO $$
DECLARE
  category_row record;
  administrator_id uuid;
  existing_count integer;
BEGIN
  SELECT user_id INTO administrator_id
  FROM public.user_profiles
  WHERE role = 'SYSTEM_ADMINISTRATOR' AND account_status = 'ACTIVE'
  ORDER BY user_id LIMIT 1;
  IF administrator_id IS NULL THEN
    RAISE EXCEPTION 'An active system administrator is required';
  END IF;

  SELECT count(*) INTO existing_count
  FROM public.bread_categories
  WHERE name IN ('Jerry Peanut Butter Bun', 'Mango Paste Croissant');
  IF existing_count <> 2 THEN
    RAISE EXCEPTION 'Both named bread categories must exist exactly once';
  END IF;

  FOR category_row IN
    SELECT id, name, historical_first_eligible_date
    FROM public.bread_categories
    WHERE name IN ('Jerry Peanut Butter Bun', 'Mango Paste Croissant')
    ORDER BY name FOR SHARE
  LOOP
    IF category_row.historical_first_eligible_date IS DISTINCT FROM DATE '2026-11-19' THEN
      RAISE EXCEPTION 'Incorrect historical eligibility date for %: %',
        category_row.name, category_row.historical_first_eligible_date;
    END IF;

    INSERT INTO public.simulation_baselines
      (bread_category_id, base_demand, baseline_source, configured_by)
    VALUES
      (category_row.id, 20 + floor(random() * 61)::integer,
       'MANUAL', administrator_id)
    ON CONFLICT (bread_category_id) DO NOTHING;
  END LOOP;
END;
$$;

COMMIT;
