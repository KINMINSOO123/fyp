BEGIN;
SELECT set_config('smart_bakery.test_case', :'case_id', true);

-- Compare complete row contents as well as counts after rejected operations.
CREATE FUNCTION pg_temp.operational_snapshot() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.inventory t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.inventory_batches t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.inventory_log t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.daily_predictions t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.production_decisions t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.daily_production t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.daily_results t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.sales_transactions t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.daily_sales_records t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.donations t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.waste_records t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY request_id) FROM public.leftover_allocation_requests t),
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM public.system_logs t)
  );
$$;

DO $test$
DECLARE
  test_id text := current_setting('smart_bakery.test_case');
  manager uuid := gen_random_uuid();
  category uuid := gen_random_uuid();
  ingredient uuid := gen_random_uuid();
  early uuid := gen_random_uuid();
  late uuid := gen_random_uuid();
  expired uuid := gen_random_uuid();
  future_batch uuid := gen_random_uuid();
  charity uuid := gen_random_uuid();
  prediction uuid;
  result_id uuid;
  business_day date;
  test_year integer;
  late_grams integer := CASE WHEN test_id = 'SB-DB-02' THEN 100 ELSE 600 END;
  observed text := to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
  weather jsonb;
  before_call jsonb;
BEGIN
  IF current_database() <> 'postgres'
    OR to_regclass('public.smart_bakery_integration_database') IS NULL
    OR EXISTS (SELECT 1 FROM public.bread_categories)
    OR EXISTS (SELECT 1 FROM public.user_profiles)
    OR EXISTS (SELECT 1 FROM public.ingredients)
    OR EXISTS (SELECT 1 FROM public.daily_results) THEN
    RAISE EXCEPTION 'An empty dedicated Smart Bakery integration database is required';
  END IF;

  SELECT (now() AT TIME ZONE timezone)::date INTO STRICT business_day
    FROM public.bakery_settings WHERE singleton_guard;
  test_year := extract(year FROM business_day);
  weather := jsonb_build_object('condition', 'CLEAR', 'provider', 'OPENWEATHER_CURRENT',
    'providerTimestamp', observed, 'fetchedAt', observed,
    'location', jsonb_build_object('latitude', 3.14, 'longitude', 101.69),
    'requestedLocation', jsonb_build_object('latitude', 3.14, 'longitude', 101.69));

  INSERT INTO auth.users (id, email) VALUES (manager, 'integration@example.invalid');
  INSERT INTO public.user_profiles (user_id, full_name, role)
    VALUES (manager, 'Integration manager', 'BAKERY_MANAGER');
  INSERT INTO public.bread_categories (id, name, display_order, is_active, selling_price)
    VALUES (category, 'Integration bun', 1, true, 3);
  INSERT INTO public.ingredients (id, name, unit, unit_cost)
    VALUES (ingredient, 'Integration flour', 'KG', 99);
  INSERT INTO public.inventory (ingredient_id, quantity_grams)
    VALUES (ingredient, 2300 + late_grams);
  INSERT INTO public.inventory_batches (id, ingredient_id, received_date,
    expiry_date, initial_quantity_grams, remaining_quantity_grams, unit_cost, status)
  VALUES
    (early, ingredient, business_day - 2, business_day, 300, 300, 4, 'ACTIVE'),
    (late, ingredient, business_day - 3, business_day + 4, late_grams, late_grams, 8, 'ACTIVE'),
    (expired, ingredient, business_day - 4, business_day - 1, 1000, 1000, 50, 'ACTIVE'),
    (future_batch, ingredient, business_day + 1, business_day + 3, 1000, 1000, 50, 'ACTIVE');
  INSERT INTO public.recipes (bread_category_id, ingredient_id, grams_per_unit)
    VALUES (category, ingredient, 50);
  INSERT INTO public.daily_predictions
    (target_date, bread_category_id, predicted_units_sold, prediction_mode, context_snapshot)
    VALUES (business_day, category, 10, 'COLD_START',
      jsonb_build_object('calendarEventIds', '[]'::jsonb))
    RETURNING id INTO prediction;
  INSERT INTO public.production_decisions
    (target_date, bread_category_id, prediction_id, predicted_units_sold,
     recommended_production, max_producible, final_selected_qty, selected_option, confirmed_by)
    VALUES (business_day, category, prediction, 10, 10, 10, 10,
            'ACCEPT_RECOMMENDATION', manager);

  INSERT INTO public.simulation_baselines (bread_category_id, base_demand, baseline_source, configured_by)
    VALUES (category, 6, 'MANUAL', manager)
    ON CONFLICT (bread_category_id) DO UPDATE
      SET base_demand = 6, baseline_source = 'MANUAL', configured_by = manager;
  UPDATE public.simulation_scenarios SET variation_max_pct = 0,
    weekday_factors = '{"MONDAY":1,"TUESDAY":1,"WEDNESDAY":1,"THURSDAY":1,"FRIDAY":1,"SATURDAY":1,"SUNDAY":1}',
    weather_factors = '{"CLEAR":1,"CLOUDY":1,"RAIN":1,"STORM":1,"OTHER":1,"NEUTRAL":1}',
    holiday_factor = 1, non_holiday_factor = 1 WHERE singleton_guard;
  INSERT INTO public.calendar_events (event_date, event_type, event_name, provider,
    state_code, provider_source_reference, subject_to_change, is_current)
    VALUES (CASE WHEN business_day = make_date(test_year, 1, 1)
                 THEN business_day + 1 ELSE make_date(test_year, 1, 1) END,
            'PUBLIC_HOLIDAY', 'Integration calendar fixture',
            'MALAYSIA_HOLIDAY_API', 'KUL', 'https://example.invalid/calendar', false, true);
  INSERT INTO public.kl_holiday_syncs (holiday_year, provider_source_reference,
    published_event_count, last_successful_at, refresh_after)
    VALUES (test_year, 'https://example.invalid/calendar', 1, now(), now() + interval '1 day');

  -- Read snapshots as the test database owner. Exercise each RPC as service_role.
  IF test_id = 'SB-DB-02' THEN
    before_call := pg_temp.operational_snapshot();
    BEGIN
      SET LOCAL ROLE service_role;
      PERFORM public.complete_pos_simulation_v3(manager, business_day, weather);
      RAISE EXCEPTION 'POS unexpectedly accepted 400 eligible grams for a 500 g plan';
    EXCEPTION WHEN SQLSTATE 'P1003' THEN
      IF SQLERRM <> 'Confirmed production exceeds valid shared ingredient stock.' THEN RAISE; END IF;
    END;
    IF pg_temp.operational_snapshot() IS DISTINCT FROM before_call THEN
      RAISE EXCEPTION 'Insufficient stock changed stored state';
    END IF;
  ELSE
    SET LOCAL ROLE service_role;
    PERFORM public.complete_pos_simulation_v3(manager, business_day, weather);
    RESET ROLE;

    SELECT id INTO STRICT result_id FROM public.daily_results
      WHERE bread_category_id = category AND result_date = business_day
        AND produced = 10 AND units_sold = 6 AND leftover = 4
        AND ingredient_cost = 2.80 AND simulation_method = 'INDEPENDENT_CURRENT_WEATHER_V3';
    IF (SELECT quantity_grams FROM public.inventory WHERE ingredient_id = ingredient) <> 2400
      OR (SELECT remaining_quantity_grams FROM public.inventory_batches WHERE id = early) <> 0
      OR (SELECT status FROM public.inventory_batches WHERE id = early) <> 'DEPLETED'
      OR (SELECT remaining_quantity_grams FROM public.inventory_batches WHERE id = late) <> 400
      OR (SELECT count(*) FROM public.inventory_batches
          WHERE id IN (expired, future_batch) AND remaining_quantity_grams = 1000) <> 2
      OR (SELECT count(*) FROM public.inventory_log) <> 2
      OR (SELECT count(*) FROM public.inventory_log WHERE reason = 'PRODUCTION_DEDUCTION'
          AND ((batch_id = early AND change_grams = -300) OR
               (batch_id = late AND change_grams = -200))) <> 2
      OR (SELECT count(*) FROM public.daily_production WHERE actual_produced = 10) <> 1
      OR (SELECT count(*) FROM public.daily_results) <> 1
      OR (SELECT count(*) FROM public.daily_sales_records
          WHERE source_daily_result_id = result_id AND units_sold = 6 AND is_validated) <> 1
      OR (SELECT count(*) FROM public.daily_sales_records) <> 1
      OR (SELECT sum(quantity) FROM public.sales_transactions WHERE daily_result_id = result_id)
        IS DISTINCT FROM 6::bigint THEN
      RAISE EXCEPTION 'FEFO, inventory, production or sales results differ from the fixture';
    END IF;

    IF test_id = 'SB-DB-03' THEN
      before_call := pg_temp.operational_snapshot();
      BEGIN
        SET LOCAL ROLE service_role;
        PERFORM public.complete_pos_simulation_v3(manager, business_day, weather);
        RAISE EXCEPTION 'Duplicate POS request unexpectedly succeeded';
      EXCEPTION WHEN SQLSTATE 'P1001' THEN NULL;
      END;
      IF pg_temp.operational_snapshot() IS DISTINCT FROM before_call THEN
        RAISE EXCEPTION 'Duplicate POS request changed stored state';
      END IF;
    ELSIF test_id = 'SB-DB-04' THEN
      INSERT INTO public.charity_partners (id, name, is_active)
        VALUES (charity, 'Integration charity', true);
      SET LOCAL ROLE service_role;
      PERFORM public.allocate_leftover_with_audit(
        manager, 'DONATE', result_id, 2, charity, NULL, NULL, true, gen_random_uuid());
      RESET ROLE;
      IF (SELECT remaining_unallocated_leftover FROM public.daily_results WHERE id = result_id) <> 2 THEN
        RAISE EXCEPTION 'Donation did not leave two units';
      END IF;
      SET LOCAL ROLE service_role;
      PERFORM public.allocate_structured_waste_with_audit(
        manager, result_id, 1, 'DAMAGED', 'Integration note', gen_random_uuid());
      RESET ROLE;
      IF (SELECT remaining_unallocated_leftover FROM public.daily_results WHERE id = result_id) <> 1
        OR (SELECT count(*) FROM public.donations WHERE daily_result_id = result_id
            AND quantity = 2 AND status = 'COMPLETED' AND completed_by = manager
            AND completed_at IS NOT NULL AND charity_partner_id = charity) <> 1
        OR (SELECT count(*) FROM public.waste_records WHERE daily_result_id = result_id
            AND quantity = 1 AND reason_code = 'DAMAGED' AND notes = 'Integration note') <> 1
        OR (SELECT count(*) FROM public.donations) <> 1
        OR (SELECT count(*) FROM public.waste_records) <> 1
        OR (SELECT count(*) FROM public.leftover_allocation_requests) <> 2
        OR (SELECT quantity_grams FROM public.inventory WHERE ingredient_id = ingredient) <> 2400
        OR (SELECT count(*) FROM public.inventory_log) <> 2 THEN
        RAISE EXCEPTION 'Disposal and donation did not reconcile 4 = 2 + 1 + 1';
      END IF;
      before_call := pg_temp.operational_snapshot();
      BEGIN
        SET LOCAL ROLE service_role;
        PERFORM public.allocate_leftover_with_audit(
          manager, 'DONATE', result_id, 2, charity, NULL, NULL, true, gen_random_uuid());
        RAISE EXCEPTION 'Donation unexpectedly exceeded the leftover balance';
      EXCEPTION WHEN SQLSTATE 'P1003' THEN NULL;
      END;
      IF pg_temp.operational_snapshot() IS DISTINCT FROM before_call THEN
        RAISE EXCEPTION 'Rejected donation changed stored state';
      END IF;
      BEGIN
        SET LOCAL ROLE service_role;
        PERFORM public.allocate_structured_waste_with_audit(
          manager, result_id, 2, 'DAMAGED', NULL, gen_random_uuid());
        RAISE EXCEPTION 'Disposal unexpectedly exceeded the leftover balance';
      EXCEPTION WHEN SQLSTATE 'P1003' THEN NULL;
      END;
      IF pg_temp.operational_snapshot() IS DISTINCT FROM before_call THEN
        RAISE EXCEPTION 'Rejected disposal changed stored state';
      END IF;
    END IF;
  END IF;
END;
$test$;
ROLLBACK;
SELECT 'PASS ' || :'case_id';
