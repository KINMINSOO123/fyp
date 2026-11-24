BEGIN;

CREATE OR REPLACE FUNCTION public.reset_prior_demo_experiment(p_manifest_sha256 text)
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


COMMIT;
