BEGIN;

CREATE OR REPLACE FUNCTION public.start_historical_replay_job(
  p_actor_user_id uuid, p_mode text, p_backup_sha256 text,
  p_from date, p_through date
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE existing public.historical_replay_jobs%ROWTYPE;
  first_value date := coalesce(p_from, DATE '2026-06-01');
  cutoff_value date; baseline_value jsonb; scenario_value jsonb;
  rules_value jsonb; costs_value jsonb; catalogue_value jsonb;
  recipes_value jsonb; holidays_value jsonb;
  threshold_value numeric; timezone_value text;
  day_value date; expected_count integer; result_count integer;
  missing_seen boolean := false;
  new_job public.historical_replay_jobs%ROWTYPE;
BEGIN
  IF p_mode IS NULL OR p_mode NOT IN ('CONTINUE', 'FULL_RERUN') OR
     p_backup_sha256 IS NULL OR p_backup_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Mode and verified backup hash required.';
  END IF;
  IF (p_from IS NULL) <> (p_through IS NULL) OR
     (p_from IS NOT NULL AND (p_mode <> 'CONTINUE' OR
       p_from <= DATE '2026-06-01' OR p_through < p_from)) THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid bounded continue dates.';
  END IF;
  PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
    AND role = 'SYSTEM_ADMINISTRATOR' AND account_status = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Active administrator required.';
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('smart-bakery-historical-replay-job', 0));
  SELECT * INTO existing FROM public.historical_replay_jobs
    WHERE status = 'RUNNING' FOR UPDATE;
  IF FOUND THEN
    IF existing.mode <> p_mode OR existing.backup_sha256 <> p_backup_sha256 OR
       existing.first_date <> first_value OR
       (p_through IS NOT NULL AND existing.cutoff_date <> p_through) THEN
      RAISE EXCEPTION 'Resume the running job with its original mode and backup';
    END IF;
    IF p_from IS NOT NULL AND (
       EXISTS (SELECT 1 FROM public.daily_results WHERE result_date > existing.cutoff_date) OR
       EXISTS (SELECT 1 FROM public.daily_production WHERE production_date > existing.cutoff_date) OR
       EXISTS (SELECT 1 FROM public.inventory_log
         WHERE effective_date > existing.cutoff_date AND reason <> 'RESTOCK')) THEN
      RAISE EXCEPTION 'Later production or stock usage blocks bounded replay resume';
    END IF;
    RETURN jsonb_build_object('id', existing.id, 'runKey', existing.run_key,
      'firstDate', existing.first_date, 'cutoffDate', existing.cutoff_date,
      'resumed', true);
  END IF;
  SELECT (now() AT TIME ZONE timezone)::date - 1, timezone
    INTO cutoff_value,timezone_value
    FROM public.bakery_settings WHERE singleton_guard = true;
  IF cutoff_value IS NULL OR cutoff_value < DATE '2026-06-01' THEN
    RAISE EXCEPTION 'Bakery-local replay cutoff is unavailable';
  END IF;
  IF p_through IS NOT NULL THEN
    IF p_through > cutoff_value THEN
      RAISE EXCEPTION 'Replay range must end before the current bakery date';
    END IF;
    cutoff_value := p_through;
    -- A new bounded job appends work after the latest completed operations.
    -- An interrupted bounded job resumes through the existing-job branch.
    IF EXISTS (SELECT 1 FROM public.daily_results WHERE result_date >= p_from) OR
       EXISTS (SELECT 1 FROM public.daily_production WHERE production_date >= p_from) OR
       EXISTS (SELECT 1 FROM public.inventory_log
         WHERE effective_date >= p_from AND reason <> 'RESTOCK') OR
       EXISTS (SELECT 1 FROM public.daily_predictions WHERE target_date BETWEEN p_from AND p_through) OR
       EXISTS (SELECT 1 FROM public.production_decisions WHERE target_date BETWEEN p_from AND p_through) OR
       EXISTS (SELECT 1 FROM public.daily_sales_records WHERE sales_date BETWEEN p_from AND p_through) THEN
      RAISE EXCEPTION 'Bounded continue requires empty dates after completed operations and stock usage';
    END IF;
  END IF;
  IF p_mode = 'CONTINUE' THEN
    FOR day_value IN SELECT generate_series(first_value,
      cutoff_value,'1 day'::interval)::date LOOP
      SELECT count(*) INTO expected_count FROM public.bread_categories
        WHERE is_active AND historical_first_eligible_date <= day_value;
      IF expected_count = 0 THEN CONTINUE; END IF;
      SELECT count(*) INTO result_count FROM public.daily_results
        WHERE result_date = day_value;
      IF result_count > expected_count THEN
        RAISE EXCEPTION USING ERRCODE = 'P1006',
          MESSAGE = 'Historical date has more results than eligible categories.';
      ELSIF result_count < expected_count THEN
        missing_seen := true;
      ELSIF missing_seen THEN
        RAISE EXCEPTION USING ERRCODE = 'P1006',
          MESSAGE = 'A completed day follows a missing day; use full rerun.';
      END IF;
    END LOOP;
  END IF;
  SELECT jsonb_object_agg(bread_category_id::text,
    jsonb_build_object('baseDemand', base_demand, 'source', baseline_source))
    INTO baseline_value FROM public.simulation_baselines;
  SELECT jsonb_build_object('scenarioVersion', scenario_version,
    'weekdayFactors', weekday_factors, 'weatherFactors', weather_factors,
    'holidayFactor', holiday_factor, 'nonHolidayFactor', non_holiday_factor,
    'variationMaxPct', variation_max_pct) INTO scenario_value
    FROM public.simulation_scenarios WHERE singleton_guard = true;
  SELECT setting_value INTO rules_value FROM public.system_settings
    WHERE setting_key = 'prediction.context_rules';
  SELECT jsonb_object_agg(id::text, unit_cost) INTO costs_value
    FROM public.ingredients;
  SELECT jsonb_agg(jsonb_build_object('id', id,
    'active', is_active, 'firstEligible', historical_first_eligible_date)
    ORDER BY id) INTO catalogue_value FROM public.bread_categories;
  SELECT coalesce(jsonb_agg(jsonb_build_object('category',
    bread_category_id, 'ingredient', ingredient_id,
    'grams', grams_per_unit) ORDER BY bread_category_id,ingredient_id),
    '[]'::jsonb) INTO recipes_value FROM public.recipes;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'date',event_date)
    ORDER BY id),'[]'::jsonb) INTO holidays_value
    FROM public.calendar_events WHERE provider = 'MALAYSIA_HOLIDAY_API'
      AND state_code = 'KUL' AND is_current;
  SELECT (setting_value #>> '{}')::numeric INTO threshold_value
    FROM public.system_settings
    WHERE setting_key = 'prediction.low_confidence_threshold';
  IF baseline_value IS NULL OR scenario_value IS NULL OR rules_value IS NULL
     OR costs_value IS NULL OR catalogue_value IS NULL OR
     threshold_value IS NULL THEN
    RAISE EXCEPTION 'Replay configuration is incomplete';
  END IF;
  INSERT INTO public.historical_replay_jobs
    (run_key, mode, first_date, cutoff_date, baseline_snapshot, scenario_snapshot,
     prediction_rules_snapshot, ingredient_cost_snapshot,
     confidence_threshold_snapshot,catalogue_snapshot,recipe_snapshot,
     holiday_snapshot,bakery_timezone_snapshot,
     backup_sha256)
  VALUES ('canonical-historical-' || gen_random_uuid()::text, p_mode,
    first_value, cutoff_value, baseline_value, scenario_value, rules_value,
    costs_value,threshold_value,catalogue_value,recipes_value,
    holidays_value,timezone_value,p_backup_sha256)
  RETURNING * INTO new_job;
  RETURN jsonb_build_object('id', new_job.id, 'runKey', new_job.run_key,
    'firstDate', new_job.first_date, 'cutoffDate', new_job.cutoff_date,
    'resumed', false);
END;
$$;
REVOKE ALL ON FUNCTION public.start_historical_replay_job(uuid,text,text,date,date)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.start_historical_replay_job(uuid,text,text,date,date)
  TO service_role;

CREATE OR REPLACE FUNCTION public.start_historical_replay_job(
  p_actor_user_id uuid, p_mode text, p_backup_sha256 text
) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  SELECT public.start_historical_replay_job(
    p_actor_user_id, p_mode, p_backup_sha256, NULL::date, NULL::date);
$$;
REVOKE ALL ON FUNCTION public.start_historical_replay_job(uuid,text,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.start_historical_replay_job(uuid,text,text)
  TO service_role;

COMMIT;
