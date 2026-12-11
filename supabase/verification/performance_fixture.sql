-- Synthetic workload for the marked local database only. This is not a migration.
BEGIN;
SELECT set_config('sb_perf.actor', :'actor', true);
SELECT set_config('sb_perf.action', :'action', true);
SELECT set_config('sb_perf.date', :'date', true);

DO $fixture$
DECLARE
  actor uuid := current_setting('sb_perf.actor')::uuid;
  action text := current_setting('sb_perf.action');
  day date;
  year_number integer;
BEGIN
  IF to_regclass('public.smart_bakery_integration_database') IS NULL THEN
    RAISE EXCEPTION 'Dedicated local integration marker required';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('smart-bakery-performance-fixture'));
  IF EXISTS (SELECT FROM public.bread_categories WHERE name !~ '^PERF Bread [0-9]+$')
     OR EXISTS (SELECT FROM public.ingredients WHERE name !~ '^PERF Ingredient [0-9]+$')
     OR EXISTS (SELECT FROM public.user_profiles WHERE user_id <> actor)
     OR EXISTS (SELECT FROM public.daily_results r JOIN public.bread_categories c
                ON c.id = r.bread_category_id WHERE c.name !~ '^PERF Bread [0-9]+$')
     OR EXISTS (SELECT FROM public.ml_model_versions)
     OR EXISTS (SELECT FROM public.fcm_tokens) THEN
    RAISE EXCEPTION 'The performance database contains data outside this fixture';
  END IF;
  SELECT (statement_timestamp() AT TIME ZONE timezone)::date INTO STRICT day
    FROM public.bakery_settings WHERE singleton_guard;
  IF day <> current_setting('sb_perf.date')::date THEN
    RAISE EXCEPTION 'Bakery date changed during the benchmark';
  END IF;
  IF action = 'seed' THEN
    IF EXISTS (SELECT FROM public.bread_categories) THEN
      IF (SELECT count(*) FROM public.daily_results WHERE result_date BETWEEN day - 7 AND day - 1) <> 140
         OR (SELECT count(*) FROM public.daily_sales_records WHERE sales_date BETWEEN day - 365 AND day - 1) <> 7300 THEN
        RAISE EXCEPTION 'Fixture dates or counts changed. Use a fresh isolated performance database';
      END IF;
      DELETE FROM public.notification_deliveries WHERE notification_id IN
        (SELECT id FROM public.notifications WHERE recipient_user_id = actor
         AND title !~ '^Performance notification [0-9]+$');
      DELETE FROM public.notifications WHERE recipient_user_id = actor
        AND title !~ '^Performance notification [0-9]+$';
      RETURN;
    END IF;
    IF EXISTS (SELECT FROM public.daily_results) OR EXISTS (SELECT FROM public.daily_sales_records)
       OR EXISTS (SELECT FROM public.weather_records) OR EXISTS (SELECT FROM public.calendar_events)
       OR EXISTS (SELECT FROM public.kl_holiday_syncs) THEN
      RAISE EXCEPTION 'The performance fixture requires an unused local database';
    END IF;
    INSERT INTO public.user_profiles(user_id, full_name, role)
      VALUES (actor, 'Performance test manager', 'BAKERY_MANAGER') ON CONFLICT (user_id) DO NOTHING;
    UPDATE public.bakery_settings SET opens_at = '06:00', closes_at = '18:00'
      WHERE singleton_guard;
    UPDATE public.bread_cutoff_control SET first_result_date = day WHERE singleton_guard;
    INSERT INTO public.bread_categories(name, display_order, is_active, selling_price)
      SELECT 'PERF Bread ' || n, n, true, 3.50 FROM generate_series(1,20) n;
    INSERT INTO public.ingredients(name, unit, unit_cost, reorder_threshold)
      SELECT 'PERF Ingredient ' || n, 'KG', 4 + n % 8, 2000 FROM generate_series(1,24) n;
    INSERT INTO public.inventory(ingredient_id, quantity_grams)
      SELECT id, 200000 FROM public.ingredients;
    INSERT INTO public.inventory_batches(ingredient_id, received_date, expiry_date,
        initial_quantity_grams, remaining_quantity_grams, unit_cost, status)
      SELECT id, day - n, day + 30 - n, 100000, 100000, unit_cost, 'ACTIVE'
      FROM public.ingredients CROSS JOIN generate_series(1,2) n;
    INSERT INTO public.recipes(bread_category_id, ingredient_id, grams_per_unit)
      SELECT c.id, i.id, amount FROM public.bread_categories c
      CROSS JOIN LATERAL (VALUES (1,50), (2,6), (3,8), (4,2), (4 + c.display_order,15)) v(n,amount)
      JOIN public.ingredients i ON i.name = 'PERF Ingredient ' || v.n;
    INSERT INTO public.simulation_baselines(bread_category_id, base_demand, baseline_source, configured_by)
      SELECT id, 53 + display_order % 12, 'MANUAL', actor FROM public.bread_categories;
    INSERT INTO public.weather_records(weather_date, condition) VALUES (day + 1, 'CLEAR');
    FOR year_number IN SELECT DISTINCT extract(year FROM value)::integer
        FROM (VALUES (day), (day + 1)) d(value) LOOP
      INSERT INTO public.calendar_events(event_date, event_type, event_name, provider, state_code,
          provider_source_reference, subject_to_change, is_current)
        VALUES (make_date(year_number, 1, 1), 'PUBLIC_HOLIDAY', 'Performance calendar fixture',
                'MALAYSIA_HOLIDAY_API', 'KUL', 'https://example.invalid/performance-calendar', false, true);
      INSERT INTO public.kl_holiday_syncs(holiday_year, provider_source_reference, published_event_count,
          last_successful_at, refresh_after)
        VALUES (year_number, 'https://example.invalid/performance-calendar', 1, now(), now() + interval '1 day');
    END LOOP;
    INSERT INTO public.system_settings(setting_key, setting_value, data_type, description, updated_by)
      VALUES ('prediction.low_confidence_threshold', '60', 'NUMERIC', 'Performance fixture', actor),
        ('prediction.context_rules', '{
          "baseQuantities":{},
          "weekdayFactors":{"MONDAY":1,"TUESDAY":1,"WEDNESDAY":1,"THURSDAY":1,"FRIDAY":1,"SATURDAY":1.1,"SUNDAY":1.1},
          "monsoonMonths":[],"monsoonFactor":1,"otherSeasonFactor":1,
          "weatherFactors":{"CLEAR":1,"CLOUDY":1,"RAIN":0.95,"STORM":0.9,"OTHER":1},
          "weatherFallbackFactor":1,"holidayFactor":1.05,"nonHolidayFactor":1,
          "calendarVerifiedThrough":null,"allowCalendarFallback":true
        }', 'JSON', 'Performance fixture', actor)
      ON CONFLICT (setting_key) DO UPDATE SET setting_value = EXCLUDED.setting_value, updated_by = actor;
    INSERT INTO public.daily_sales_records(sales_date,bread_category_id,units_sold,data_origin,
        is_validated,external_source_reference)
      SELECT day - n, c.id, 48 + (n * 7 + c.display_order * 3 + n / 7) % 23,
             'IMPORTED_HISTORICAL', true, 'PERF-' || c.id || '-' || n
      FROM public.bread_categories c CROSS JOIN generate_series(8,365) n;
    INSERT INTO public.daily_predictions(target_date,bread_category_id,predicted_units_sold,prediction_mode,context_snapshot)
      SELECT day - n, c.id, 65, 'COLD_START', jsonb_build_object('calendarEventIds',
        (SELECT coalesce(jsonb_agg(e.id), '[]') FROM public.calendar_events e
         WHERE e.event_date = day - n AND e.is_current))
      FROM public.bread_categories c CROSS JOIN generate_series(0,7) n;
    INSERT INTO public.production_decisions(target_date,bread_category_id,prediction_id,predicted_units_sold,
        recommended_production,max_producible,final_selected_qty,selected_option,confirmed_by)
      SELECT p.target_date,p.bread_category_id,p.id,65,65,100,65,'ACCEPT_RECOMMENDATION',actor
      FROM public.daily_predictions p;
    INSERT INTO public.daily_production(production_date,bread_category_id,production_decision_id,recommended_qty,actual_produced)
      SELECT target_date,bread_category_id,id,65,65 FROM public.production_decisions WHERE target_date < day;
    INSERT INTO public.daily_results(result_date,bread_category_id,prediction_id,daily_production_id,
        predicted_units_sold,produced,units_sold,lost_sales,remaining_unallocated_leftover,revenue,ingredient_cost)
      SELECT d.production_date,d.bread_category_id,p.id,d.id,65,65,63,0,2,220.50,30
      FROM public.daily_production d
      JOIN public.production_decisions decision ON decision.id = d.production_decision_id
      JOIN public.daily_predictions p ON p.id = decision.prediction_id;
    INSERT INTO public.daily_sales_records(sales_date,bread_category_id,units_sold,data_origin,is_validated,source_daily_result_id)
      SELECT result_date,bread_category_id,units_sold,'SIMULATION_GENERATED',true,id FROM public.daily_results;
    INSERT INTO public.notifications(recipient_user_id,notification_type,severity,title,message)
      SELECT actor,'LOW_STOCK','INFO','Performance notification ' || n,'Local test notification'
      FROM generate_series(1,60) n;
  ELSIF action = 'prediction' THEN
    DELETE FROM public.daily_predictions WHERE target_date = day + 1;
  ELSIF action = 'planning' THEN
    INSERT INTO public.daily_predictions(target_date,bread_category_id,predicted_units_sold,prediction_mode,context_snapshot)
      SELECT day + 1, c.id, 65, 'COLD_START', jsonb_build_object('calendarEventIds',
        (SELECT coalesce(jsonb_agg(e.id), '[]') FROM public.calendar_events e
         WHERE e.event_date = day + 1 AND e.is_current))
      FROM public.bread_categories c
      WHERE NOT EXISTS (SELECT FROM public.daily_predictions p
        WHERE p.target_date = day + 1 AND p.bread_category_id = c.id);
  ELSIF action = 'pos' THEN
    DELETE FROM public.daily_sales_records WHERE sales_date = day AND data_origin = 'SIMULATION_GENERATED';
    DELETE FROM public.sales_transactions WHERE daily_result_id IN
      (SELECT id FROM public.daily_results WHERE result_date = day);
    DELETE FROM public.daily_results WHERE result_date = day;
    DELETE FROM public.daily_production WHERE production_date = day;
    DELETE FROM public.inventory_log WHERE effective_date = day AND reason = 'PRODUCTION_DEDUCTION';
    UPDATE public.inventory_batches SET remaining_quantity_grams = initial_quantity_grams, status = 'ACTIVE';
    UPDATE public.inventory SET quantity_grams = 200000;
  ELSE
    RAISE EXCEPTION 'Unknown performance fixture action';
  END IF;
END;
$fixture$;
COMMIT;
