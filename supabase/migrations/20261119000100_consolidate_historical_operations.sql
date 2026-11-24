BEGIN;

-- Apply only after verifying the local backup manifest and artifact hashes.
-- The replay's 165 completed days and 384 models already have canonical
-- predictions, results, sales, model versions and evaluations. This migration
-- moves the remaining provenance and selection decisions before retiring the
-- three auxiliary tables. It never alters model creation timestamps.
ALTER TABLE public.ml_model_versions
  ADD COLUMN model_origin text NOT NULL DEFAULT 'STANDARD'
    CHECK (model_origin IN ('STANDARD', 'HISTORICAL_SIMULATION')),
  ADD COLUMN historical_source_reference text,
  ADD COLUMN historical_planning_date date,
  ADD COLUMN historical_selected_from_date date,
  ADD COLUMN historical_selection_reason text,
  ADD COLUMN historical_comparable_active_mae numeric,
  ADD COLUMN historical_holdout_fingerprint text,
  ADD COLUMN historical_holdout_metrics jsonb,
  ADD CONSTRAINT historical_model_metadata_check CHECK (
    (model_origin = 'STANDARD' AND historical_source_reference IS NULL
      AND historical_planning_date IS NULL
      AND historical_selected_from_date IS NULL
      AND historical_selection_reason IS NULL
      AND historical_comparable_active_mae IS NULL
      AND historical_holdout_fingerprint IS NULL
      AND historical_holdout_metrics IS NULL)
    OR (model_origin = 'HISTORICAL_SIMULATION'
      AND historical_source_reference IS NOT NULL
      AND historical_planning_date IS NOT NULL
      AND historical_holdout_fingerprint IS NOT NULL
      AND historical_holdout_metrics IS NOT NULL)
  );

DO $$
DECLARE run_row public.synthetic_experiment_runs%ROWTYPE;
  model_count integer; day_count integer; linked_results integer;
BEGIN
  IF (SELECT count(*) FROM public.synthetic_experiment_runs) <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one backed-up historical run';
  END IF;
  SELECT * INTO run_row FROM public.synthetic_experiment_runs LIMIT 1 FOR UPDATE;
  IF run_row.id <> '8c81cbd0-0350-55c1-aaf6-6dfa666f722f'::uuid
     OR run_row.run_key <> 'may-2026-synthetic-replay-v1'
     OR run_row.status <> 'COMPLETED'
     OR run_row.first_date <> DATE '2026-06-01'
     OR run_row.last_date <> DATE '2026-11-12' THEN
    RAISE EXCEPTION 'Historical run differs from verified backup; no tables dropped';
  END IF;
  SELECT count(*) INTO model_count FROM public.synthetic_experiment_models
    WHERE run_id = run_row.id;
  SELECT count(*) INTO day_count FROM public.synthetic_experiment_days
    WHERE run_id = run_row.id;
  IF model_count <> 384 OR day_count <> 165 THEN
    RAISE EXCEPTION 'Historical model/day count differs from verified backup';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.synthetic_experiment_models AS old
    LEFT JOIN public.ml_model_versions AS canonical
      ON canonical.id = old.model_version_id
    WHERE canonical.id IS NULL
       OR canonical.bread_category_id <> old.bread_category_id
       OR canonical.model_type <> old.model_type
       OR canonical.training_end <> old.training_end
       OR canonical.holdout_start <> old.holdout_start
       OR old.holdout_metrics IS NULL
       OR old.holdout_metrics->>'holdoutFingerprint' IS NULL
       OR NOT EXISTS (
         SELECT 1 FROM public.model_evaluations AS score
         WHERE score.model_version_id = old.model_version_id
           AND score.holdout_fingerprint =
             old.holdout_metrics->>'holdoutFingerprint'
           AND score.sample_count =
             (old.holdout_metrics->>'sampleCount')::integer
           AND abs(score.mae -
             (old.holdout_metrics->>'mae')::numeric) < 0.0001
       )
  ) THEN
    RAISE EXCEPTION 'Canonical model or evaluation does not match historical metadata';
  END IF;
  SELECT count(*) INTO linked_results FROM public.daily_results
    WHERE simulation_method = 'SYNTHETIC_HISTORICAL_REPLAY_V1'
      AND result_date BETWEEN run_row.first_date AND run_row.last_date;
  IF linked_results <> 1320 OR EXISTS (
    SELECT 1 FROM public.synthetic_experiment_days AS old
    WHERE old.run_id = run_row.id
      AND (SELECT count(*) FROM public.daily_results AS result
           WHERE result.result_date = old.replay_date
             AND result.simulation_method = 'SYNTHETIC_HISTORICAL_REPLAY_V1') <> 8
  ) THEN
    RAISE EXCEPTION 'Historical operation results are incomplete';
  END IF;
  IF (SELECT count(*) FROM public.production_decisions
      WHERE synthetic_experiment_run_id = run_row.id) <> 1320 OR EXISTS (
    SELECT 1 FROM public.production_decisions AS decision
    JOIN public.daily_predictions AS prediction
      ON prediction.id = decision.prediction_id
    WHERE decision.synthetic_experiment_run_id = run_row.id
      AND (prediction.context_snapshot->'syntheticExperiment'->>'runId'
             IS DISTINCT FROM run_row.id::text
        OR prediction.target_date <> decision.target_date
        OR prediction.bread_category_id <> decision.bread_category_id)
  ) THEN
    RAISE EXCEPTION 'Historical production links are incomplete';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.daily_results AS result
    JOIN public.daily_predictions AS prediction
      ON prediction.id = result.prediction_id
    LEFT JOIN public.daily_sales_records AS sale
      ON sale.source_daily_result_id = result.id
     AND sale.data_origin = 'SIMULATION_GENERATED'
     AND sale.sales_date = result.result_date
     AND sale.bread_category_id = result.bread_category_id
     AND sale.units_sold = result.units_sold
     AND sale.is_validated = true
    WHERE result.simulation_method = 'SYNTHETIC_HISTORICAL_REPLAY_V1'
      AND (sale.id IS NULL OR prediction.bread_category_id <> result.bread_category_id
        OR prediction.target_date <> result.result_date)
  ) THEN
    RAISE EXCEPTION 'A completed simulation is missing its matching prediction or sale';
  END IF;

  -- Existing audit storage preserves source settings and each day's synthetic
  -- weather/progress metadata. Operational predictions/results remain untouched.
  INSERT INTO public.system_logs
    (event_type, entity_type, entity_id, outcome, severity, payload)
  SELECT 'HISTORICAL_OPERATION_CONSOLIDATION', 'historical_operation',
    run_row.id, 'SUCCESS', 'INFO',
    pg_catalog.jsonb_build_object(
      'sourceRun', pg_catalog.to_jsonb(run_row),
      'days', (SELECT pg_catalog.jsonb_agg(pg_catalog.to_jsonb(day)
                 ORDER BY day.replay_date)
               FROM public.synthetic_experiment_days AS day
               WHERE day.run_id = run_row.id),
      'originalModelCount', model_count,
      'originalResultCount', linked_results,
      'backupManifestSha256',
        '97464860db68d9551478b2f852f0a7265cc793d93e426769f6d29848181da519') ;
END;
$$;

UPDATE public.ml_model_versions AS canonical SET
  model_origin = 'HISTORICAL_SIMULATION',
  historical_source_reference = old.run_id::text,
  historical_planning_date = old.trained_on,
  historical_selected_from_date = old.activated_for_date,
  historical_selection_reason = old.activation_reason,
  historical_comparable_active_mae = old.comparable_active_mae,
  historical_holdout_fingerprint = old.holdout_metrics->>'holdoutFingerprint',
  historical_holdout_metrics = old.holdout_metrics
FROM public.synthetic_experiment_models AS old
WHERE canonical.id = old.model_version_id;

DO $$ BEGIN
  IF (SELECT count(*) FROM public.ml_model_versions
      WHERE model_origin = 'HISTORICAL_SIMULATION') <> 384 THEN
    RAISE EXCEPTION 'Model provenance transfer incomplete';
  END IF;
  IF EXISTS (SELECT 1 FROM public.daily_predictions AS prediction
      JOIN public.synthetic_experiment_models AS old
        ON old.model_version_id = prediction.model_version_id
      JOIN public.ml_model_versions AS canonical ON canonical.id = old.model_version_id
      WHERE canonical.model_origin <> 'HISTORICAL_SIMULATION') THEN
    RAISE EXCEPTION 'A historical prediction lost its model link';
  END IF;
END $$;

DROP TRIGGER prevent_experiment_model_activation ON public.ml_model_versions;
DROP FUNCTION public.prevent_experiment_model_activation();
CREATE FUNCTION public.prevent_historical_model_activation()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
     AND OLD.model_origin = 'HISTORICAL_SIMULATION' THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Historical simulation models cannot enter the current model lifecycle.';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER prevent_historical_model_activation
BEFORE UPDATE OF lifecycle_status ON public.ml_model_versions
FOR EACH ROW EXECUTE FUNCTION public.prevent_historical_model_activation();

-- The existing category-deletion guard counts all canonical models. Its
-- separate experimentModels key is obsolete after provenance transfer.
CREATE OR REPLACE FUNCTION public.category_lifecycle_status(p_category_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE result jsonb := '{}'::jsonb; item record;
  bakery_day date; pending_decisions integer; pending_predictions integer;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.bread_categories WHERE id = p_category_id) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'Category not found.';
  END IF;
  SELECT (now() AT TIME ZONE timezone)::date INTO bakery_day
    FROM public.bakery_settings WHERE singleton_guard = true;
  IF bakery_day IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'Bakery date is unavailable.';
  END IF;
  FOR item IN SELECT * FROM (VALUES
    ('recipes', (SELECT count(*) FROM public.recipes WHERE bread_category_id = p_category_id)),
    ('models', (SELECT count(*) FROM public.ml_model_versions WHERE bread_category_id = p_category_id)),
    ('predictions', (SELECT count(*) FROM public.daily_predictions WHERE bread_category_id = p_category_id)),
    ('decisions', (SELECT count(*) FROM public.production_decisions WHERE bread_category_id = p_category_id)),
    ('production', (SELECT count(*) FROM public.daily_production WHERE bread_category_id = p_category_id)),
    ('results', (SELECT count(*) FROM public.daily_results WHERE bread_category_id = p_category_id)),
    ('sales', (SELECT count(*) FROM public.daily_sales_records WHERE bread_category_id = p_category_id)),
    ('simulationBaselines', (SELECT count(*) FROM public.simulation_baselines WHERE bread_category_id = p_category_id)),
    ('settingsReferences', (SELECT count(*) FROM public.system_settings
      WHERE setting_key = 'prediction.context_rules'
        AND (setting_value->'baseQuantities') ? p_category_id::text))
  ) AS counts(name, amount) LOOP
    result := pg_catalog.jsonb_set(result, ARRAY[item.name], pg_catalog.to_jsonb(item.amount));
  END LOOP;
  SELECT count(*) INTO pending_decisions FROM public.production_decisions AS decision
    WHERE decision.bread_category_id = p_category_id
      AND NOT EXISTS (SELECT 1 FROM public.daily_production AS production
        WHERE production.production_decision_id = decision.id);
  SELECT count(*) INTO pending_predictions FROM public.daily_predictions AS prediction
    WHERE prediction.bread_category_id = p_category_id
      AND prediction.target_date >= bakery_day
      AND NOT EXISTS (SELECT 1 FROM public.daily_results AS result
        WHERE result.prediction_id = prediction.id);
  RETURN result || pg_catalog.jsonb_build_object(
    'pendingDecisions', pending_decisions,
    'pendingPredictions', pending_predictions);
END;
$$;

-- Retire only the replay-specific write/reset RPCs. Normal production and POS
-- RPCs, canonical records, audit history and artifacts remain intact.
DROP FUNCTION public.reset_prior_demo_experiment(text);
DROP FUNCTION public.receive_synthetic_replay_batch(uuid,uuid,date,uuid,numeric,numeric,uuid);
DROP FUNCTION public.save_synthetic_replay_predictions(uuid,uuid,date,jsonb);
DROP FUNCTION public.confirm_synthetic_replay_plan(uuid,uuid,date);
DROP FUNCTION public.complete_synthetic_replay_day(uuid,uuid,date,text,text);
ALTER TABLE public.production_decisions DROP COLUMN synthetic_experiment_run_id;
DROP TABLE public.synthetic_experiment_models;
DROP TABLE public.synthetic_experiment_days;
DROP TABLE public.synthetic_experiment_runs;

COMMIT;
