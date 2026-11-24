BEGIN;

-- Minimal internal checkpoint. Completed days remain identified by canonical
-- results and sales; this table stores only an invocation's fixed boundary
-- and configuration snapshots for safe resume.
CREATE TABLE public.historical_replay_jobs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  run_key text NOT NULL UNIQUE,
  mode text NOT NULL CHECK (mode IN ('CONTINUE', 'FULL_RERUN')),
  first_date date NOT NULL DEFAULT DATE '2026-06-01',
  cutoff_date date NOT NULL CHECK (cutoff_date >= first_date),
  status text NOT NULL DEFAULT 'RUNNING'
    CHECK (status IN ('RUNNING', 'COMPLETED')),
  baseline_snapshot jsonb NOT NULL,
  scenario_snapshot jsonb NOT NULL,
  prediction_rules_snapshot jsonb NOT NULL,
  confidence_threshold_snapshot numeric NOT NULL,
  catalogue_snapshot jsonb NOT NULL,
  recipe_snapshot jsonb NOT NULL,
  holiday_snapshot jsonb NOT NULL,
  bakery_timezone_snapshot text NOT NULL,
  ingredient_cost_snapshot jsonb NOT NULL,
  backup_sha256 text CHECK (backup_sha256 ~ '^[0-9a-f]{64}$'),
  reset_completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  CHECK (mode = 'CONTINUE' OR backup_sha256 IS NOT NULL)
);
CREATE UNIQUE INDEX historical_replay_backup_once
  ON public.historical_replay_jobs(backup_sha256);
CREATE UNIQUE INDEX historical_replay_one_running_job
  ON public.historical_replay_jobs(status) WHERE status = 'RUNNING';
ALTER TABLE public.historical_replay_jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.historical_replay_jobs FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.historical_replay_jobs TO service_role;

CREATE OR REPLACE FUNCTION public.start_historical_replay_job(
  p_actor_user_id uuid, p_mode text, p_backup_sha256 text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE existing public.historical_replay_jobs%ROWTYPE;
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
    IF existing.mode <> p_mode OR existing.backup_sha256 <> p_backup_sha256 THEN
      RAISE EXCEPTION 'Resume the running job with its original mode and backup';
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
  IF p_mode = 'CONTINUE' THEN
    FOR day_value IN SELECT generate_series(DATE '2026-06-01',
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
    (run_key, mode, cutoff_date, baseline_snapshot, scenario_snapshot,
     prediction_rules_snapshot, ingredient_cost_snapshot,
     confidence_threshold_snapshot,catalogue_snapshot,recipe_snapshot,
     holiday_snapshot,bakery_timezone_snapshot,
     backup_sha256)
  VALUES ('canonical-historical-' || gen_random_uuid()::text, p_mode,
    cutoff_value, baseline_value, scenario_value, rules_value,
    costs_value,threshold_value,catalogue_value,recipes_value,
    holidays_value,timezone_value,p_backup_sha256)
  RETURNING * INTO new_job;
  RETURN jsonb_build_object('id', new_job.id, 'runKey', new_job.run_key,
    'firstDate', new_job.first_date, 'cutoffDate', new_job.cutoff_date,
    'resumed', false);
END;
$$;
REVOKE ALL ON FUNCTION public.start_historical_replay_job(uuid,text,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.start_historical_replay_job(uuid,text,text)
  TO service_role;

-- Historical-only atomic POS transaction; normal operations stay unchanged.
CREATE OR REPLACE FUNCTION public.complete_historical_pos_day(
    p_actor_user_id uuid,
    p_date date,
    p_weather_condition text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
    bakery_day date;
    bakery_open time;
    bakery_close time;
    operation_id_value uuid := pg_catalog.gen_random_uuid();
    category_row record;
    ingredient_row record;
    recipe_row record;
    batch_row record;
    prediction_id_value uuid;
    decision_id_value uuid;
    production_id_value uuid;
    result_id_value uuid;
    inventory_id_value uuid;
    predicted_value integer;
    baseline_row public.simulation_baselines%ROWTYPE;
    scenario_row public.simulation_scenarios%ROWTYPE;
    holiday_coverage public.kl_holiday_syncs%ROWTYPE;
    weekday_key text;
    weekday_factor_value numeric;
    holiday_factor_value numeric;
    weather_factor_value numeric;
    holiday_event_ids jsonb;
    holiday_value boolean;
    seed_text text;
    variation_basis_points integer;
    variation_max_basis_points integer;
    variation_factor numeric;
    scenario_snapshot_value jsonb;
    selected_value integer;
    recommended_value integer;
    decision_reason_value text;
    ingredient_available numeric;
    needed_grams numeric;
    take_grams numeric;
    batch_cost numeric;
    category_cost numeric;
    morning_weight integer;
    afternoon_weight integer;
    demand_value integer;
    sold_value integer;
    lost_value integer;
    morning_value integer;
    afternoon_value integer;
    evening_value integer;
    category_count integer := 0;
    result_items jsonb;
BEGIN
    IF p_date IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'A simulation date is required.';
    END IF;
    PERFORM 1 FROM public.user_profiles AS actor
    WHERE actor.user_id = p_actor_user_id
      AND actor.role = 'BAKERY_MANAGER'
      AND actor.account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active Bakery Manager is required.';
    END IF;

    -- Same lock order as confirmation and catalogue/batch administration.
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-inventory-master', 0));
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-production:' || p_date::text, 0));
    -- Recheck identity after waiting for locks; an administrator may have
    -- disabled the account while the request was queued.
    PERFORM 1 FROM public.user_profiles AS actor
    WHERE actor.user_id = p_actor_user_id
      AND actor.role = 'BAKERY_MANAGER'
      AND actor.account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active Bakery Manager is required.';
    END IF;

    SELECT settings.opens_at, settings.closes_at,
           (now() AT TIME ZONE settings.timezone)::date
      INTO bakery_open, bakery_close, bakery_day
    FROM public.bakery_settings AS settings
    WHERE settings.singleton_guard = true FOR SHARE;
    IF NOT FOUND OR bakery_open >= bakery_close THEN
        RAISE EXCEPTION USING ERRCODE = 'P1004',
            MESSAGE = 'Bakery hours or timezone are unavailable.';
    END IF;
    IF p_date > bakery_day THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Official simulation cannot run for a future date.';
    END IF;

    PERFORM 1 FROM public.bread_categories AS category
      WHERE category.is_active AND category.historical_first_eligible_date <= p_date ORDER BY category.id FOR SHARE;
    PERFORM 1 FROM public.ingredients AS ingredient
      ORDER BY ingredient.id FOR SHARE;
    PERFORM 1 FROM public.recipes AS recipe
      ORDER BY recipe.bread_category_id, recipe.ingredient_id FOR SHARE;
    PERFORM 1 FROM public.inventory AS snapshot
      ORDER BY snapshot.ingredient_id FOR UPDATE;
    PERFORM 1 FROM public.inventory_batches AS batch
      WHERE batch.status = 'ACTIVE' AND batch.received_date <= p_date
        AND batch.expiry_date >= p_date AND batch.remaining_quantity_grams > 0
      ORDER BY batch.ingredient_id, batch.expiry_date,
               batch.received_date, batch.id FOR UPDATE;
    PERFORM 1 FROM public.daily_predictions AS prediction
      WHERE prediction.target_date = p_date ORDER BY prediction.id FOR SHARE;
    PERFORM 1 FROM public.production_decisions AS decision
      WHERE decision.target_date = p_date ORDER BY decision.id FOR UPDATE;

    IF EXISTS (SELECT 1 FROM public.daily_production
               WHERE production_date = p_date)
       OR EXISTS (SELECT 1 FROM public.daily_results
                  WHERE result_date = p_date) THEN
        RAISE EXCEPTION USING ERRCODE = 'P1001',
            MESSAGE = 'This date already has completed production or results.';
    END IF;
    SELECT count(*) INTO category_count FROM public.bread_categories
    WHERE is_active = true AND historical_first_eligible_date <= p_date;
    IF category_count = 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P1004',
            MESSAGE = 'There are no active bread categories.';
    END IF;
    IF p_weather_condition IS NULL OR p_weather_condition NOT IN
        ('NEUTRAL', 'CLEAR', 'CLOUDY', 'RAIN', 'STORM', 'OTHER') THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Select a supported simulation weather scenario.';
    END IF;
    SELECT * INTO scenario_row FROM public.simulation_scenarios
      WHERE singleton_guard = true FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P1005',
            MESSAGE = 'Simulation scenario settings are missing.';
    END IF;
    PERFORM 1 FROM public.simulation_baselines AS baseline
      JOIN public.bread_categories AS category
        ON category.id = baseline.bread_category_id
      WHERE category.is_active AND category.historical_first_eligible_date <= p_date ORDER BY baseline.bread_category_id FOR SHARE OF baseline;
    IF (SELECT count(*) FROM public.simulation_baselines AS baseline
        JOIN public.bread_categories AS category
          ON category.id = baseline.bread_category_id
        WHERE category.is_active AND category.historical_first_eligible_date <= p_date) <> category_count THEN
        RAISE EXCEPTION USING ERRCODE = 'P1005',
            MESSAGE = 'Configure a simulation base demand for every active category.';
    END IF;
    SELECT * INTO holiday_coverage FROM public.kl_holiday_syncs
      WHERE holiday_year = EXTRACT(YEAR FROM p_date)::integer
        AND state_code = 'KUL' AND refresh_after > now() FOR SHARE;
    IF NOT FOUND OR (SELECT count(*) FROM public.calendar_events
        WHERE provider = 'MALAYSIA_HOLIDAY_API' AND state_code = 'KUL'
          AND is_current AND EXTRACT(YEAR FROM event_date)::integer =
            EXTRACT(YEAR FROM p_date)::integer) <>
          holiday_coverage.published_event_count THEN
        RAISE EXCEPTION USING ERRCODE = 'P1005',
            MESSAGE = 'Refresh complete KL public-holiday coverage before simulation.';
    END IF;
    SELECT COALESCE(jsonb_agg(id ORDER BY id), '[]'::jsonb)
      INTO holiday_event_ids FROM public.calendar_events
      WHERE provider = 'MALAYSIA_HOLIDAY_API' AND state_code = 'KUL'
        AND is_current AND event_date = p_date;
    holiday_value := jsonb_array_length(holiday_event_ids) > 0;
    weekday_key := CASE EXTRACT(ISODOW FROM p_date)::integer
      WHEN 1 THEN 'MONDAY' WHEN 2 THEN 'TUESDAY'
      WHEN 3 THEN 'WEDNESDAY' WHEN 4 THEN 'THURSDAY'
      WHEN 5 THEN 'FRIDAY' WHEN 6 THEN 'SATURDAY'
      ELSE 'SUNDAY' END;
    weekday_factor_value := (scenario_row.weekday_factors->>weekday_key)::numeric;
    weather_factor_value :=
      (scenario_row.weather_factors->>p_weather_condition)::numeric;
    holiday_factor_value := CASE WHEN holiday_value THEN
      scenario_row.holiday_factor ELSE scenario_row.non_holiday_factor END;
    IF weekday_factor_value IS NULL OR weather_factor_value IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P1005',
            MESSAGE = 'Simulation scenario factors are incomplete.';
    END IF;
    variation_max_basis_points :=
      pg_catalog.round(scenario_row.variation_max_pct * 100)::integer;
    IF EXISTS (
        SELECT 1 FROM public.production_decisions AS decision
        JOIN public.bread_categories AS category
          ON category.id = decision.bread_category_id
        WHERE decision.target_date = p_date AND (NOT category.is_active OR category.historical_first_eligible_date > p_date)
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P1002',
            MESSAGE = 'An inactive category has an outstanding decision.';
    END IF;

    -- Check complete prediction/confirmation/recipe coverage before changing
    -- any inventory. All active categories form one all-or-nothing operation.
    FOR category_row IN
        SELECT id, name FROM public.bread_categories
        WHERE is_active AND historical_first_eligible_date <= p_date ORDER BY display_order, id
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM public.daily_predictions AS prediction
            JOIN public.production_decisions AS decision
              ON decision.prediction_id = prediction.id
             AND decision.target_date = prediction.target_date
             AND decision.bread_category_id = prediction.bread_category_id
            WHERE prediction.target_date = p_date
              AND prediction.bread_category_id = category_row.id
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P1002',
                MESSAGE = 'Stored prediction and manager confirmation required for '
                    || category_row.name || '.';
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM public.recipes AS recipe
            WHERE recipe.bread_category_id = category_row.id
        ) OR EXISTS (
            SELECT 1 FROM public.recipes AS recipe
            JOIN public.ingredients AS ingredient
              ON ingredient.id = recipe.ingredient_id
            WHERE recipe.bread_category_id = category_row.id
              AND NOT ingredient.is_active
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P1004',
                MESSAGE = 'An active category has no valid active recipe.';
        END IF;
    END LOOP;

    -- Shared-ingredient requirement covers every unprocessed confirmation,
    -- including manager overrides. The batch filter is the production-date
    -- validity rule; the inventory snapshot may include expired stock.
    FOR ingredient_row IN
        SELECT recipe.ingredient_id,
               sum(recipe.grams_per_unit * decision.final_selected_qty) AS required
        FROM public.production_decisions AS decision
        JOIN public.recipes AS recipe
          ON recipe.bread_category_id = decision.bread_category_id
        WHERE decision.target_date = p_date
        GROUP BY recipe.ingredient_id ORDER BY recipe.ingredient_id
    LOOP
        SELECT COALESCE(sum(batch.remaining_quantity_grams), 0)
          INTO ingredient_available
        FROM public.inventory_batches AS batch
        WHERE batch.ingredient_id = ingredient_row.ingredient_id
          AND batch.status = 'ACTIVE'
          AND batch.received_date <= p_date AND batch.expiry_date >= p_date
          AND batch.remaining_quantity_grams > 0;
        IF ingredient_row.required > ingredient_available THEN
            RAISE EXCEPTION USING ERRCODE = 'P1003',
                MESSAGE = 'Confirmed production exceeds valid shared ingredient stock.';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.inventory
                       WHERE ingredient_id = ingredient_row.ingredient_id) THEN
            RAISE EXCEPTION USING ERRCODE = 'P1004',
                MESSAGE = 'An ingredient inventory snapshot is missing.';
        END IF;
    END LOOP;

    FOR category_row IN
        SELECT id, name, selling_price FROM public.bread_categories
        WHERE is_active AND historical_first_eligible_date <= p_date ORDER BY display_order, id
    LOOP
        SELECT prediction.id, prediction.predicted_units_sold,
               decision.id, decision.final_selected_qty,
               decision.recommended_production, decision.decision_reason
          INTO prediction_id_value, predicted_value, decision_id_value,
               selected_value, recommended_value, decision_reason_value
        FROM public.daily_predictions AS prediction
        JOIN public.production_decisions AS decision
          ON decision.prediction_id = prediction.id
        WHERE prediction.target_date = p_date
          AND prediction.bread_category_id = category_row.id;

        SELECT * INTO baseline_row FROM public.simulation_baselines
          WHERE bread_category_id = category_row.id;
        IF NOT FOUND THEN
            RAISE EXCEPTION USING ERRCODE = 'P1005',
                MESSAGE = 'Simulation base demand is missing for '
                    || category_row.name || '.';
        END IF;
        seed_text := pg_catalog.md5(p_date::text || ':' ||
          category_row.id::text || ':scenario:' ||
          scenario_row.scenario_version::text);
        variation_basis_points := (
          pg_catalog.abs(pg_catalog.hashtext(seed_text)::bigint) %
            (2 * variation_max_basis_points + 1)
          - variation_max_basis_points)::integer;
        variation_factor := 1 + variation_basis_points::numeric / 10000;
        demand_value := pg_catalog.round(baseline_row.base_demand *
          weekday_factor_value * holiday_factor_value *
          weather_factor_value * variation_factor)::integer;
        scenario_snapshot_value := pg_catalog.jsonb_build_object(
          'method', 'INDEPENDENT_BASELINE_V2',
          'baseline', pg_catalog.jsonb_build_object(
            'value', baseline_row.base_demand,
            'source', baseline_row.baseline_source,
            'configuredAt', baseline_row.configured_at,
            'importedSampleCount', baseline_row.imported_sample_count,
            'importedFirstDate', baseline_row.imported_first_date,
            'importedLastDate', baseline_row.imported_last_date,
            'importedFingerprint', baseline_row.imported_fingerprint),
          'scenarioVersion', scenario_row.scenario_version,
          'weekday', weekday_key,
          'weekdayFactor', weekday_factor_value,
          'holiday', holiday_value,
          'holidayFactor', holiday_factor_value,
          'holidayCoverageSyncedAt', holiday_coverage.last_successful_at,
          'holidayEventIds', holiday_event_ids,
          'weatherCondition', p_weather_condition,
          'weatherFactor', weather_factor_value,
          'variationMaxPct', scenario_row.variation_max_pct,
          'variationPct', variation_basis_points::numeric / 100,
          'seed', seed_text,
          'generatedDemand', demand_value);

        category_cost := 0;
        FOR recipe_row IN
            SELECT ingredient_id, grams_per_unit FROM public.recipes
            WHERE bread_category_id = category_row.id ORDER BY ingredient_id
        LOOP
            needed_grams := recipe_row.grams_per_unit * selected_value;
            IF needed_grams = 0 THEN CONTINUE; END IF;
            SELECT id INTO inventory_id_value FROM public.inventory
            WHERE ingredient_id = recipe_row.ingredient_id;
            FOR batch_row IN
                SELECT id, remaining_quantity_grams, unit_cost
                FROM public.inventory_batches
                WHERE ingredient_id = recipe_row.ingredient_id
                  AND status = 'ACTIVE' AND received_date <= p_date
                  AND expiry_date >= p_date AND remaining_quantity_grams > 0
                ORDER BY expiry_date, received_date, id FOR UPDATE
            LOOP
                EXIT WHEN needed_grams = 0;
                take_grams := LEAST(needed_grams, batch_row.remaining_quantity_grams);
                batch_cost := take_grams / 1000 * batch_row.unit_cost;
                UPDATE public.inventory_batches SET
                    remaining_quantity_grams = remaining_quantity_grams - take_grams,
                    status = CASE WHEN remaining_quantity_grams = take_grams
                                  THEN 'DEPLETED' ELSE 'ACTIVE' END
                WHERE id = batch_row.id;
                UPDATE public.inventory SET
                    quantity_grams = quantity_grams - take_grams,
                    updated_by = p_actor_user_id
                WHERE id = inventory_id_value AND quantity_grams >= take_grams;
                IF NOT FOUND THEN
                    RAISE EXCEPTION USING ERRCODE = 'P1004',
                        MESSAGE = 'Inventory snapshot disagrees with its batches.';
                END IF;
                INSERT INTO public.inventory_log (
                    operation_id, inventory_id, batch_id,
                    production_decision_id, change_grams, reason, effective_date
                ) VALUES (
                    operation_id_value, inventory_id_value, batch_row.id,
                    decision_id_value, -take_grams, 'PRODUCTION_DEDUCTION', p_date
                );
                category_cost := category_cost + batch_cost;
                needed_grams := needed_grams - take_grams;
            END LOOP;
            IF needed_grams <> 0 THEN
                RAISE EXCEPTION USING ERRCODE = 'P1003',
                    MESSAGE = 'Valid ingredient batches became insufficient.';
            END IF;
        END LOOP;

        INSERT INTO public.daily_production (
            production_date, bread_category_id, production_decision_id,
            recommended_qty, actual_produced, adjustment_reason
        ) VALUES (
            p_date, category_row.id, decision_id_value,
            recommended_value, selected_value,
            CASE WHEN selected_value = recommended_value THEN NULL
                 ELSE decision_reason_value END
        ) RETURNING id INTO production_id_value;

        sold_value := LEAST(demand_value, selected_value);
        lost_value := GREATEST(0, demand_value - selected_value);
        morning_weight := 30 + (
            pg_catalog.abs(pg_catalog.hashtext(p_date::text || ':' ||
                category_row.id::text || ':morning')::bigint) % 16)::integer;
        afternoon_weight := 30 + (
            pg_catalog.abs(pg_catalog.hashtext(p_date::text || ':' ||
                category_row.id::text || ':afternoon')::bigint) % 16)::integer;
        morning_value := pg_catalog.floor(
            sold_value::numeric * morning_weight / 100)::integer;
        afternoon_value := pg_catalog.floor(
            sold_value::numeric * afternoon_weight / 100)::integer;
        evening_value := sold_value - morning_value - afternoon_value;

        INSERT INTO public.daily_results (
            result_date, bread_category_id, prediction_id, daily_production_id,
            predicted_units_sold, produced, units_sold, lost_sales,
            remaining_unallocated_leftover, revenue, ingredient_cost,
            notes, simulation_method, simulation_snapshot
        ) VALUES (
            p_date, category_row.id, prediction_id_value, production_id_value,
            predicted_value, selected_value, sold_value, lost_value,
            selected_value - sold_value,
            sold_value * category_row.selling_price,
            pg_catalog.round(category_cost, 2),
            'SIMULATION_GENERATED; independent baseline scenario v2',
            'INDEPENDENT_BASELINE_V2', scenario_snapshot_value
        ) RETURNING id INTO result_id_value;

        IF morning_value > 0 THEN
            INSERT INTO public.sales_transactions (
                daily_result_id, sale_time, time_slot, quantity, unit_price
            ) VALUES (
                result_id_value,
                bakery_open + (bakery_close - bakery_open) / 6,
                'MORNING', morning_value, category_row.selling_price
            );
        END IF;
        IF afternoon_value > 0 THEN
            INSERT INTO public.sales_transactions (
                daily_result_id, sale_time, time_slot, quantity, unit_price
            ) VALUES (
                result_id_value,
                bakery_open + (bakery_close - bakery_open) / 2,
                'AFTERNOON', afternoon_value, category_row.selling_price
            );
        END IF;
        IF evening_value > 0 THEN
            INSERT INTO public.sales_transactions (
                daily_result_id, sale_time, time_slot, quantity, unit_price
            ) VALUES (
                result_id_value,
                bakery_open + (bakery_close - bakery_open) * 5 / 6,
                'EVENING', evening_value, category_row.selling_price
            );
        END IF;

        INSERT INTO public.daily_sales_records (
            sales_date, bread_category_id, units_sold, data_origin,
            is_validated, source_daily_result_id, external_source_reference,
            validation_notes
        ) VALUES (
            p_date, category_row.id, sold_value, 'SIMULATION_GENERATED',
            true, result_id_value, NULL,
            'Official atomic POS simulation v2; source is linked DailyResult'
        );
    END LOOP;

    IF EXISTS (
        SELECT 1 FROM public.daily_results AS result
        WHERE result.result_date = p_date AND (
          (SELECT COALESCE(sum(sale.quantity), 0)
           FROM public.sales_transactions AS sale
           WHERE sale.daily_result_id = result.id) <> result.units_sold
          OR (SELECT COALESCE(sum(sale.subtotal), 0)
              FROM public.sales_transactions AS sale
              WHERE sale.daily_result_id = result.id) <> result.revenue
        )
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P1004',
            MESSAGE = 'Simulation transaction totals do not reconcile.';
    END IF;
    INSERT INTO public.system_logs (
        actor_user_id, event_type, outcome, severity, payload
    ) VALUES (
        p_actor_user_id, 'SIMULATION_COMPLETED', 'SUCCESS', 'INFO',
        pg_catalog.jsonb_build_object('date', p_date,
            'operation_id', operation_id_value, 'category_count', category_count)
    );
    SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'breadCategoryId', result.bread_category_id,
        'breadCategoryName', category.name,
        'predictionId', result.prediction_id,
        'productionDecisionId', production.production_decision_id,
        'dailyProductionId', production.id,
        'dailyResultId', result.id,
        'predictedUnitsSold', result.predicted_units_sold,
        'simulatedDemand', result.estimated_demand,
        'simulationMethod', result.simulation_method,
        'simulationSnapshot', result.simulation_snapshot,
        'predictionMode', prediction.prediction_mode,
        'confidence', prediction.confidence,
        'modelVersionId', prediction.model_version_id,
        'produced', result.produced, 'unitsSold', result.units_sold,
        'lostSales', result.lost_sales, 'estimatedDemand', result.estimated_demand,
        'leftover', result.leftover,
        'remainingUnallocatedLeftover', result.remaining_unallocated_leftover,
        'salesPredictionError', result.sales_prediction_error,
        'leftoverRatePct', result.leftover_rate_pct,
        'revenue', result.revenue, 'ingredientCost', result.ingredient_cost,
        'grossProfit', result.gross_profit,
        'dataOrigin', 'SIMULATION_GENERATED'
    ) ORDER BY category.display_order), '[]'::jsonb) INTO result_items
    FROM public.daily_results AS result
    JOIN public.daily_production AS production
      ON production.id = result.daily_production_id
    JOIN public.daily_predictions AS prediction
      ON prediction.id = result.prediction_id
    JOIN public.bread_categories AS category
      ON category.id = result.bread_category_id
    WHERE result.result_date = p_date;
    RETURN pg_catalog.jsonb_build_object(
        'date', p_date, 'operationId', operation_id_value,
        'items', result_items);
END;
$$;

REVOKE ALL ON FUNCTION public.complete_historical_pos_day(uuid,date,text)
  FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.assert_canonical_replay_date(p_date date, p_run_key text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE bakery_day date; job public.historical_replay_jobs%ROWTYPE;
  current_baselines jsonb; current_scenario jsonb;
  current_catalogue jsonb; current_threshold numeric;
  current_recipes jsonb; current_holidays jsonb;
  current_timezone text;
BEGIN
  SELECT (now() AT TIME ZONE timezone)::date,timezone
    INTO bakery_day,current_timezone
  FROM public.bakery_settings WHERE singleton_guard = true;
  IF bakery_day IS NULL OR p_date < DATE '2026-06-01' OR p_date >= bakery_day THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Replay date must precede the current bakery date.';
  END IF;
  SELECT * INTO job FROM public.historical_replay_jobs
  WHERE run_key = p_run_key AND status = 'RUNNING'
    AND p_date BETWEEN first_date AND cutoff_date FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Replay date is outside the running job cutoff.';
  END IF;
  SELECT jsonb_object_agg(bread_category_id::text,
    jsonb_build_object('baseDemand', base_demand, 'source', baseline_source))
    INTO current_baselines FROM public.simulation_baselines;
  SELECT jsonb_build_object('scenarioVersion', scenario_version,
    'weekdayFactors', weekday_factors, 'weatherFactors', weather_factors,
    'holidayFactor', holiday_factor, 'nonHolidayFactor', non_holiday_factor,
    'variationMaxPct', variation_max_pct) INTO current_scenario
    FROM public.simulation_scenarios WHERE singleton_guard = true;
  SELECT jsonb_agg(jsonb_build_object('id', id,
    'active', is_active, 'firstEligible', historical_first_eligible_date)
    ORDER BY id) INTO current_catalogue FROM public.bread_categories;
  SELECT coalesce(jsonb_agg(jsonb_build_object('category',
    bread_category_id, 'ingredient', ingredient_id,
    'grams', grams_per_unit) ORDER BY bread_category_id,ingredient_id),
    '[]'::jsonb) INTO current_recipes FROM public.recipes;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'date',event_date)
    ORDER BY id),'[]'::jsonb) INTO current_holidays
    FROM public.calendar_events WHERE provider = 'MALAYSIA_HOLIDAY_API'
      AND state_code = 'KUL' AND is_current;
  SELECT (setting_value #>> '{}')::numeric INTO current_threshold
    FROM public.system_settings
    WHERE setting_key = 'prediction.low_confidence_threshold';
  IF current_baselines IS DISTINCT FROM job.baseline_snapshot OR
     current_scenario IS DISTINCT FROM job.scenario_snapshot OR
     current_catalogue IS DISTINCT FROM job.catalogue_snapshot OR
     current_recipes IS DISTINCT FROM job.recipe_snapshot OR
     current_holidays IS DISTINCT FROM job.holiday_snapshot OR
     current_timezone IS DISTINCT FROM job.bakery_timezone_snapshot OR
     current_threshold IS DISTINCT FROM job.confidence_threshold_snapshot THEN
    RAISE EXCEPTION USING ERRCODE = 'P1005',
      MESSAGE = 'Stored simulation configuration changed during replay.';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.assert_canonical_replay_date(date,text)
  FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.receive_canonical_replay_batch(
    p_actor_user_id uuid, p_run_key text, p_replay_date date,
    p_ingredient_id uuid, p_quantity_grams numeric, p_unit_cost numeric,
    p_receipt_key uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    prior public.inventory_batches%ROWTYPE;
    stock_id uuid; batch_id uuid; operation_id uuid := gen_random_uuid();
    expiry date := p_replay_date + 30;
    source_label text := 'SYNTHETIC_REPLAY_DEMO:' || p_run_key;
BEGIN
    PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
        AND role = 'BAKERY_MANAGER' AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Active bakery manager required.'; END IF;
    IF p_run_key IS NULL OR length(trim(p_run_key)) < 8 OR p_replay_date < DATE '2026-06-01' OR p_quantity_grams <= 0 OR p_quantity_grams > 100000000 OR p_unit_cost < 0 OR p_unit_cost > 1000000 OR p_receipt_key IS NULL THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid replay receipt.'; END IF;
    PERFORM public.assert_canonical_replay_date(p_replay_date, p_run_key);
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-inventory-master', 0));
    SELECT * INTO prior FROM public.inventory_batches
        WHERE direct_receipt_key = p_receipt_key FOR UPDATE;
    IF FOUND THEN
        IF prior.ingredient_id <> p_ingredient_id OR
           prior.received_date <> p_replay_date OR prior.expiry_date <> expiry OR
           prior.initial_quantity_grams <> p_quantity_grams OR
           prior.unit_cost <> p_unit_cost OR prior.source <> source_label THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001',
                MESSAGE = 'Replay receipt key reused with different data.';
        END IF;
        RETURN jsonb_build_object('id', prior.id, 'alreadyRecorded', true);
    END IF;
    IF EXISTS (SELECT 1 FROM public.daily_results
        WHERE result_date = p_replay_date) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = 'Completed replay day cannot receive more stock.';
    END IF;
    SELECT snapshot.id INTO stock_id FROM public.inventory AS snapshot
        JOIN public.ingredients AS ingredient ON ingredient.id = snapshot.ingredient_id
        WHERE snapshot.ingredient_id = p_ingredient_id AND ingredient.is_active
        FOR UPDATE OF snapshot;
    IF stock_id IS NULL THEN RAISE EXCEPTION USING ERRCODE = 'P0002',
        MESSAGE = 'Active ingredient inventory required.'; END IF;
    INSERT INTO public.inventory_batches (ingredient_id, received_date,
        expiry_date, initial_quantity_grams, remaining_quantity_grams,
        unit_cost, source, status, direct_receipt_key)
    VALUES (p_ingredient_id, p_replay_date, expiry, p_quantity_grams,
        p_quantity_grams, p_unit_cost, source_label, 'ACTIVE', p_receipt_key)
    RETURNING id INTO batch_id;
    UPDATE public.inventory SET quantity_grams = quantity_grams + p_quantity_grams,
        updated_by = p_actor_user_id WHERE id = stock_id;
    INSERT INTO public.inventory_log (operation_id, inventory_id, batch_id,
        change_grams, reason, effective_date)
    VALUES (operation_id, stock_id, batch_id, p_quantity_grams,
        'RESTOCK', p_replay_date);
    INSERT INTO public.system_logs (actor_user_id, event_type, entity_type,
        entity_id, outcome, severity, payload)
    VALUES (p_actor_user_id, 'SYNTHETIC_REPLAY_RESTOCK', 'inventory_batches',
        batch_id, 'SUCCESS', 'INFO',
        jsonb_build_object('runKey', p_run_key, 'replayDate', p_replay_date,
            'ingredientId', p_ingredient_id, 'quantityGrams', p_quantity_grams));
    RETURN jsonb_build_object('id', batch_id, 'alreadyRecorded', false);
END;
$$;

REVOKE ALL ON FUNCTION public.receive_canonical_replay_batch(uuid,text,date,uuid,numeric,numeric,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.receive_canonical_replay_batch(uuid,text,date,uuid,numeric,numeric,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.save_canonical_replay_predictions(
    p_actor_user_id uuid, p_run_key text, p_replay_date date,
    p_predictions jsonb
) RETURNS TABLE (id uuid, bread_category_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    item jsonb; category_id uuid; model_id uuid; prediction_id uuid;
    event_id uuid; seen uuid[] := ARRAY[]::uuid[];
    mode text; confidence_value numeric;
BEGIN
    PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
        AND role = 'BAKERY_MANAGER' AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Active bakery manager required.'; END IF;
    IF p_run_key IS NULL OR length(trim(p_run_key)) < 8 OR p_replay_date < DATE '2026-06-01' OR jsonb_typeof(p_predictions) IS DISTINCT FROM 'array' OR jsonb_array_length(p_predictions) < 1 THEN RAISE EXCEPTION 'Invalid replay predictions'; END IF;
    PERFORM public.assert_canonical_replay_date(p_replay_date, p_run_key);
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-production:' || p_replay_date::text, 0));
    IF EXISTS (SELECT 1 FROM public.daily_predictions WHERE target_date = p_replay_date) OR jsonb_array_length(p_predictions) <> (SELECT count(*) FROM public.bread_categories WHERE is_active AND historical_first_eligible_date <= p_replay_date) THEN RAISE EXCEPTION 'Replay predictions are duplicate or incomplete'; END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(p_predictions) AS parts(value)
    LOOP
        category_id := (item->>'breadCategoryId')::uuid;
        model_id := (item->>'modelVersionId')::uuid;
        mode := item->>'predictionMode';
        confidence_value := (item->>'confidence')::numeric;
        IF category_id IS NULL OR category_id = ANY(seen) OR
           NOT EXISTS (SELECT 1 FROM public.bread_categories
                WHERE bread_categories.id = category_id AND is_active AND historical_first_eligible_date <= p_replay_date) OR
           jsonb_typeof(item->'predictedUnitsSold') IS DISTINCT FROM 'number' OR
           (item->>'predictedUnitsSold')::integer < 0 OR
           jsonb_typeof(item->'contextSnapshot') IS DISTINCT FROM 'object' OR
           item->'contextSnapshot'->'historicalReplay'->>'runKey' IS DISTINCT FROM p_run_key OR
           item->'contextSnapshot'->'historicalReplay'->>'forecastCondition' IS NULL OR
           jsonb_typeof(item->'calendarEventIds') IS DISTINCT FROM 'array' THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'Invalid labelled replay prediction.';
        END IF;
        seen := array_append(seen, category_id);
        IF mode = 'MODEL' THEN
            IF model_id IS NULL OR confidence_value IS NULL OR
               confidence_value NOT BETWEEN 0 AND 100 OR
               NOT EXISTS (SELECT 1 FROM public.ml_model_versions AS experimental
                   WHERE experimental.id = model_id
                     AND experimental.model_origin = 'HISTORICAL_SIMULATION'
                     AND experimental.bread_category_id = category_id
                     AND experimental.model_type = 'RANDOM_FOREST'
                     AND experimental.historical_selected_from_date <= p_replay_date
                     AND experimental.training_end < p_replay_date) THEN
                RAISE EXCEPTION USING ERRCODE = '22023',
                    MESSAGE = 'Model was not activated earlier in this replay.';
            END IF;
        ELSIF mode = 'COLD_START' THEN
            IF model_id IS NOT NULL OR confidence_value IS NOT NULL THEN
                RAISE EXCEPTION USING ERRCODE = '22023',
                    MESSAGE = 'Cold-start model and confidence must be null.';
            END IF;
        ELSE
            RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid prediction mode.';
        END IF;
        INSERT INTO public.daily_predictions (target_date, bread_category_id,
            predicted_units_sold, confidence, prediction_mode,
            model_version_id, context_snapshot)
        VALUES (p_replay_date, category_id,
            (item->>'predictedUnitsSold')::integer, confidence_value,
            mode, model_id, item->'contextSnapshot')
        RETURNING daily_predictions.id INTO prediction_id;
        FOR event_id IN SELECT value::uuid
            FROM jsonb_array_elements_text(item->'calendarEventIds') AS events(value)
        LOOP
            IF NOT EXISTS (SELECT 1 FROM public.calendar_events
                WHERE calendar_events.id = event_id
                  AND event_date = p_replay_date AND is_current
                  AND provider = 'MALAYSIA_HOLIDAY_API' AND state_code = 'KUL') THEN
                RAISE EXCEPTION USING ERRCODE = '22023',
                    MESSAGE = 'Invalid KL holiday link.';
            END IF;
            INSERT INTO public.prediction_calendar_events
                (daily_prediction_id, calendar_event_id)
            VALUES (prediction_id, event_id);
        END LOOP;
        id := prediction_id; bread_category_id := category_id; RETURN NEXT;
    END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.save_canonical_replay_predictions(uuid,text,date,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.save_canonical_replay_predictions(uuid,text,date,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.confirm_canonical_replay_plan(
    p_actor_user_id uuid, p_run_key text, p_replay_date date
) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE category_count integer; required_row record; available_grams numeric;
    prediction_row record;
BEGIN
    PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
        AND role = 'BAKERY_MANAGER' AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Active bakery manager required.'; END IF;
    IF p_run_key IS NULL OR length(trim(p_run_key)) < 8 OR p_replay_date < DATE '2026-06-01' THEN RAISE EXCEPTION 'Invalid replay date'; END IF;
    PERFORM public.assert_canonical_replay_date(p_replay_date, p_run_key);
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-inventory-master', 0));
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-production:' || p_replay_date::text, 0));
    IF EXISTS (SELECT 1 FROM public.production_decisions
        WHERE target_date = p_replay_date) OR
       EXISTS (SELECT 1 FROM public.daily_production
        WHERE production_date = p_replay_date) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = 'Replay production plan already exists.';
    END IF;
    SELECT count(*) INTO category_count FROM public.bread_categories WHERE is_active AND historical_first_eligible_date <= p_replay_date;
    IF category_count = 0 OR
       (SELECT count(*) FROM public.daily_predictions
        WHERE target_date = p_replay_date
          AND context_snapshot->'historicalReplay'->>'runKey' = p_run_key)
          <> category_count OR
       EXISTS (SELECT 1 FROM public.bread_categories AS category
           WHERE category.is_active AND category.historical_first_eligible_date <= p_replay_date AND
             NOT EXISTS (SELECT 1 FROM public.recipes AS recipe
                 WHERE recipe.bread_category_id = category.id)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = 'Complete replay predictions and recipes required.';
    END IF;
    FOR required_row IN
        SELECT recipe.ingredient_id,
            sum(recipe.grams_per_unit * prediction.predicted_units_sold) AS grams
        FROM public.daily_predictions AS prediction
        JOIN public.recipes AS recipe
          ON recipe.bread_category_id = prediction.bread_category_id
        WHERE prediction.target_date = p_replay_date
        GROUP BY recipe.ingredient_id ORDER BY recipe.ingredient_id
    LOOP
        SELECT coalesce(sum(batch.remaining_quantity_grams), 0)
        INTO available_grams FROM public.inventory_batches AS batch
        WHERE batch.ingredient_id = required_row.ingredient_id
          AND batch.status = 'ACTIVE'
          AND batch.received_date <= p_replay_date
          AND batch.expiry_date >= p_replay_date
          AND batch.remaining_quantity_grams > 0;
        IF available_grams < required_row.grams THEN
            RAISE EXCEPTION USING ERRCODE = 'P1003',
                MESSAGE = 'Historical replay needs a dated demo restock.';
        END IF;
    END LOOP;
    FOR prediction_row IN
        SELECT prediction.id, prediction.bread_category_id,
            prediction.predicted_units_sold
        FROM public.daily_predictions AS prediction
        JOIN public.bread_categories AS category
          ON category.id = prediction.bread_category_id
        WHERE prediction.target_date = p_replay_date
        ORDER BY category.display_order, category.id
    LOOP
        INSERT INTO public.production_decisions (target_date, bread_category_id,
            prediction_id, predicted_units_sold, recommended_production,
            max_producible, final_selected_qty, selected_option,
            decision_reason, confirmed_by)
        VALUES (p_replay_date, prediction_row.bread_category_id,
            prediction_row.id, prediction_row.predicted_units_sold,
            prediction_row.predicted_units_sold,
            prediction_row.predicted_units_sold,
            prediction_row.predicted_units_sold, 'MANUAL_OVERRIDE',
            'Historical replay automatic plan; not a manual manager confirmation',
            p_actor_user_id);
    END LOOP;
    RETURN category_count;
END;
$$;

REVOKE ALL ON FUNCTION public.confirm_canonical_replay_plan(uuid,text,date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_canonical_replay_plan(uuid,text,date) TO service_role;

-- The inner function commits all operational rows in this same SQL transaction.
-- A failed provenance update rolls back the batch deductions and sales too.
CREATE OR REPLACE FUNCTION public.complete_canonical_replay_day(
  p_actor_user_id uuid, p_date date, p_forecast_condition text,
  p_simulation_condition text, p_run_key text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE completed jsonb; category_count integer; bakery_day date;
  updated_items jsonb;
BEGIN
  IF p_run_key IS NULL OR length(trim(p_run_key)) < 8 OR
     p_forecast_condition NOT IN ('CLEAR','CLOUDY','RAIN','STORM','OTHER') OR
     p_simulation_condition NOT IN ('CLEAR','CLOUDY','RAIN','STORM','OTHER') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid historical replay inputs.';
  END IF;
  PERFORM public.assert_canonical_replay_date(p_date, p_run_key);
  SELECT (now() AT TIME ZONE timezone)::date INTO bakery_day
  FROM public.bakery_settings WHERE singleton_guard = true;
  IF bakery_day IS NULL OR p_date >= bakery_day THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Historical replay must end before the current bakery day.';
  END IF;
  SELECT count(*) INTO category_count FROM public.bread_categories
  WHERE is_active AND historical_first_eligible_date <= p_date;
  IF (SELECT count(*) FROM public.daily_predictions
      WHERE target_date = p_date
        AND context_snapshot->'historicalReplay'->>'runKey' = p_run_key
        AND context_snapshot->'historicalReplay'->>'forecastCondition' =
          p_forecast_condition) <> category_count THEN
    RAISE EXCEPTION USING ERRCODE = 'P1002',
      MESSAGE = 'Complete saved replay predictions are required.';
  END IF;
  completed := public.complete_historical_pos_day(
    p_actor_user_id, p_date, p_simulation_condition);
  UPDATE public.daily_results SET
    simulation_method = 'SYNTHETIC_HISTORICAL_REPLAY_V1',
    simulation_snapshot = simulation_snapshot || jsonb_build_object(
      'method', 'SYNTHETIC_HISTORICAL_REPLAY_V1',
      'historicalReplay', jsonb_build_object(
        'runKey', p_run_key, 'forecastCondition', p_forecast_condition,
        'simulationCondition', p_simulation_condition,
        'forecastError', p_forecast_condition <> p_simulation_condition)),
    notes = 'SYNTHETIC HISTORICAL SIMULATION; not real customer transactions'
  WHERE result_date = p_date;
  IF (SELECT count(*) FROM public.daily_results WHERE result_date = p_date
      AND simulation_method = 'SYNTHETIC_HISTORICAL_REPLAY_V1') <> category_count THEN
    RAISE EXCEPTION 'Historical result provenance is incomplete';
  END IF;
  UPDATE public.daily_sales_records AS sale SET
    validation_notes = 'SYNTHETIC HISTORICAL SIMULATION; not real sales'
  FROM public.daily_results AS result
  WHERE sale.source_daily_result_id = result.id
    AND result.result_date = p_date
    AND sale.data_origin = 'SIMULATION_GENERATED';
  SELECT jsonb_agg(entry.item || jsonb_build_object(
    'simulationMethod', result.simulation_method,
    'simulationSnapshot', result.simulation_snapshot)
    ORDER BY entry.position) INTO updated_items
  FROM jsonb_array_elements(completed->'items')
    WITH ORDINALITY AS entry(item, position)
  JOIN public.daily_results AS result
    ON result.id = (entry.item->>'dailyResultId')::uuid;
  IF updated_items IS NULL OR jsonb_array_length(updated_items) <> category_count THEN
    RAISE EXCEPTION 'Replay response does not match committed results';
  END IF;
  RETURN jsonb_set(completed, '{items}', updated_items);
END;
$$;
REVOKE ALL ON FUNCTION public.complete_canonical_replay_day(uuid,date,text,text,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_canonical_replay_day(uuid,date,text,text,text)
  TO service_role;

-- A full rerun removes the selected operational interval only. The backup
-- hash is recorded before this call; the caller must verify the archive.
-- Audit logs stay immutable. Foreign operational links outside the interval
-- cause an error instead of being silently severed.
CREATE OR REPLACE FUNCTION public.reset_canonical_replay_range(
  p_actor_user_id uuid, p_run_key text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE job public.historical_replay_jobs%ROWTYPE;
  v_predictions integer; v_results integer; v_batches integer;
  v_models integer; item record;
BEGIN
  PERFORM 1 FROM public.user_profiles
    WHERE user_id = p_actor_user_id AND role = 'SYSTEM_ADMINISTRATOR'
      AND account_status = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
    MESSAGE = 'Active administrator required.'; END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('smart-bakery-inventory-master', 0));
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('smart-bakery-historical-replay-job', 0));
  SELECT * INTO job FROM public.historical_replay_jobs
    WHERE run_key = p_run_key AND mode = 'FULL_RERUN'
      AND status = 'RUNNING' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Running full-rerun job required'; END IF;
  IF job.reset_completed_at IS NOT NULL THEN
    RETURN jsonb_build_object('alreadyReset', true);
  END IF;
  IF job.backup_sha256 IS NULL THEN RAISE EXCEPTION 'Verified backup required'; END IF;

  CREATE TEMP TABLE replay_prediction_ids ON COMMIT DROP AS
    SELECT id FROM public.daily_predictions
    WHERE target_date BETWEEN job.first_date AND job.cutoff_date;
  CREATE TEMP TABLE replay_decision_ids ON COMMIT DROP AS
    SELECT id FROM public.production_decisions
    WHERE target_date BETWEEN job.first_date AND job.cutoff_date;
  CREATE TEMP TABLE replay_result_ids ON COMMIT DROP AS
    SELECT id FROM public.daily_results
    WHERE result_date BETWEEN job.first_date AND job.cutoff_date;
  CREATE TEMP TABLE replay_production_ids ON COMMIT DROP AS
    SELECT id FROM public.daily_production
    WHERE production_date BETWEEN job.first_date AND job.cutoff_date;
  CREATE TEMP TABLE replay_donation_ids ON COMMIT DROP AS
    SELECT id FROM public.donations
    WHERE daily_result_id IN (SELECT id FROM replay_result_ids);
  CREATE TEMP TABLE replay_waste_ids ON COMMIT DROP AS
    SELECT id FROM public.waste_records
    WHERE daily_result_id IN (SELECT id FROM replay_result_ids);
  CREATE TEMP TABLE replay_batch_ids ON COMMIT DROP AS
    SELECT id FROM public.inventory_batches
    WHERE received_date BETWEEN job.first_date AND job.cutoff_date;
  CREATE TEMP TABLE replay_request_ids ON COMMIT DROP AS
    SELECT id FROM public.restock_requests
    WHERE production_date BETWEEN job.first_date AND job.cutoff_date;
  CREATE TEMP TABLE replay_request_item_ids ON COMMIT DROP AS
    SELECT id FROM public.restock_request_items
    WHERE request_id IN (SELECT id FROM replay_request_ids);
  CREATE TEMP TABLE replay_model_ids ON COMMIT DROP AS
    SELECT id FROM public.ml_model_versions
    WHERE model_origin = 'HISTORICAL_SIMULATION'
      AND historical_planning_date BETWEEN job.first_date AND job.cutoff_date;
  SELECT count(*) INTO v_predictions FROM replay_prediction_ids;
  SELECT count(*) INTO v_results FROM replay_result_ids;
  SELECT count(*) INTO v_batches FROM replay_batch_ids;
  SELECT count(*) INTO v_models FROM replay_model_ids;

  IF EXISTS (SELECT 1 FROM public.daily_results r
      JOIN replay_prediction_ids p ON p.id = r.prediction_id
      WHERE r.id NOT IN (SELECT id FROM replay_result_ids)) OR
     EXISTS (SELECT 1 FROM public.daily_predictions p
      JOIN replay_model_ids m ON m.id = p.model_version_id
      WHERE p.id NOT IN (SELECT id FROM replay_prediction_ids)) OR
     EXISTS (SELECT 1 FROM public.inventory_batches b
      JOIN replay_batch_ids x ON x.id = b.id
      WHERE b.restock_request_item_id IS NOT NULL AND
        b.restock_request_item_id NOT IN
          (SELECT id FROM replay_request_item_ids)) OR
     EXISTS (SELECT 1 FROM public.inventory_batches b
      JOIN replay_request_item_ids x ON x.id = b.restock_request_item_id
      WHERE b.id NOT IN (SELECT id FROM replay_batch_ids)) OR
     EXISTS (SELECT 1 FROM public.inventory_log l
      JOIN replay_batch_ids b ON b.id = l.batch_id
      WHERE l.effective_date NOT BETWEEN job.first_date AND job.cutoff_date) OR
     EXISTS (SELECT 1 FROM public.inventory_log l
      JOIN replay_decision_ids d ON d.id = l.production_decision_id
      WHERE l.effective_date NOT BETWEEN job.first_date AND job.cutoff_date) OR
     EXISTS (SELECT 1 FROM public.daily_sales_records s
       WHERE s.sales_date BETWEEN job.first_date AND job.cutoff_date
         AND s.data_origin <> 'SIMULATION_GENERATED') OR
     EXISTS (SELECT 1 FROM public.ml_model_versions m
       WHERE m.model_origin = 'STANDARD'
         AND m.training_start <= job.cutoff_date
         AND m.training_end >= job.first_date) THEN
    RAISE EXCEPTION USING ERRCODE = 'P1006',
      MESSAGE = 'External dependency crosses the full-rerun boundary.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.inventory_log l
      WHERE l.effective_date BETWEEN job.first_date AND job.cutoff_date
        AND l.batch_id IN (SELECT id FROM replay_batch_ids)
        AND l.reason <> 'RESTOCK' AND
        (l.production_decision_id IS NULL OR
         l.production_decision_id NOT IN (SELECT id FROM replay_decision_ids))) OR
     EXISTS (SELECT 1 FROM public.inventory_log l
       WHERE l.effective_date BETWEEN job.first_date AND job.cutoff_date
         AND (l.production_decision_id IS NULL OR
           l.production_decision_id NOT IN (SELECT id FROM replay_decision_ids))
         AND l.batch_id NOT IN (SELECT id FROM replay_batch_ids)) THEN
    RAISE EXCEPTION USING ERRCODE = 'P1006',
      MESSAGE = 'A dated batch has non-replay movements; inspect before reset.';
  END IF;

  -- Reverse every selected production deduction, including on older batches.
  FOR item IN SELECT l.batch_id, l.inventory_id,
      sum(l.change_grams) AS movement
    FROM public.inventory_log l JOIN replay_decision_ids d
      ON d.id = l.production_decision_id
    GROUP BY l.batch_id, l.inventory_id ORDER BY l.batch_id
  LOOP
    UPDATE public.inventory_batches SET
      remaining_quantity_grams = remaining_quantity_grams - item.movement,
      status = CASE WHEN status = 'DEPLETED' AND
        remaining_quantity_grams - item.movement > 0 THEN 'ACTIVE'
        ELSE status END
      WHERE id = item.batch_id;
    UPDATE public.inventory SET quantity_grams =
      quantity_grams - item.movement WHERE id = item.inventory_id;
  END LOOP;
  -- Undo receipts created inside the selected interval, after restoring
  -- their consumed quantities. Any inconsistent ledger aborts the reset.
  FOR item IN SELECT b.id, b.ingredient_id, b.initial_quantity_grams,
      b.remaining_quantity_grams FROM public.inventory_batches b
    JOIN replay_batch_ids x ON x.id = b.id ORDER BY b.id
  LOOP
    IF item.remaining_quantity_grams <> item.initial_quantity_grams THEN
      RAISE EXCEPTION 'Batch % cannot be restored exactly', item.id;
    END IF;
    UPDATE public.inventory SET quantity_grams =
      quantity_grams - item.initial_quantity_grams
      WHERE ingredient_id = item.ingredient_id;
  END LOOP;
  IF EXISTS (SELECT 1 FROM public.inventory WHERE quantity_grams < 0) OR
     EXISTS (SELECT 1 FROM public.inventory_batches
       WHERE remaining_quantity_grams < 0 OR
         remaining_quantity_grams > initial_quantity_grams) THEN
    RAISE EXCEPTION 'Inventory restoration failed consistency check';
  END IF;

  CREATE TEMP TABLE replay_notification_ids ON COMMIT DROP AS
    SELECT id FROM public.notifications WHERE related_entity_id IN
      (SELECT id FROM replay_result_ids UNION SELECT id FROM replay_prediction_ids
       UNION SELECT id FROM replay_decision_ids UNION SELECT id FROM replay_production_ids
       UNION SELECT id FROM replay_donation_ids UNION SELECT id FROM replay_waste_ids
       UNION SELECT id FROM replay_batch_ids UNION SELECT id FROM replay_request_ids
       UNION SELECT id FROM replay_model_ids);
  DELETE FROM public.notification_deliveries WHERE notification_id IN
    (SELECT id FROM replay_notification_ids);
  DELETE FROM public.notifications WHERE id IN
    (SELECT id FROM replay_notification_ids);
  DELETE FROM public.leftover_allocation_requests WHERE daily_result_id IN
    (SELECT id FROM replay_result_ids);
  DELETE FROM public.donations WHERE daily_result_id IN
    (SELECT id FROM replay_result_ids);
  DELETE FROM public.waste_records WHERE daily_result_id IN
    (SELECT id FROM replay_result_ids);
  DELETE FROM public.sales_transactions WHERE daily_result_id IN
    (SELECT id FROM replay_result_ids);
  DELETE FROM public.daily_sales_records WHERE source_daily_result_id IN
    (SELECT id FROM replay_result_ids);
  DELETE FROM public.daily_results WHERE id IN (SELECT id FROM replay_result_ids);
  DELETE FROM public.inventory_log WHERE production_decision_id IN
    (SELECT id FROM replay_decision_ids) OR batch_id IN
    (SELECT id FROM replay_batch_ids);
  DELETE FROM public.inventory_batches WHERE id IN
    (SELECT id FROM replay_batch_ids);
  DELETE FROM public.restock_request_items WHERE id IN
    (SELECT id FROM replay_request_item_ids);
  DELETE FROM public.restock_requests WHERE id IN
    (SELECT id FROM replay_request_ids);
  DELETE FROM public.daily_production WHERE production_decision_id IN
    (SELECT id FROM replay_decision_ids);
  DELETE FROM public.production_decisions WHERE id IN
    (SELECT id FROM replay_decision_ids);
  DELETE FROM public.prediction_calendar_events WHERE daily_prediction_id IN
    (SELECT id FROM replay_prediction_ids);
  DELETE FROM public.daily_predictions WHERE id IN
    (SELECT id FROM replay_prediction_ids);
  DELETE FROM public.feature_importance WHERE model_version_id IN
    (SELECT id FROM replay_model_ids);
  DELETE FROM public.model_evaluations WHERE model_version_id IN
    (SELECT id FROM replay_model_ids);
  DELETE FROM public.ml_model_versions WHERE id IN
    (SELECT id FROM replay_model_ids);
  IF EXISTS (SELECT 1 FROM public.inventory i WHERE
    i.quantity_grams IS DISTINCT FROM
    (SELECT coalesce(sum(b.remaining_quantity_grams),0)
     FROM public.inventory_batches b WHERE b.ingredient_id = i.ingredient_id))
  THEN RAISE EXCEPTION 'Inventory ledger differs after restoration'; END IF;
  UPDATE public.historical_replay_jobs SET reset_completed_at = now()
    WHERE id = job.id;
  INSERT INTO public.system_logs (actor_user_id, event_type, entity_type,
    entity_id, outcome, severity, payload)
  VALUES (p_actor_user_id, 'HISTORICAL_FULL_RERUN_RESET',
    'historical_replay_jobs', job.id, 'SUCCESS', 'WARNING',
    jsonb_build_object('firstDate', job.first_date,
      'cutoffDate', job.cutoff_date, 'predictions', v_predictions,
      'results', v_results, 'batches', v_batches, 'models', v_models,
      'backupSha256', job.backup_sha256));
  RETURN jsonb_build_object('alreadyReset', false,
    'predictions', v_predictions, 'results', v_results,
    'batches', v_batches, 'models', v_models);
END;
$$;
REVOKE ALL ON FUNCTION public.reset_canonical_replay_range(uuid,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reset_canonical_replay_range(uuid,text)
  TO service_role;

CREATE UNIQUE INDEX historical_replay_model_pair_once
  ON public.ml_model_versions(historical_source_reference,
    historical_planning_date,bread_category_id,model_type)
  WHERE model_origin = 'HISTORICAL_SIMULATION';

-- The two candidates, their common-holdout scores and selection decision
-- enter canonical storage together. Lifecycle status remains CANDIDATE;
-- historical_selected_from_date controls replay use, not normal activation.
CREATE OR REPLACE FUNCTION public.save_canonical_replay_training(
  p_actor_user_id uuid, p_run_key text, p_planning_date date,
  p_category_id uuid, p_training jsonb, p_evaluation jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE pair_item jsonb; score_item jsonb; rf_item jsonb; lr_item jsonb;
  previous_id uuid; previous_item jsonb; rf_mae numeric; previous_mae numeric;
  accepted boolean; next_version integer; group_id uuid := gen_random_uuid();
  eval_origins text[]; training_end date;
BEGIN
  PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
    AND role = 'SYSTEM_ADMINISTRATOR' AND account_status = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
    MESSAGE = 'Active administrator required.'; END IF;
  PERFORM public.assert_canonical_replay_date(p_planning_date, p_run_key);
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('historical-model:' || p_category_id::text, 0));
  IF EXISTS (SELECT 1 FROM public.ml_model_versions
    WHERE historical_source_reference = p_run_key
      AND historical_planning_date = p_planning_date
      AND bread_category_id = p_category_id) THEN
    RAISE EXCEPTION 'Weekly model pair already saved; reload the decision';
  END IF;
  SELECT value INTO rf_item FROM jsonb_array_elements(p_training->'candidates')
    AS row(value) WHERE value->>'modelType' = 'RANDOM_FOREST';
  SELECT value INTO lr_item FROM jsonb_array_elements(p_training->'candidates')
    AS row(value) WHERE value->>'modelType' = 'LINEAR_REGRESSION';
  SELECT value INTO score_item FROM jsonb_array_elements(p_evaluation->'results')
    AS row(value) WHERE value->>'role' = 'CANDIDATE_RF';
  SELECT value INTO previous_item FROM jsonb_array_elements(p_evaluation->'results')
    AS row(value) WHERE value->>'role' = 'CURRENT_ACTIVE_RF';
  SELECT id INTO previous_id FROM public.ml_model_versions
    WHERE bread_category_id = p_category_id AND model_type = 'RANDOM_FOREST'
      AND model_origin = 'HISTORICAL_SIMULATION'
      AND target_definition = 'DEMAND_SOLD_PLUS_LOST_V2'
      AND historical_selected_from_date < p_planning_date
    ORDER BY historical_selected_from_date DESC, id DESC LIMIT 1;
  training_end := (p_training->>'trainingEnd')::date;
  rf_mae := (score_item->>'mae')::numeric;
  previous_mae := (previous_item->>'mae')::numeric;
  IF p_training->>'breadCategoryId' IS DISTINCT FROM p_category_id::text OR
     p_evaluation->>'breadCategoryId' IS DISTINCT FROM p_category_id::text OR
     p_training->>'targetDefinition' IS DISTINCT FROM 'DEMAND_SOLD_PLUS_LOST_V2' OR
     p_training->>'featureVersion' IS DISTINCT FROM '2' OR
     p_evaluation->'holdoutManifest'->>'targetDefinition'
       IS DISTINCT FROM 'DEMAND_SOLD_PLUS_LOST_V2' OR
     jsonb_array_length(p_training->'candidates') <> 2 OR
     jsonb_array_length(p_evaluation->'results') < 2 OR
     rf_item IS NULL OR lr_item IS NULL OR score_item IS NULL OR
     rf_item->>'modelVersionId' IS DISTINCT FROM score_item->>'modelVersionId' OR
     (p_training->>'holdoutStart')::date >
       (p_evaluation->>'holdoutStart')::date OR
     training_end >= p_planning_date OR
     (p_evaluation->>'holdoutEnd')::date >= p_planning_date OR
     (p_evaluation->>'holdoutStart')::date <= training_end OR
     (previous_id IS NULL) <> (previous_item IS NULL) OR
     (previous_id IS NOT NULL AND previous_item->>'modelVersionId'
       IS DISTINCT FROM previous_id::text) OR
     rf_mae IS NULL OR rf_mae < 0 OR
     (previous_id IS NOT NULL AND (previous_mae IS NULL OR previous_mae < 0)) THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Training and common-holdout evaluation are inconsistent.';
  END IF;
  accepted := previous_id IS NULL OR rf_mae <= previous_mae;
  SELECT coalesce(max(version),0)+1 INTO next_version
    FROM public.ml_model_versions WHERE bread_category_id = p_category_id;
  FOR pair_item IN SELECT value FROM jsonb_array_elements(
    p_training->'candidates') AS row(value)
  LOOP
    SELECT value INTO score_item FROM jsonb_array_elements(
      p_evaluation->'results') AS row(value)
      WHERE value->>'modelVersionId' = pair_item->>'modelVersionId';
    IF score_item IS NULL OR (pair_item->>'sha256') !~ '^[0-9a-f]{64}$' OR
       (p_training->>'trainingFingerprint') !~ '^[0-9a-f]{64}$' OR
       (p_evaluation->>'holdoutFingerprint') !~ '^[0-9a-f]{64}$' OR
       pair_item->>'artifactKey' IS DISTINCT FROM
         ('experiments/' || p_run_key || '/' || p_category_id::text ||
          '/' || (pair_item->>'modelVersionId') || '.joblib') OR
       (score_item->>'sampleCount')::integer < 1 THEN
      RAISE EXCEPTION 'Invalid replay model artifact or score';
    END IF;
    INSERT INTO public.ml_model_versions (id,version,bread_category_id,
      model_type,artifact_key,artifact_sha256,training_start,training_end,
      holdout_start,training_fingerprint,training_group_id,feature_version,
      training_origin_counts,holdout_origin_counts,
      historical_context_default_count,target_definition,model_origin,
      historical_source_reference,historical_planning_date,
      historical_selected_from_date,historical_selection_reason,
      historical_comparable_active_mae,historical_holdout_fingerprint,
      historical_holdout_metrics)
    VALUES ((pair_item->>'modelVersionId')::uuid,
      next_version + CASE WHEN pair_item->>'modelType' =
        'LINEAR_REGRESSION' THEN 1 ELSE 0 END,
      p_category_id,pair_item->>'modelType',pair_item->>'artifactKey',
      pair_item->>'sha256',(p_training->>'trainingStart')::date,
      training_end,(p_training->>'holdoutStart')::date,
      p_training->>'trainingFingerprint',group_id,2,
      p_training->'trainingOrigins',p_training->'holdoutOrigins',
      (p_training->>'historicalContextDefaultCount')::integer,
      'DEMAND_SOLD_PLUS_LOST_V2','HISTORICAL_SIMULATION',p_run_key,
      p_planning_date,
      CASE WHEN pair_item->>'modelType' = 'RANDOM_FOREST' AND accepted
        THEN p_planning_date ELSE NULL END,
      CASE WHEN pair_item->>'modelType' = 'RANDOM_FOREST' THEN
        CASE WHEN previous_id IS NULL THEN 'FIRST_EVALUATED_MODEL'
          WHEN accepted THEN 'MAE_NOT_WORSE_ON_COMMON_HOLDOUT'
          ELSE 'HIGHER_MAE_RETAINED_PRIOR_MODEL' END ELSE NULL END,
      CASE WHEN pair_item->>'modelType' = 'RANDOM_FOREST' THEN previous_mae
        ELSE NULL END,p_evaluation->>'holdoutFingerprint',score_item);
    SELECT array_agg(value ORDER BY value) INTO eval_origins
      FROM jsonb_array_elements_text(p_evaluation->'dataOrigins') AS x(value);
    INSERT INTO public.model_evaluations(model_version_id,holdout_start,
      holdout_end,holdout_manifest,holdout_fingerprint,data_origins,
      evaluation_label,mae,rmse,mape,r_squared,sample_count,
      mape_sample_count)
    VALUES ((pair_item->>'modelVersionId')::uuid,
      (p_evaluation->>'holdoutStart')::date,
      (p_evaluation->>'holdoutEnd')::date,
      p_evaluation->'holdoutManifest',
      p_evaluation->>'holdoutFingerprint',eval_origins,
      p_evaluation->>'evaluationLabel',
      (score_item->>'mae')::numeric,(score_item->>'rmse')::numeric,
      (score_item->>'mape')::numeric,(score_item->>'rSquared')::numeric,
      (score_item->>'sampleCount')::integer,
      (score_item->>'mapeSampleCount')::integer);
  END LOOP;
  IF previous_id IS NOT NULL THEN
    INSERT INTO public.model_evaluations(model_version_id,holdout_start,
      holdout_end,holdout_manifest,holdout_fingerprint,data_origins,
      evaluation_label,mae,rmse,mape,r_squared,sample_count,
      mape_sample_count)
    VALUES (previous_id,(p_evaluation->>'holdoutStart')::date,
      (p_evaluation->>'holdoutEnd')::date,p_evaluation->'holdoutManifest',
      p_evaluation->>'holdoutFingerprint',eval_origins,
      p_evaluation->>'evaluationLabel',
      (previous_item->>'mae')::numeric,
      (previous_item->>'rmse')::numeric,
      (previous_item->>'mape')::numeric,
      (previous_item->>'rSquared')::numeric,
      (previous_item->>'sampleCount')::integer,
      (previous_item->>'mapeSampleCount')::integer);
  END IF;
  INSERT INTO public.system_logs(actor_user_id,event_type,entity_type,
    entity_id,outcome,severity,payload)
  VALUES (p_actor_user_id,'HISTORICAL_MODEL_DECISION',
    'ml_model_versions',(rf_item->>'modelVersionId')::uuid,
    'SUCCESS','INFO',jsonb_build_object('runKey',p_run_key,
      'planningDate',p_planning_date,'accepted',accepted,
      'candidateMae',rf_mae,'previousModelId',previous_id,
      'previousMae',previous_mae,
      'holdoutFingerprint',p_evaluation->>'holdoutFingerprint'));
  RETURN jsonb_build_object('accepted',accepted,
    'candidateModelId',rf_item->>'modelVersionId',
    'selectedModelId',CASE WHEN accepted THEN rf_item->>'modelVersionId'
      ELSE previous_id::text END,'candidateMae',rf_mae,
    'previousMae',previous_mae);
END;
$$;
REVOKE ALL ON FUNCTION public.save_canonical_replay_training(
  uuid,text,date,uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.save_canonical_replay_training(
  uuid,text,date,uuid,jsonb,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.finish_canonical_replay_job(
  p_actor_user_id uuid, p_run_key text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE job public.historical_replay_jobs%ROWTYPE;
  day_value date; expected integer;
BEGIN
  PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
    AND role = 'SYSTEM_ADMINISTRATOR' AND account_status = 'ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
    MESSAGE = 'Active administrator required.'; END IF;
  SELECT * INTO job FROM public.historical_replay_jobs
    WHERE run_key = p_run_key FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Replay job missing'; END IF;
  IF job.status = 'COMPLETED' THEN
    RETURN jsonb_build_object('alreadyCompleted',true);
  END IF;
  IF job.mode = 'FULL_RERUN' AND job.reset_completed_at IS NULL THEN
    RAISE EXCEPTION 'Full-rerun reset has not completed';
  END IF;
  FOR day_value IN SELECT generate_series(job.first_date,
    job.cutoff_date,'1 day'::interval)::date LOOP
    SELECT count(*) INTO expected FROM public.bread_categories
      WHERE is_active AND historical_first_eligible_date <= day_value;
    IF (SELECT count(*) FROM public.daily_results
        WHERE result_date = day_value) <> expected OR
       (SELECT count(*) FROM public.daily_production
        WHERE production_date = day_value) <> expected OR
       (SELECT count(*) FROM public.daily_sales_records
        WHERE sales_date = day_value AND data_origin = 'SIMULATION_GENERATED'
          AND is_validated) <> expected THEN
      RAISE EXCEPTION 'Canonical replay day % is incomplete',day_value;
    END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM public.inventory i WHERE
      i.quantity_grams IS DISTINCT FROM
      (SELECT coalesce(sum(b.remaining_quantity_grams),0)
       FROM public.inventory_batches b WHERE b.ingredient_id = i.ingredient_id))
  THEN RAISE EXCEPTION 'Inventory snapshots disagree with batch balances'; END IF;
  UPDATE public.historical_replay_jobs SET status = 'COMPLETED',
    completed_at = now() WHERE id = job.id;
  RETURN jsonb_build_object('alreadyCompleted',false,
    'firstDate',job.first_date,'cutoffDate',job.cutoff_date);
END;
$$;
REVOKE ALL ON FUNCTION public.finish_canonical_replay_job(uuid,text)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.finish_canonical_replay_job(uuid,text)
  TO service_role;

COMMIT;
