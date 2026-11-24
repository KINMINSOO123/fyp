BEGIN;

CREATE OR REPLACE FUNCTION public.save_daily_predictions_batch_with_audit(
    p_actor_user_id uuid,
    p_target_date date,
    p_predictions jsonb
)
RETURNS TABLE (id uuid, bread_category_id uuid)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    bakery_timezone text;
    active_category_count integer;
    item jsonb;
    category_id_value uuid;
    prediction_mode_value text;
    model_id_value uuid;
    weather_id_value uuid;
    confidence_value numeric;
    prediction_id_value uuid;
    event_id_value uuid;
    event_text text;
    seen_categories uuid[] := ARRAY[]::uuid[];
    seen_events uuid[];
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles AS actor
        WHERE actor.user_id = p_actor_user_id
          AND actor.role = 'BAKERY_MANAGER'
          AND actor.account_status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active Bakery Manager is required.';
    END IF;

    SELECT settings.timezone INTO bakery_timezone
    FROM public.bakery_settings AS settings
    WHERE settings.singleton_guard = true
    FOR SHARE;
    IF bakery_timezone IS NULL OR p_target_date IS NULL OR
       p_target_date NOT IN ((now() AT TIME ZONE bakery_timezone)::date,
                             (now() AT TIME ZONE bakery_timezone)::date + 1) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Today or tomorrow in the bakery timezone is required.';
    END IF;

    IF p_predictions IS NULL OR jsonb_typeof(p_predictions) <> 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'A complete prediction array is required.';
    END IF;

    -- Lock the active catalogue against concurrent deactivation and serialize
    -- this operation with activation/restoration, which lock category rows.
    PERFORM 1 FROM public.bread_categories AS category
    WHERE category.is_active = true
    FOR SHARE;
    SELECT count(*) INTO active_category_count
    FROM public.bread_categories AS category
    WHERE category.is_active = true;
    IF active_category_count = 0 OR
       jsonb_array_length(p_predictions) <> active_category_count THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Predictions must cover every active category.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.daily_predictions AS prediction
        WHERE prediction.target_date = p_target_date
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = 'Predictions already exist for this date.';
    END IF;

    FOR item IN SELECT value FROM jsonb_array_elements(p_predictions) AS rows(value)
    LOOP
        IF jsonb_typeof(item) <> 'object' OR
           jsonb_typeof(item->'calendarEventIds') <> 'array' OR
           jsonb_typeof(item->'contextSnapshot') <> 'object' THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'Invalid prediction context.';
        END IF;
        category_id_value := (item->>'breadCategoryId')::uuid;
        prediction_mode_value := item->>'predictionMode';
        model_id_value := (item->>'modelVersionId')::uuid;
        weather_id_value := (item->>'weatherRecordId')::uuid;
        confidence_value := (item->>'confidence')::numeric;
        IF category_id_value IS NULL OR
           category_id_value = ANY(seen_categories) OR
           NOT EXISTS (
               SELECT 1 FROM public.bread_categories AS category
               WHERE category.id = category_id_value
                 AND category.is_active = true
           ) OR
           (item->>'predictedUnitsSold') IS NULL OR
           (item->>'predictedUnitsSold')::integer < 0 THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'Invalid category or predicted quantity.';
        END IF;
        seen_categories := array_append(seen_categories, category_id_value);

        IF weather_id_value IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.weather_records AS weather
            WHERE weather.id = weather_id_value
              AND weather.weather_date = p_target_date
        ) THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'Weather context belongs to another date.';
        END IF;

        IF prediction_mode_value = 'MODEL' THEN
            IF model_id_value IS NULL OR confidence_value IS NULL OR
               confidence_value < 0 OR confidence_value > 100 OR
               NOT EXISTS (
                   SELECT 1 FROM public.ml_model_versions AS model
                   WHERE model.id = model_id_value
                     AND model.bread_category_id = category_id_value
                     AND model.model_type = 'RANDOM_FOREST'
                     AND model.lifecycle_status = 'ACTIVE'
               ) OR
               (SELECT count(DISTINCT sales.sales_date)
                FROM public.daily_sales_records AS sales
                WHERE sales.bread_category_id = category_id_value
                  AND sales.sales_date < p_target_date
                  AND sales.is_validated = true) < 30 THEN
                RAISE EXCEPTION USING ERRCODE = '22023',
                    MESSAGE = 'The active model or history eligibility changed.';
            END IF;
        ELSIF prediction_mode_value = 'COLD_START' THEN
            IF model_id_value IS NOT NULL OR confidence_value IS NOT NULL THEN
                RAISE EXCEPTION USING ERRCODE = '22023',
                    MESSAGE = 'Cold-start confidence and model must be null.';
            END IF;
        ELSE
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'Unsupported prediction mode.';
        END IF;

        INSERT INTO public.daily_predictions AS inserted (
            target_date, bread_category_id, predicted_units_sold,
            confidence, prediction_mode, model_version_id,
            weather_record_id, context_snapshot
        ) VALUES (
            p_target_date, category_id_value,
            (item->>'predictedUnitsSold')::integer,
            confidence_value, prediction_mode_value, model_id_value,
            weather_id_value, item->'contextSnapshot'
        ) RETURNING inserted.id INTO prediction_id_value;

        seen_events := ARRAY[]::uuid[];
        FOR event_text IN
            SELECT jsonb_array_elements_text(item->'calendarEventIds')
        LOOP
            event_id_value := event_text::uuid;
            IF event_id_value = ANY(seen_events) OR NOT EXISTS (
                SELECT 1 FROM public.calendar_events AS event
                WHERE event.id = event_id_value
                  AND event.event_date = p_target_date
            ) THEN
                RAISE EXCEPTION USING ERRCODE = '22023',
                    MESSAGE = 'Invalid or duplicate calendar event.';
            END IF;
            seen_events := array_append(seen_events, event_id_value);
            INSERT INTO public.prediction_calendar_events (
                daily_prediction_id, calendar_event_id
            ) VALUES (prediction_id_value, event_id_value);
        END LOOP;

        id := prediction_id_value;
        bread_category_id := category_id_value;
        RETURN NEXT;
    END LOOP;

    INSERT INTO public.system_logs (
        actor_user_id, event_type, entity_type, entity_id,
        outcome, severity, payload
    ) VALUES (
        p_actor_user_id, 'PREDICTIONS_GENERATED', NULL, NULL,
        'SUCCESS', 'INFO',
        jsonb_build_object(
            'target_date', p_target_date,
            'category_count', active_category_count,
            'category_ids', seen_categories
        )
    );
END;
$$;

REVOKE ALL ON FUNCTION public.save_daily_predictions_batch_with_audit(
    uuid, date, jsonb
) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.save_daily_predictions_batch_with_audit(
    uuid, date, jsonb
) TO service_role;

CREATE OR REPLACE FUNCTION public.confirm_production_decision_with_audit(
    p_actor_user_id uuid,
    p_prediction_id uuid,
    p_final_selected_qty integer,
    p_selected_option text,
    p_decision_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    target_date_value date;
    category_id_value uuid;
    predicted_value integer;
    target_order integer;
    existing_id uuid;
    previous_quantity integer;
    locked_date date;
    locked_category uuid;
    locked_prediction integer;
    decision_id_value uuid;
    normalized_reason text;
    balance jsonb := '{}'::jsonb;
    ingredient_row record;
    decision_row record;
    category_row record;
    recipe_row record;
    ingredient_balance numeric;
    category_capacity numeric;
    max_after_commitments numeric := 2147483647;
    target_recommended integer;
    category_recommended integer;
    category_prediction integer;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles AS actor
        WHERE actor.user_id = p_actor_user_id
          AND actor.role = 'BAKERY_MANAGER'
          AND actor.account_status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active Bakery Manager is required.';
    END IF;
    IF p_final_selected_qty IS NULL OR p_final_selected_qty < 0 OR
       p_selected_option IS NULL OR
       p_selected_option NOT IN
         ('ACCEPT_RECOMMENDATION', 'REDUCE', 'MANUAL_OVERRIDE') THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Invalid production selection.';
    END IF;
    normalized_reason := NULLIF(btrim(p_decision_reason), '');
    IF (p_selected_option = 'ACCEPT_RECOMMENDATION' AND p_decision_reason IS NOT NULL)
       OR (p_selected_option <> 'ACCEPT_RECOMMENDATION' AND normalized_reason IS NULL) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The production option requires a valid reason.';
    END IF;

    SELECT prediction.target_date, prediction.bread_category_id,
           prediction.predicted_units_sold
      INTO target_date_value, category_id_value, predicted_value
    FROM public.daily_predictions AS prediction
    WHERE prediction.id = p_prediction_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P0002',
            MESSAGE = 'The stored prediction was not found.';
    END IF;

    -- Catalogue/recipe/batch administrator mutations take this global lock
    -- before changing planning inputs. The later POS RPC must do the same.
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-inventory-master', 0)
    );
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-production:' || target_date_value::text, 0)
    );
    -- Re-read after the lock, then lock all source rows that can change the plan.
    SELECT prediction.target_date, prediction.bread_category_id,
           prediction.predicted_units_sold
      INTO locked_date, locked_category, locked_prediction
    FROM public.daily_predictions AS prediction
    WHERE prediction.id = p_prediction_id FOR SHARE;
    IF locked_date IS DISTINCT FROM target_date_value OR
       locked_category IS DISTINCT FROM category_id_value OR
       locked_prediction IS DISTINCT FROM predicted_value THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The stored prediction changed during confirmation.';
    END IF;
    IF target_date_value NOT IN (
        (now() AT TIME ZONE (
            SELECT settings.timezone FROM public.bakery_settings AS settings
            WHERE settings.singleton_guard = true
        ))::date,
        (now() AT TIME ZONE (
            SELECT settings.timezone FROM public.bakery_settings AS settings
            WHERE settings.singleton_guard = true
        ))::date + 1
    ) OR EXISTS (
        SELECT 1 FROM public.daily_results AS result
        WHERE result.result_date = target_date_value
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Production decisions are allowed only for today or tomorrow before POS completion.';
    END IF;
    PERFORM 1 FROM public.bread_categories AS category
    WHERE category.is_active = true ORDER BY category.id FOR SHARE;
    PERFORM 1 FROM public.ingredients AS ingredient
    ORDER BY ingredient.id FOR SHARE;
    PERFORM 1 FROM public.recipes AS recipe
    ORDER BY recipe.bread_category_id, recipe.ingredient_id FOR SHARE;
    PERFORM 1 FROM public.inventory_batches AS batch
    WHERE batch.status = 'ACTIVE'
      AND batch.received_date <= target_date_value
      AND batch.expiry_date >= target_date_value
      AND batch.remaining_quantity_grams > 0
    ORDER BY batch.ingredient_id, batch.expiry_date, batch.received_date, batch.id
    FOR SHARE;
    PERFORM 1 FROM public.production_decisions AS decision
    WHERE decision.target_date = target_date_value
    ORDER BY decision.id FOR UPDATE;
    PERFORM 1 FROM public.daily_production AS production
    WHERE production.production_date = target_date_value
    ORDER BY production.id FOR SHARE;

    SELECT category.display_order INTO target_order
    FROM public.bread_categories AS category
    WHERE category.id = category_id_value AND category.is_active = true;
    IF target_order IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The predicted category is not active.';
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.daily_production AS production
        JOIN public.production_decisions AS decision
          ON decision.id = production.production_decision_id
        WHERE decision.prediction_id = p_prediction_id
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Processed production cannot be revised.';
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.bread_categories AS category
        WHERE category.is_active = true
          AND NOT EXISTS (
              SELECT 1 FROM public.daily_predictions AS prediction
              WHERE prediction.target_date = target_date_value
                AND prediction.bread_category_id = category.id
          )
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Stored predictions must cover every active category.';
    END IF;
    SELECT decision.id, decision.final_selected_qty
      INTO existing_id, previous_quantity
    FROM public.production_decisions AS decision
    WHERE decision.prediction_id = p_prediction_id;

    FOR ingredient_row IN
        SELECT ingredient.id, ingredient.name,
               COALESCE(sum(batch.remaining_quantity_grams), 0)::numeric AS available
        FROM public.ingredients AS ingredient
        LEFT JOIN public.inventory_batches AS batch
          ON batch.ingredient_id = ingredient.id
         AND batch.status = 'ACTIVE'
         AND batch.received_date <= target_date_value
         AND batch.expiry_date >= target_date_value
         AND batch.remaining_quantity_grams > 0
        GROUP BY ingredient.id, ingredient.name
        ORDER BY ingredient.id
    LOOP
        balance := pg_catalog.jsonb_set(balance,
            ARRAY[ingredient_row.id::text], pg_catalog.to_jsonb(ingredient_row.available));
    END LOOP;

    -- Reserve every other confirmed but unprocessed quantity. The old version
    -- of this prediction is excluded, so revision replaces rather than adds.
    FOR decision_row IN
        SELECT decision.id, decision.bread_category_id,
               decision.final_selected_qty
        FROM public.production_decisions AS decision
        WHERE decision.target_date = target_date_value
          AND decision.prediction_id <> p_prediction_id
          AND NOT EXISTS (
              SELECT 1 FROM public.daily_production AS production
              WHERE production.production_decision_id = decision.id
          )
        ORDER BY decision.bread_category_id, decision.id
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM public.recipes AS recipe
            WHERE recipe.bread_category_id = decision_row.bread_category_id
        ) OR EXISTS (
            SELECT 1 FROM public.recipes AS recipe
            JOIN public.ingredients AS ingredient ON ingredient.id = recipe.ingredient_id
            WHERE recipe.bread_category_id = decision_row.bread_category_id
              AND ingredient.is_active = false
        ) THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'An outstanding decision has no recipe.';
        END IF;
        FOR recipe_row IN
            SELECT recipe.ingredient_id, recipe.grams_per_unit
            FROM public.recipes AS recipe
            JOIN public.ingredients AS ingredient
              ON ingredient.id = recipe.ingredient_id
            WHERE recipe.bread_category_id = decision_row.bread_category_id
              AND ingredient.is_active = true
            ORDER BY recipe.ingredient_id
        LOOP
            ingredient_balance := COALESCE(
                (balance->>recipe_row.ingredient_id::text)::numeric, 0);
            balance := pg_catalog.jsonb_set(balance,
                ARRAY[recipe_row.ingredient_id::text],
                pg_catalog.to_jsonb(ingredient_balance -
                    recipe_row.grams_per_unit * decision_row.final_selected_qty));
        END LOOP;
    END LOOP;

    FOR ingredient_row IN
        SELECT ingredient.id, ingredient.name
        FROM public.ingredients AS ingredient ORDER BY ingredient.id
    LOOP
        ingredient_balance := COALESCE((balance->>ingredient_row.id::text)::numeric, 0);
        IF ingredient_balance < 0 THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001',
                MESSAGE = 'Existing commitments exceed valid ' || ingredient_row.name || ' stock.';
        END IF;
    END LOOP;

    IF NOT EXISTS (
        SELECT 1 FROM public.recipes AS recipe
        WHERE recipe.bread_category_id = category_id_value
    ) OR EXISTS (
        SELECT 1 FROM public.recipes AS recipe
        JOIN public.ingredients AS ingredient ON ingredient.id = recipe.ingredient_id
        WHERE recipe.bread_category_id = category_id_value
          AND ingredient.is_active = false
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The selected category needs a valid active recipe.';
    END IF;
    FOR recipe_row IN
        SELECT recipe.ingredient_id, recipe.grams_per_unit
        FROM public.recipes AS recipe
        WHERE recipe.bread_category_id = category_id_value
        ORDER BY recipe.ingredient_id
    LOOP
        max_after_commitments := LEAST(max_after_commitments,
            floor(COALESCE((balance->>recipe_row.ingredient_id::text)::numeric, 0)
                / recipe_row.grams_per_unit));
    END LOOP;
    IF p_final_selected_qty > max_after_commitments THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = 'Selected production exceeds jointly available ingredients.';
    END IF;

    -- Allocate earlier unconfirmed categories in display order to recover the
    -- selected category's current recommendation under the same row locks.
    FOR category_row IN
        SELECT category.id, category.display_order
        FROM public.bread_categories AS category
        WHERE category.is_active = true
          AND category.display_order <= target_order
        ORDER BY category.display_order, category.id
    LOOP
        IF category_row.id <> category_id_value AND EXISTS (
            SELECT 1 FROM public.production_decisions AS decision
            WHERE decision.target_date = target_date_value
              AND decision.bread_category_id = category_row.id
        ) THEN
            -- Outstanding decisions have already been reserved. Processed
            -- decisions have already consumed their stock and are skipped.
            CONTINUE;
        END IF;
        SELECT prediction.predicted_units_sold INTO category_prediction
        FROM public.daily_predictions AS prediction
        WHERE prediction.target_date = target_date_value
          AND prediction.bread_category_id = category_row.id;
        category_capacity := 2147483647;
        IF NOT EXISTS (
            SELECT 1 FROM public.recipes AS recipe
            WHERE recipe.bread_category_id = category_row.id
        ) OR EXISTS (
            SELECT 1 FROM public.recipes AS recipe
            JOIN public.ingredients AS ingredient ON ingredient.id = recipe.ingredient_id
            WHERE recipe.bread_category_id = category_row.id
              AND ingredient.is_active = false
        ) THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'An earlier category has an invalid recipe.';
        END IF;
        FOR recipe_row IN
            SELECT recipe.ingredient_id, recipe.grams_per_unit
            FROM public.recipes AS recipe
            WHERE recipe.bread_category_id = category_row.id
            ORDER BY recipe.ingredient_id
        LOOP
            category_capacity := LEAST(category_capacity,
                floor(GREATEST(0, COALESCE(
                    (balance->>recipe_row.ingredient_id::text)::numeric, 0))
                    / recipe_row.grams_per_unit));
        END LOOP;
        category_recommended := LEAST(category_prediction, category_capacity)::integer;
        IF category_row.id = category_id_value THEN
            target_recommended := category_recommended;
            EXIT;
        END IF;
        FOR recipe_row IN
            SELECT recipe.ingredient_id, recipe.grams_per_unit
            FROM public.recipes AS recipe
            WHERE recipe.bread_category_id = category_row.id
            ORDER BY recipe.ingredient_id
        LOOP
            ingredient_balance := COALESCE(
                (balance->>recipe_row.ingredient_id::text)::numeric, 0);
            balance := pg_catalog.jsonb_set(balance,
                ARRAY[recipe_row.ingredient_id::text],
                pg_catalog.to_jsonb(ingredient_balance -
                    recipe_row.grams_per_unit * category_recommended));
        END LOOP;
    END LOOP;
    IF target_recommended IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Unable to determine the current recommendation.';
    END IF;
    IF (p_selected_option = 'ACCEPT_RECOMMENDATION'
          AND p_final_selected_qty <> target_recommended)
       OR (p_selected_option = 'REDUCE'
          AND p_final_selected_qty >= target_recommended) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The selected option does not match the current recommendation.';
    END IF;

    INSERT INTO public.production_decisions (
        target_date, bread_category_id, prediction_id,
        predicted_units_sold, recommended_production, max_producible,
        final_selected_qty, selected_option, decision_reason,
        confirmed_by, confirmed_at
    ) VALUES (
        target_date_value, category_id_value, p_prediction_id,
        predicted_value, target_recommended, max_after_commitments::integer,
        p_final_selected_qty, p_selected_option, normalized_reason,
        p_actor_user_id, now()
    )
    ON CONFLICT (prediction_id) DO UPDATE SET
        predicted_units_sold = EXCLUDED.predicted_units_sold,
        recommended_production = EXCLUDED.recommended_production,
        max_producible = EXCLUDED.max_producible,
        final_selected_qty = EXCLUDED.final_selected_qty,
        selected_option = EXCLUDED.selected_option,
        decision_reason = EXCLUDED.decision_reason,
        confirmed_by = EXCLUDED.confirmed_by,
        confirmed_at = EXCLUDED.confirmed_at
    RETURNING id INTO decision_id_value;

    INSERT INTO public.system_logs (
        actor_user_id, event_type, entity_type, entity_id,
        outcome, severity, payload
    ) VALUES (
        p_actor_user_id,
        CASE WHEN existing_id IS NULL THEN 'PRODUCTION_CONFIRMED'
             ELSE 'PRODUCTION_REVISED' END,
        'production_decisions', decision_id_value,
        'SUCCESS', 'INFO',
        pg_catalog.jsonb_build_object(
            'target_date', target_date_value,
            'bread_category_id', category_id_value,
            'prediction_id', p_prediction_id,
            'previous_quantity', previous_quantity,
            'selected_quantity', p_final_selected_qty,
            'recommended_quantity', target_recommended
        )
    );
    RETURN decision_id_value;
END;
$$;

REVOKE ALL ON FUNCTION public.confirm_production_decision_with_audit(
    uuid, uuid, integer, text, text
) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.confirm_production_decision_with_audit(
    uuid, uuid, integer, text, text
) TO service_role;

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
       result.simulation_method,
       COALESCE(prediction.context_snapshot->>'forecastHorizon', 'NEXT_DAY') AS forecast_horizon
FROM public.daily_results AS result
JOIN public.daily_predictions AS prediction ON prediction.id = result.prediction_id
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

COMMIT;
