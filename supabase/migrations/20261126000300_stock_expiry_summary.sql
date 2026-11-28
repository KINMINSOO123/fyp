BEGIN;

CREATE FUNCTION public.read_stock_expiry(
    p_ingredient_id uuid DEFAULT NULL, p_page integer DEFAULT 1
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
    WITH bakery AS (
        SELECT (now() AT TIME ZONE timezone)::date AS today
        FROM public.bakery_settings WHERE singleton_guard
    ), usable AS (
        SELECT b.id, b.ingredient_id, b.received_date, b.expiry_date,
               b.remaining_quantity_grams
        FROM public.inventory_batches b
        JOIN public.ingredients i ON i.id = b.ingredient_id AND i.is_active
        CROSS JOIN bakery
        WHERE b.status = 'ACTIVE' AND b.remaining_quantity_grams > 0
          AND b.received_date <= bakery.today AND b.expiry_date >= bakery.today
          AND (p_ingredient_id IS NULL OR b.ingredient_id = p_ingredient_id)
    )
    SELECT jsonb_build_object('today', bakery.today, 'items', COALESCE(
        CASE WHEN p_ingredient_id IS NULL THEN (
            SELECT jsonb_agg(jsonb_build_object(
                'id', i.id, 'name', i.name, 'isActive', i.is_active,
                'usableGrams', COALESCE(summary.grams, 0),
                'expiringSoonCount', COALESCE(summary.soon, 0),
                'expiredWithStock', EXISTS (
                    SELECT 1 FROM public.inventory_batches b
                    WHERE b.ingredient_id = i.id AND b.expiry_date < bakery.today
                      AND b.remaining_quantity_grams > 0
                ),
                'firstBatch', (
                    SELECT jsonb_build_object('id', u.id, 'receivedDate', u.received_date,
                        'expiryDate', u.expiry_date, 'remainingQuantityGrams', u.remaining_quantity_grams,
                        'status', 'ACTIVE')
                    FROM usable u WHERE u.ingredient_id = i.id
                    ORDER BY u.expiry_date, u.received_date, u.id LIMIT 1
                )
            ) ORDER BY i.name, i.id)
            FROM public.ingredients i
            LEFT JOIN (
                SELECT ingredient_id, sum(remaining_quantity_grams) AS grams,
                       count(*) FILTER (WHERE expiry_date <= bakery.today + 3) AS soon
                FROM usable GROUP BY ingredient_id
            ) summary ON summary.ingredient_id = i.id
        ) ELSE (
            SELECT jsonb_agg(jsonb_build_object(
                'id', u.id, 'receivedDate', u.received_date, 'expiryDate', u.expiry_date,
                'remainingQuantityGrams', u.remaining_quantity_grams, 'status', 'ACTIVE'
            ) ORDER BY u.expiry_date, u.received_date, u.id)
            FROM (
                SELECT * FROM usable ORDER BY expiry_date, received_date, id
                OFFSET ((p_page - 1)::bigint * 50) LIMIT 50
            ) u
        ) END, '[]'::jsonb))
    FROM bakery;
$$;

REVOKE ALL ON FUNCTION public.read_stock_expiry(uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.read_stock_expiry(uuid, integer) TO service_role;

COMMIT;
