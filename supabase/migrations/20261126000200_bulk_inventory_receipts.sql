BEGIN;

CREATE FUNCTION public.receive_inventory_batches_with_audit(
    p_actor_user_id uuid, p_payload jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
    receipt record;
    batch_result jsonb;
    results jsonb := '[]'::jsonb;
    keys uuid[] := ARRAY[]::uuid[];
    receipt_key uuid;
BEGIN
    IF coalesce(jsonb_typeof(p_payload->'rows'), '') <> 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Batch rows are required.';
    END IF;
    IF jsonb_array_length(p_payload->'rows') NOT BETWEEN 1 AND 50 THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Enter 1 to 50 batch rows.';
    END IF;

    -- The individual receipt takes the inventory lock and checks the manager
    -- role. Its stock updates and audit records share this outer transaction.
    FOR receipt IN
        SELECT value, ordinality
        FROM jsonb_array_elements(p_payload->'rows') WITH ORDINALITY
    LOOP
        BEGIN
            receipt_key := (receipt.value->>'receiptKey')::uuid;
            IF receipt_key IS NULL OR receipt_key = ANY(keys) THEN
                RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Each row needs a unique receipt key.';
            END IF;
            keys := array_append(keys, receipt_key);
            batch_result := public.apply_inventory_admin_change_with_audit(
                p_actor_user_id, 'RECEIVE_BATCH', receipt.value
            );
            results := results || jsonb_build_array(batch_result);
        EXCEPTION WHEN data_exception OR integrity_constraint_violation
                       OR raise_exception OR no_data_found THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = format('Batch %s: %s', receipt.ordinality, SQLERRM);
        END;
    END LOOP;
    RETURN jsonb_build_object('batches', results);
END;
$$;

REVOKE ALL ON FUNCTION public.receive_inventory_batches_with_audit(uuid, jsonb)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.receive_inventory_batches_with_audit(uuid, jsonb)
TO service_role;

COMMIT;
