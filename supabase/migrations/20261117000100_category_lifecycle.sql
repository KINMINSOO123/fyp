BEGIN;

CREATE OR REPLACE FUNCTION public.category_lifecycle_status(p_category_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    result jsonb := '{}'::jsonb;
    item record;
    bakery_day date;
    pending_decisions integer;
    pending_predictions integer;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.bread_categories WHERE id = p_category_id) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'Category not found.';
    END IF;
    SELECT (now() AT TIME ZONE timezone)::date INTO bakery_day
    FROM public.bakery_settings WHERE singleton_guard = true;
    IF bakery_day IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'Bakery date is unavailable.';
    END IF;
    -- All direct category references, including recipe and experiment history.
    FOR item IN SELECT * FROM (VALUES
        ('recipes', (SELECT count(*) FROM public.recipes WHERE bread_category_id = p_category_id)),
        ('models', (SELECT count(*) FROM public.ml_model_versions WHERE bread_category_id = p_category_id)),
        ('predictions', (SELECT count(*) FROM public.daily_predictions WHERE bread_category_id = p_category_id)),
        ('decisions', (SELECT count(*) FROM public.production_decisions WHERE bread_category_id = p_category_id)),
        ('production', (SELECT count(*) FROM public.daily_production WHERE bread_category_id = p_category_id)),
        ('results', (SELECT count(*) FROM public.daily_results WHERE bread_category_id = p_category_id)),
        ('sales', (SELECT count(*) FROM public.daily_sales_records WHERE bread_category_id = p_category_id)),
        ('simulationBaselines', (SELECT count(*) FROM public.simulation_baselines WHERE bread_category_id = p_category_id)),
        ('experimentModels', (SELECT count(*) FROM public.synthetic_experiment_models WHERE bread_category_id = p_category_id)),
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

CREATE OR REPLACE FUNCTION public.delete_unused_category_with_audit(
    p_actor_user_id uuid, p_category_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    blockers jsonb;
    item record;
BEGIN
    PERFORM 1 FROM public.user_profiles WHERE user_id = p_actor_user_id
      AND role = 'SYSTEM_ADMINISTRATOR' AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = '42501',
      MESSAGE = 'An active administrator is required.'; END IF;
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('smart-bakery-inventory-master', 0));
    PERFORM 1 FROM public.bread_categories WHERE id = p_category_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = 'P0002',
      MESSAGE = 'Category not found.'; END IF;
    blockers := public.category_lifecycle_status(p_category_id);
    FOR item IN SELECT value FROM pg_catalog.jsonb_each_text(blockers) LOOP
        IF item.value::integer > 0 THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001',
              MESSAGE = 'Category has dependent records; deactivate it instead.';
        END IF;
    END LOOP;
    DELETE FROM public.bread_categories WHERE id = p_category_id;
    INSERT INTO public.system_logs
        (actor_user_id, event_type, entity_type, entity_id, outcome, severity, payload)
    VALUES (p_actor_user_id, 'DELETE_UNUSED_CATEGORY', 'bread_categories',
        p_category_id, 'SUCCESS', 'INFO', blockers);
    RETURN pg_catalog.jsonb_build_object('id', p_category_id, 'deleted', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_pending_category_deactivation()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE
    blockers jsonb;
BEGIN
    IF OLD.is_active AND NOT NEW.is_active THEN
        blockers := public.category_lifecycle_status(OLD.id);
        IF (blockers->>'pendingDecisions')::integer > 0 THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001',
              MESSAGE = 'Complete outstanding production decisions before deactivating this category.';
        END IF;
        IF (blockers->>'pendingPredictions')::integer > 0 THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001',
              MESSAGE = 'Today or tomorrow has a saved prediction awaiting POS; keep this category active.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_pending_category_deactivation ON public.bread_categories;
CREATE TRIGGER guard_pending_category_deactivation
BEFORE UPDATE OF is_active ON public.bread_categories
FOR EACH ROW EXECUTE FUNCTION public.guard_pending_category_deactivation();

REVOKE ALL ON FUNCTION public.category_lifecycle_status(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.delete_unused_category_with_audit(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.category_lifecycle_status(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_unused_category_with_audit(uuid, uuid) TO service_role;
COMMIT;
