BEGIN;

CREATE TABLE public.synthetic_experiment_runs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    run_key text NOT NULL UNIQUE CHECK (length(trim(run_key)) > 0),
    first_date date NOT NULL,
    last_date date NOT NULL CHECK (last_date >= first_date),
    import_csv_sha256 text NOT NULL CHECK (import_csv_sha256 ~ '^[0-9a-f]{64}$'),
    baseline_snapshot jsonb NOT NULL CHECK (jsonb_typeof(baseline_snapshot) = 'object'),
    ingredient_cost_snapshot jsonb NOT NULL CHECK (jsonb_typeof(ingredient_cost_snapshot) = 'object'),
    scenario_snapshot jsonb NOT NULL CHECK (jsonb_typeof(scenario_snapshot) = 'object'),
    prediction_rules_snapshot jsonb NOT NULL CHECK (jsonb_typeof(prediction_rules_snapshot) = 'object'),
    status text NOT NULL DEFAULT 'RUNNING' CHECK (status IN ('RUNNING', 'COMPLETED')),
    created_at timestamptz NOT NULL DEFAULT now(),
    completed_at timestamptz
);
ALTER TABLE public.synthetic_experiment_runs ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.synthetic_experiment_models (
    model_version_id uuid PRIMARY KEY REFERENCES public.ml_model_versions(id) ON DELETE RESTRICT,
    run_id uuid NOT NULL REFERENCES public.synthetic_experiment_runs(id) ON DELETE RESTRICT,
    bread_category_id uuid NOT NULL REFERENCES public.bread_categories(id) ON DELETE RESTRICT,
    trained_on date NOT NULL,
    model_type text NOT NULL CHECK (model_type IN ('RANDOM_FOREST', 'LINEAR_REGRESSION')),
    holdout_start date NOT NULL,
    training_end date NOT NULL CHECK (training_end < trained_on),
    holdout_metrics jsonb,
    comparable_active_mae numeric,
    activated_for_date date,
    activation_reason text,
    CHECK (activated_for_date IS NULL OR
        (model_type = 'RANDOM_FOREST' AND activated_for_date >= trained_on))
);
CREATE INDEX synthetic_experiment_models_timeline_idx
    ON public.synthetic_experiment_models
    (run_id, bread_category_id, activated_for_date DESC);
ALTER TABLE public.synthetic_experiment_models ENABLE ROW LEVEL SECURITY;

-- Experiment candidates are selected by the replay timeline only. They must
-- never become the ordinary application's ACTIVE model.
CREATE FUNCTION public.prevent_experiment_model_activation()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
    IF NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
       AND EXISTS (SELECT 1 FROM public.synthetic_experiment_models
           WHERE model_version_id = OLD.id) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Experiment models cannot enter the normal model lifecycle.';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER prevent_experiment_model_activation
BEFORE UPDATE OF lifecycle_status ON public.ml_model_versions
FOR EACH ROW EXECUTE FUNCTION public.prevent_experiment_model_activation();

CREATE TABLE public.synthetic_experiment_days (
    run_id uuid NOT NULL REFERENCES public.synthetic_experiment_runs(id) ON DELETE RESTRICT,
    replay_date date NOT NULL,
    forecast_condition text NOT NULL CHECK
        (forecast_condition IN ('CLEAR', 'CLOUDY', 'RAIN', 'STORM', 'OTHER')),
    simulation_condition text NOT NULL CHECK
        (simulation_condition IN ('CLEAR', 'CLOUDY', 'RAIN', 'STORM', 'OTHER')),
    forecast_error boolean NOT NULL,
    completed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (run_id, replay_date),
    CHECK (forecast_error = (forecast_condition <> simulation_condition))
);
ALTER TABLE public.synthetic_experiment_days ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.daily_results DROP CONSTRAINT daily_results_simulation_method_check;
ALTER TABLE public.daily_results ADD CONSTRAINT daily_results_simulation_method_check CHECK (
    (simulation_method = 'PREDICTION_SCALED_V1' AND simulation_snapshot IS NULL)
    OR (simulation_method IN ('INDEPENDENT_BASELINE_V2',
        'INDEPENDENT_CURRENT_WEATHER_V3', 'SYNTHETIC_HISTORICAL_REPLAY_V1')
        AND simulation_snapshot IS NOT NULL
        AND jsonb_typeof(simulation_snapshot) = 'object')
);
ALTER TABLE public.production_decisions
    ADD COLUMN synthetic_experiment_run_id uuid
    REFERENCES public.synthetic_experiment_runs(id) ON DELETE RESTRICT;

-- One-shot, exact-scope reset. The backup manifest must be checked by the
-- calling script before invoking this function. This transaction preserves
-- identity, catalogue, recipes, ingredient definitions, settings, baselines,
-- charity partners, KL holidays, and system_logs.
CREATE FUNCTION public.reset_prior_demo_experiment(p_manifest_sha256 text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE old_sales integer; old_batches integer; old_predictions integer;
BEGIN
    IF p_manifest_sha256 IS DISTINCT FROM
       'e732fa30f3d1aca137a9b0115ad06450030a21708b59df18840e8c8484ad2f26' THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The reviewed pre-reset backup manifest is required.';
    END IF;
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-inventory-master', 0));
    IF (SELECT count(*) FROM public.daily_sales_records) <> 248 OR
       (SELECT count(*) FROM public.daily_predictions) <> 24 OR
       (SELECT count(*) FROM public.production_decisions) <> 16 OR
       (SELECT count(*) FROM public.daily_production) <> 8 OR
       (SELECT count(*) FROM public.daily_results) <> 8 OR
       (SELECT count(*) FROM public.inventory_batches) <> 40 OR
       (SELECT count(*) FROM public.inventory_log) <> 103 OR
       (SELECT count(*) FROM public.ml_model_versions) <> 12 OR
       (SELECT count(*) FROM public.restock_requests) <> 2 OR
       (SELECT count(*) FROM public.notifications) <> 80 OR
       (SELECT count(*) FROM public.system_logs) < 115 OR
       (SELECT count(*) FROM public.synthetic_experiment_runs) <> 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = 'Live experiment counts changed since backup; reset aborted.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.daily_sales_records
        WHERE data_origin = 'ACTUAL_TRANSACTION') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = 'Real transaction sales found; reset aborted.';
    END IF;
    SELECT count(*) INTO old_sales FROM public.daily_sales_records;
    SELECT count(*) INTO old_batches FROM public.inventory_batches;
    SELECT count(*) INTO old_predictions FROM public.daily_predictions;
    DELETE FROM public.notification_deliveries WHERE true;
    DELETE FROM public.notifications WHERE true;
    DELETE FROM public.donations WHERE true;
    DELETE FROM public.waste_records WHERE true;
    DELETE FROM public.daily_sales_records WHERE true;
    DELETE FROM public.sales_transactions WHERE true;
    DELETE FROM public.daily_results WHERE true;
    DELETE FROM public.daily_production WHERE true;
    DELETE FROM public.inventory_log WHERE true;
    DELETE FROM public.inventory_batches WHERE true;
    DELETE FROM public.restock_request_items WHERE true;
    DELETE FROM public.restock_requests WHERE true;
    DELETE FROM public.production_decisions WHERE true;
    DELETE FROM public.prediction_calendar_events WHERE true;
    DELETE FROM public.daily_predictions WHERE true;
    DELETE FROM public.model_evaluations WHERE true;
    DELETE FROM public.feature_importance WHERE true;
    DELETE FROM public.ml_model_versions WHERE true;
    DELETE FROM public.weather_records WHERE true;
    UPDATE public.inventory SET quantity_grams = 0 WHERE true;
    RETURN jsonb_build_object('salesRemoved', old_sales,
        'batchesRemoved', old_batches, 'predictionsRemoved', old_predictions,
        'inventorySnapshotsKept', (SELECT count(*) FROM public.inventory),
        'auditLogsKept', (SELECT count(*) FROM public.system_logs));
END;
$$;
REVOKE ALL ON FUNCTION public.reset_prior_demo_experiment(text)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reset_prior_demo_experiment(text) TO service_role;

-- Replay-only dated receipt. Mirrors the existing receipt's inventory master
-- lock, batch/snapshot/movement transaction, receipt-key idempotency and audit.
CREATE FUNCTION public.receive_synthetic_replay_batch(
    p_actor_user_id uuid, p_run_id uuid, p_replay_date date,
    p_ingredient_id uuid, p_quantity_grams numeric, p_unit_cost numeric,
    p_receipt_key uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE run_row public.synthetic_experiment_runs%ROWTYPE;
    prior public.inventory_batches%ROWTYPE;
    stock_id uuid; batch_id uuid; operation_id uuid := gen_random_uuid();
    expiry date := p_replay_date + 30;
    source_label text := 'SYNTHETIC_REPLAY_DEMO:' || p_run_id::text;
BEGIN
    PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
        AND role = 'BAKERY_MANAGER' AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Active bakery manager required.'; END IF;
    SELECT * INTO run_row FROM public.synthetic_experiment_runs
        WHERE id = p_run_id AND status = 'RUNNING' FOR SHARE;
    IF NOT FOUND OR p_replay_date NOT BETWEEN run_row.first_date AND run_row.last_date
       OR p_quantity_grams <= 0 OR p_quantity_grams > 100000000
       OR p_unit_cost < 0 OR p_unit_cost > 1000000 OR p_receipt_key IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid replay receipt.';
    END IF;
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
    IF EXISTS (SELECT 1 FROM public.synthetic_experiment_days
        WHERE run_id = p_run_id AND replay_date = p_replay_date) THEN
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
        jsonb_build_object('runId', p_run_id, 'replayDate', p_replay_date,
            'ingredientId', p_ingredient_id, 'quantityGrams', p_quantity_grams));
    RETURN jsonb_build_object('id', batch_id, 'alreadyRecorded', false);
END;
$$;
REVOKE ALL ON FUNCTION public.receive_synthetic_replay_batch(
    uuid, uuid, date, uuid, numeric, numeric, uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.receive_synthetic_replay_batch(
    uuid, uuid, date, uuid, numeric, numeric, uuid) TO service_role;

-- Replay predictions use the same persisted daily_prediction contract while
-- keeping the ordinary next-day generation RPC unchanged.
CREATE FUNCTION public.save_synthetic_replay_predictions(
    p_actor_user_id uuid, p_run_id uuid, p_replay_date date,
    p_predictions jsonb
) RETURNS TABLE (id uuid, bread_category_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE run_row public.synthetic_experiment_runs%ROWTYPE;
    item jsonb; category_id uuid; model_id uuid; prediction_id uuid;
    event_id uuid; seen uuid[] := ARRAY[]::uuid[];
    mode text; confidence_value numeric;
BEGIN
    PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
        AND role = 'BAKERY_MANAGER' AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Active bakery manager required.'; END IF;
    SELECT * INTO run_row FROM public.synthetic_experiment_runs
        WHERE synthetic_experiment_runs.id = p_run_id AND status = 'RUNNING' FOR SHARE;
    IF NOT FOUND OR p_replay_date NOT BETWEEN run_row.first_date AND run_row.last_date
       OR jsonb_typeof(p_predictions) IS DISTINCT FROM 'array' OR
       jsonb_array_length(p_predictions) < 1 THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid replay predictions.';
    END IF;
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-production:' || p_replay_date::text, 0));
    IF EXISTS (SELECT 1 FROM public.daily_predictions
        WHERE target_date = p_replay_date) OR
       jsonb_array_length(p_predictions) <>
           (SELECT count(*) FROM public.bread_categories WHERE is_active) OR
       (p_replay_date > run_row.first_date AND NOT EXISTS
        (SELECT 1 FROM public.synthetic_experiment_days
         WHERE run_id = p_run_id AND replay_date = p_replay_date - 1)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = 'Replay predictions are duplicate, incomplete or out of order.';
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(p_predictions) AS parts(value)
    LOOP
        category_id := (item->>'breadCategoryId')::uuid;
        model_id := (item->>'modelVersionId')::uuid;
        mode := item->>'predictionMode';
        confidence_value := (item->>'confidence')::numeric;
        IF category_id IS NULL OR category_id = ANY(seen) OR
           NOT EXISTS (SELECT 1 FROM public.bread_categories
                WHERE bread_categories.id = category_id AND is_active) OR
           jsonb_typeof(item->'predictedUnitsSold') IS DISTINCT FROM 'number' OR
           (item->>'predictedUnitsSold')::integer < 0 OR
           jsonb_typeof(item->'contextSnapshot') IS DISTINCT FROM 'object' OR
           item->'contextSnapshot'->'syntheticExperiment'->>'runId' IS DISTINCT FROM p_run_id::text OR
           item->'contextSnapshot'->'syntheticExperiment'->>'forecastCondition' IS NULL OR
           jsonb_typeof(item->'calendarEventIds') IS DISTINCT FROM 'array' THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'Invalid labelled replay prediction.';
        END IF;
        seen := array_append(seen, category_id);
        IF mode = 'MODEL' THEN
            IF model_id IS NULL OR confidence_value IS NULL OR
               confidence_value NOT BETWEEN 0 AND 100 OR
               NOT EXISTS (SELECT 1 FROM public.synthetic_experiment_models AS experimental
                   WHERE experimental.model_version_id = model_id
                     AND experimental.run_id = p_run_id
                     AND experimental.bread_category_id = category_id
                     AND experimental.model_type = 'RANDOM_FOREST'
                     AND experimental.activated_for_date <= p_replay_date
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
REVOKE ALL ON FUNCTION public.save_synthetic_replay_predictions(
    uuid, uuid, date, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.save_synthetic_replay_predictions(
    uuid, uuid, date, jsonb) TO service_role;

CREATE FUNCTION public.confirm_synthetic_replay_plan(
    p_actor_user_id uuid, p_run_id uuid, p_replay_date date
) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE category_count integer; required_row record; available_grams numeric;
    prediction_row record;
BEGIN
    PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
        AND role = 'BAKERY_MANAGER' AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Active bakery manager required.'; END IF;
    PERFORM 1 FROM public.synthetic_experiment_runs
        WHERE id = p_run_id AND status = 'RUNNING'
          AND p_replay_date BETWEEN first_date AND last_date FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '22023',
        MESSAGE = 'Invalid replay date.'; END IF;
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
    SELECT count(*) INTO category_count FROM public.bread_categories WHERE is_active;
    IF category_count = 0 OR
       (SELECT count(*) FROM public.daily_predictions
        WHERE target_date = p_replay_date
          AND context_snapshot->'syntheticExperiment'->>'runId' = p_run_id::text)
          <> category_count OR
       EXISTS (SELECT 1 FROM public.bread_categories AS category
           WHERE category.is_active AND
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
                MESSAGE = 'Synthetic replay needs a dated demo restock.';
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
            decision_reason, confirmed_by, synthetic_experiment_run_id)
        VALUES (p_replay_date, prediction_row.bread_category_id,
            prediction_row.id, prediction_row.predicted_units_sold,
            prediction_row.predicted_units_sold,
            prediction_row.predicted_units_sold,
            prediction_row.predicted_units_sold, 'MANUAL_OVERRIDE',
            'Synthetic experiment automatic plan; not a manual manager confirmation',
            p_actor_user_id, p_run_id);
    END LOOP;
    RETURN category_count;
END;
$$;
REVOKE ALL ON FUNCTION public.confirm_synthetic_replay_plan(uuid, uuid, date)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_synthetic_replay_plan(uuid, uuid, date)
    TO service_role;

-- Call the existing atomic FEFO POS workflow, then mark its snapshots and day
-- within the same transaction. No historical FCM delivery is initiated here.
CREATE FUNCTION public.complete_synthetic_replay_day(
    p_actor_user_id uuid, p_run_id uuid, p_replay_date date,
    p_forecast_condition text, p_simulation_condition text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE run_row public.synthetic_experiment_runs%ROWTYPE;
    scenario_row public.simulation_scenarios%ROWTYPE;
    baseline_json jsonb; completed jsonb; updated_items jsonb;
BEGIN
    SELECT * INTO run_row FROM public.synthetic_experiment_runs
        WHERE id = p_run_id AND status = 'RUNNING' FOR UPDATE;
    IF NOT FOUND OR p_replay_date NOT BETWEEN run_row.first_date AND run_row.last_date
       OR p_forecast_condition NOT IN ('CLEAR','CLOUDY','RAIN','STORM','OTHER')
       OR p_simulation_condition NOT IN ('CLEAR','CLOUDY','RAIN','STORM','OTHER') THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid replay day.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.synthetic_experiment_days
        WHERE run_id = p_run_id AND replay_date = p_replay_date) THEN
        RAISE EXCEPTION USING ERRCODE = 'P1001',
            MESSAGE = 'Replay day already completed.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.synthetic_experiment_days
        WHERE run_id = p_run_id AND replay_date > p_replay_date) OR
       (p_replay_date > run_row.first_date AND NOT EXISTS
        (SELECT 1 FROM public.synthetic_experiment_days
         WHERE run_id = p_run_id AND replay_date = p_replay_date - 1)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P1002',
            MESSAGE = 'Replay must advance chronologically.';
    END IF;
    SELECT * INTO scenario_row FROM public.simulation_scenarios
        WHERE singleton_guard = true FOR SHARE;
    SELECT jsonb_object_agg(bread_category_id::text,
        jsonb_build_object('baseDemand', base_demand,
            'source', baseline_source))
    INTO baseline_json FROM public.simulation_baselines;
    IF jsonb_build_object('scenarioVersion', scenario_row.scenario_version,
        'weekdayFactors', scenario_row.weekday_factors,
        'weatherFactors', scenario_row.weather_factors,
        'holidayFactor', scenario_row.holiday_factor,
        'nonHolidayFactor', scenario_row.non_holiday_factor,
        'variationMaxPct', scenario_row.variation_max_pct)
       IS DISTINCT FROM run_row.scenario_snapshot OR
       baseline_json IS DISTINCT FROM run_row.baseline_snapshot THEN
        RAISE EXCEPTION USING ERRCODE = 'P1005',
            MESSAGE = 'Simulation baseline or scenario changed during replay.';
    END IF;
    IF (SELECT count(*) FROM public.daily_predictions AS prediction
        WHERE prediction.target_date = p_replay_date
          AND prediction.context_snapshot->'syntheticExperiment'->>'runId' = p_run_id::text
          AND prediction.context_snapshot->'syntheticExperiment'->>'forecastCondition'
              = p_forecast_condition) <>
       (SELECT count(*) FROM public.bread_categories WHERE is_active) THEN
        RAISE EXCEPTION USING ERRCODE = 'P1002',
            MESSAGE = 'Complete labelled replay predictions required.';
    END IF;
    completed := public.complete_pos_simulation_v2(
        p_actor_user_id, p_replay_date, p_simulation_condition);
    UPDATE public.daily_results SET
        simulation_method = 'SYNTHETIC_HISTORICAL_REPLAY_V1',
        simulation_snapshot = simulation_snapshot || jsonb_build_object(
            'method', 'SYNTHETIC_HISTORICAL_REPLAY_V1',
            'syntheticExperiment', jsonb_build_object(
                'runId', p_run_id, 'replayDate', p_replay_date,
                'forecastCondition', p_forecast_condition,
                'simulationCondition', p_simulation_condition,
                'forecastError', p_forecast_condition <> p_simulation_condition,
                'weatherMethod', 'DETERMINISTIC_SYNTHETIC_HISTORICAL')),
        notes = 'SYNTHETIC SIMULATION EXPERIMENT; not real customer transactions'
    WHERE result_date = p_replay_date;
    UPDATE public.daily_sales_records AS sale SET
        validation_notes = 'SYNTHETIC HISTORICAL REPLAY; linked DailyResult; not real sales'
    FROM public.daily_results AS result
    WHERE sale.source_daily_result_id = result.id
      AND result.result_date = p_replay_date
      AND sale.data_origin = 'SIMULATION_GENERATED';
    INSERT INTO public.synthetic_experiment_days (run_id, replay_date,
        forecast_condition, simulation_condition, forecast_error)
    VALUES (p_run_id, p_replay_date, p_forecast_condition,
        p_simulation_condition,
        p_forecast_condition <> p_simulation_condition);
    SELECT jsonb_agg((entry.item || jsonb_build_object(
        'simulationMethod', 'SYNTHETIC_HISTORICAL_REPLAY_V1',
        'simulationSnapshot', entry.item->'simulationSnapshot' ||
            jsonb_build_object('method', 'SYNTHETIC_HISTORICAL_REPLAY_V1',
                'syntheticExperiment', jsonb_build_object(
                    'runId', p_run_id, 'replayDate', p_replay_date,
                    'forecastCondition', p_forecast_condition,
                    'simulationCondition', p_simulation_condition,
                    'forecastError', p_forecast_condition <> p_simulation_condition,
                    'weatherMethod', 'DETERMINISTIC_SYNTHETIC_HISTORICAL'))))
        ORDER BY entry.position) INTO updated_items
    FROM jsonb_array_elements(completed->'items')
      WITH ORDINALITY AS entry(item, position);
    RETURN jsonb_set(completed, '{items}', updated_items);
END;
$$;
REVOKE ALL ON FUNCTION public.complete_synthetic_replay_day(
    uuid, uuid, date, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_synthetic_replay_day(
    uuid, uuid, date, text, text) TO service_role;

-- Include replay provenance in the standard report read model and exports.
CREATE OR REPLACE VIEW public.report_result_summary
WITH (security_invoker = true) AS
SELECT result.id AS daily_result_id,
       result.result_date, result.bread_category_id,
       category.name AS bread_category_name, category.display_order,
       result.predicted_units_sold, result.produced, result.units_sold,
       result.lost_sales, result.estimated_demand, result.leftover,
       result.remaining_unallocated_leftover, result.sales_prediction_error,
       result.revenue, result.ingredient_cost, result.gross_profit,
       allocation.donated, allocation.wasted,
       selected.units_sold AS evaluation_units_sold,
       selected.data_origin AS evaluation_data_origin,
       result.simulation_method
FROM public.daily_results AS result
JOIN public.bread_categories AS category ON category.id = result.bread_category_id
JOIN public.leftover_allocation_summary AS allocation
  ON allocation.daily_result_id = result.id
LEFT JOIN LATERAL (
    SELECT history.units_sold, history.data_origin
    FROM public.daily_sales_records AS history
    WHERE history.sales_date = result.result_date
      AND history.bread_category_id = result.bread_category_id
      AND history.is_validated = true
    ORDER BY CASE history.data_origin
        WHEN 'ACTUAL_TRANSACTION' THEN 1
        WHEN 'IMPORTED_HISTORICAL' THEN 2
        WHEN 'SIMULATION_GENERATED' THEN 3
        ELSE 4 END, history.id
    LIMIT 1
) AS selected ON true;
REVOKE ALL ON public.report_result_summary FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.report_result_summary TO service_role;

COMMIT;
