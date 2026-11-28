BEGIN;

CREATE FUNCTION public.confirm_production_batch_with_audit(
    p_actor_user_id uuid, p_date date, p_selections jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    selection record;
    shortage record;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles
        WHERE user_id = p_actor_user_id AND role = 'BAKERY_MANAGER'
          AND account_status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Bakery Manager permission is required.';
    END IF;
    IF p_date IS NULL OR coalesce(jsonb_typeof(p_selections), '') <> 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid bulk selection.';
    END IF;
    IF jsonb_array_length(p_selections) NOT BETWEEN 1 AND 100 THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid bulk selection.';
    END IF;

    -- Use the same locks and order as individual confirmation and inventory changes.
    PERFORM pg_advisory_xact_lock(hashtextextended('smart-bakery-inventory-master', 0));
    PERFORM pg_advisory_xact_lock(hashtextextended('smart-bakery-production:' || p_date::text, 0));

    IF EXISTS (
        SELECT 1
        FROM jsonb_to_recordset(p_selections) AS item("predictionId" uuid, quantity integer)
        LEFT JOIN public.daily_predictions AS prediction
          ON prediction.id = item."predictionId" AND prediction.target_date = p_date
        LEFT JOIN public.bread_categories AS category
          ON category.id = prediction.bread_category_id AND category.is_active
        WHERE category.id IS NULL OR item.quantity IS NULL OR item.quantity <= 0
          OR item.quantity <> prediction.predicted_units_sold
          OR EXISTS (SELECT 1 FROM public.production_decisions AS decision
                     WHERE decision.prediction_id = prediction.id)
    ) OR (
        SELECT count(DISTINCT item."predictionId")
        FROM jsonb_to_recordset(p_selections) AS item("predictionId" uuid, quantity integer)
    ) <> jsonb_array_length(p_selections) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The selected plans changed. Refresh and review them before confirming.';
    END IF;

    WITH commitments AS (
        SELECT prediction.bread_category_id, item.quantity
        FROM jsonb_to_recordset(p_selections) AS item("predictionId" uuid, quantity integer)
        JOIN public.daily_predictions AS prediction ON prediction.id = item."predictionId"
        UNION ALL
        SELECT decision.bread_category_id, decision.final_selected_qty
        FROM public.production_decisions AS decision
        WHERE decision.target_date = p_date AND NOT EXISTS (
            SELECT 1 FROM public.daily_production AS production
            WHERE production.production_decision_id = decision.id
        )
    ), required AS (
        SELECT recipe.ingredient_id, sum(recipe.grams_per_unit * commitments.quantity) AS grams
        FROM commitments JOIN public.recipes AS recipe USING (bread_category_id)
        GROUP BY recipe.ingredient_id
    ), stock AS (
        SELECT batch.ingredient_id, sum(batch.remaining_quantity_grams) AS grams
        FROM public.inventory_batches AS batch
        WHERE batch.status = 'ACTIVE' AND batch.received_date <= p_date
          AND batch.expiry_date >= p_date AND batch.remaining_quantity_grams > 0
        GROUP BY batch.ingredient_id
    )
    SELECT ingredient.name, required.grams - coalesce(stock.grams, 0) AS missing_grams
    INTO shortage
    FROM required JOIN public.ingredients AS ingredient ON ingredient.id = required.ingredient_id
    LEFT JOIN stock ON stock.ingredient_id = required.ingredient_id
    WHERE required.grams > coalesce(stock.grams, 0)
    ORDER BY ingredient.name, ingredient.id LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001',
            MESSAGE = format('Not enough %s (short by %s g). No plans were confirmed.',
                             shortage.name, trim_scale(shortage.missing_grams));
    END IF;

    -- Reuse date, recipe, current recommendation and audit checks. Any failure
    -- rolls back every decision and audit write made by this RPC.
    FOR selection IN
        SELECT item."predictionId" AS prediction_id, item.quantity
        FROM jsonb_to_recordset(p_selections) AS item("predictionId" uuid, quantity integer)
        JOIN public.daily_predictions AS prediction ON prediction.id = item."predictionId"
        JOIN public.bread_categories AS category ON category.id = prediction.bread_category_id
        ORDER BY category.display_order, category.id
    LOOP
        PERFORM public.confirm_production_decision_with_audit(
            p_actor_user_id, selection.prediction_id, selection.quantity,
            'ACCEPT_RECOMMENDATION', NULL
        );
    END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.confirm_production_batch_with_audit(uuid, date, jsonb)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_production_batch_with_audit(uuid, date, jsonb)
TO service_role;

COMMIT;
