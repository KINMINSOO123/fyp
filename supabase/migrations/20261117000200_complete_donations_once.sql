BEGIN;

ALTER TABLE public.donations
    ADD COLUMN completed_by uuid REFERENCES public.user_profiles(user_id) ON DELETE RESTRICT,
    ADD COLUMN completed_at timestamptz;
ALTER TABLE public.donations ADD CONSTRAINT donations_completion_provenance_check
    CHECK ((completed_by IS NULL) = (completed_at IS NULL)
        AND (completed_at IS NULL OR status = 'COMPLETED'));

CREATE TABLE public.leftover_allocation_requests (
    request_id uuid PRIMARY KEY,
    actor_user_id uuid NOT NULL REFERENCES public.user_profiles(user_id) ON DELETE RESTRICT,
    action text NOT NULL CHECK (action IN ('DONATE', 'WASTE')),
    daily_result_id uuid NOT NULL REFERENCES public.daily_results(id) ON DELETE RESTRICT,
    request_payload jsonb NOT NULL,
    allocation_id uuid,
    created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.leftover_allocation_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.leftover_allocation_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.leftover_allocation_requests TO service_role;

DROP FUNCTION public.allocate_leftover_with_audit(
    uuid, text, uuid, integer, uuid, text, text, boolean);

CREATE FUNCTION public.allocate_leftover_with_audit(
    p_actor_user_id uuid,
    p_action text,
    p_daily_result_id uuid,
    p_quantity integer,
    p_charity_partner_id uuid,
    p_disposal_reason text,
    p_notes text,
    p_confirm boolean,
    p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
    result_row public.daily_results%ROWTYPE;
    bakery_day date;
    donated_value integer;
    wasted_value integer;
    created_allocation_id uuid;
    request_row public.leftover_allocation_requests%ROWTYPE;
    request_payload jsonb;
    normalized_reason text := NULLIF(pg_catalog.btrim(p_disposal_reason), '');
    normalized_notes text := NULLIF(pg_catalog.btrim(p_notes), '');
BEGIN
    PERFORM 1 FROM public.user_profiles
    WHERE user_id = p_actor_user_id AND role = 'BAKERY_MANAGER'
      AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active Bakery Manager is required.';
    END IF;
    IF p_confirm IS DISTINCT FROM true OR p_action IS NULL OR
       p_action NOT IN ('DONATE', 'WASTE') OR
       p_daily_result_id IS NULL OR p_quantity IS NULL OR p_quantity <= 0 OR
       p_request_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'A confirmed positive leftover allocation is required.';
    END IF;
    IF (p_action = 'DONATE' AND
          (p_charity_partner_id IS NULL OR normalized_reason IS NOT NULL)) OR
       (p_action = 'WASTE' AND
          (p_charity_partner_id IS NOT NULL OR normalized_reason IS NULL)) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Invalid donation partner or waste disposal reason.';
    END IF;

    SELECT * INTO result_row FROM public.daily_results
    WHERE id = p_daily_result_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P0002',
            MESSAGE = 'The completed daily result was not found.';
    END IF;
    SELECT (now() AT TIME ZONE settings.timezone)::date INTO bakery_day
    FROM public.bakery_settings AS settings
    WHERE settings.singleton_guard = true;
    IF NOT FOUND OR bakery_day < result_row.result_date THEN
        RAISE EXCEPTION USING ERRCODE = 'P1004',
            MESSAGE = 'The allocation date cannot precede the result date.';
    END IF;
    request_payload := pg_catalog.jsonb_build_object(
        'actor', p_actor_user_id, 'action', p_action,
        'dailyResultId', p_daily_result_id, 'quantity', p_quantity,
        'charityPartnerId', p_charity_partner_id,
        'disposalReason', normalized_reason, 'notes', normalized_notes);
    INSERT INTO public.leftover_allocation_requests (
        request_id, actor_user_id, action, daily_result_id, request_payload
    ) VALUES (
        p_request_id, p_actor_user_id, p_action, p_daily_result_id, request_payload
    ) ON CONFLICT (request_id) DO NOTHING;
    IF NOT FOUND THEN
        SELECT * INTO request_row
        FROM public.leftover_allocation_requests
        WHERE request_id = p_request_id FOR UPDATE;
        IF request_row.request_payload IS DISTINCT FROM request_payload OR
           request_row.allocation_id IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P1003',
                MESSAGE = 'The allocation request ID belongs to another request.';
        END IF;
        RETURN pg_catalog.jsonb_build_object(
            'allocationId', request_row.allocation_id, 'type', p_action,
            'date', bakery_day, 'quantity', p_quantity,
            'remainingUnallocated', result_row.remaining_unallocated_leftover,
            'status', CASE WHEN p_action = 'DONATE' THEN 'COMPLETED' ELSE NULL END);
    END IF;
    SELECT COALESCE(sum(quantity), 0) INTO donated_value
    FROM public.donations WHERE daily_result_id = p_daily_result_id;
    SELECT COALESCE(sum(quantity), 0) INTO wasted_value
    FROM public.waste_records WHERE daily_result_id = p_daily_result_id;
    IF result_row.leftover <> donated_value + wasted_value +
       result_row.remaining_unallocated_leftover THEN
        RAISE EXCEPTION USING ERRCODE = 'P1004',
            MESSAGE = 'The stored leftover balance does not reconcile.';
    END IF;
    IF p_quantity > result_row.remaining_unallocated_leftover THEN
        RAISE EXCEPTION USING ERRCODE = 'P1003',
            MESSAGE = 'The requested quantity exceeds unallocated leftovers.';
    END IF;

    IF p_action = 'DONATE' THEN
        PERFORM 1 FROM public.charity_partners
        WHERE id = p_charity_partner_id AND is_active = true FOR SHARE;
        IF NOT FOUND THEN
            RAISE EXCEPTION USING ERRCODE = 'P1002',
                MESSAGE = 'An active charity partner is required.';
        END IF;
        INSERT INTO public.donations (
            daily_result_id, charity_partner_id, donation_date, quantity,
            status, confirmed_by, notes, completed_by, completed_at
        ) VALUES (
            p_daily_result_id, p_charity_partner_id, bakery_day, p_quantity,
            'COMPLETED', p_actor_user_id, normalized_notes, p_actor_user_id, now()
        ) RETURNING id INTO created_allocation_id;
    ELSE
        INSERT INTO public.waste_records (
            daily_result_id, waste_date, quantity, disposal_reason, confirmed_by
        ) VALUES (
            p_daily_result_id, bakery_day, p_quantity,
            normalized_reason, p_actor_user_id
        ) RETURNING id INTO created_allocation_id;
    END IF;
    UPDATE public.daily_results SET
        remaining_unallocated_leftover = remaining_unallocated_leftover - p_quantity
    WHERE id = p_daily_result_id;
    UPDATE public.leftover_allocation_requests
    SET allocation_id = created_allocation_id
    WHERE request_id = p_request_id;
    INSERT INTO public.system_logs (
        actor_user_id, event_type, entity_type, entity_id,
        outcome, severity, payload
    ) VALUES (
        p_actor_user_id, CASE WHEN p_action = 'DONATE'
            THEN 'DONATION_COMPLETED' ELSE 'WASTE_RECORDED' END,
        CASE WHEN p_action = 'DONATE' THEN 'donations' ELSE 'waste_records' END,
        created_allocation_id, 'SUCCESS', 'INFO',
        pg_catalog.jsonb_build_object(
            'daily_result_id', p_daily_result_id,
            'request_id', p_request_id,
            'quantity', p_quantity,
            'remaining_unallocated',
                result_row.remaining_unallocated_leftover - p_quantity)
    );
    RETURN pg_catalog.jsonb_build_object(
        'allocationId', created_allocation_id, 'type', p_action,
        'date', bakery_day, 'quantity', p_quantity,
        'remainingUnallocated',
            result_row.remaining_unallocated_leftover - p_quantity,
        'status', CASE WHEN p_action = 'DONATE' THEN 'COMPLETED' ELSE NULL END);
END;
$$;

CREATE OR REPLACE FUNCTION public.advance_donation_status_with_audit(
    p_actor_user_id uuid,
    p_donation_id uuid,
    p_status text,
    p_confirm boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
    donation_row public.donations%ROWTYPE;
BEGIN
    PERFORM 1 FROM public.user_profiles
    WHERE user_id = p_actor_user_id AND role = 'BAKERY_MANAGER'
      AND account_status = 'ACTIVE' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active Bakery Manager is required.';
    END IF;
    IF p_confirm IS DISTINCT FROM true OR p_donation_id IS NULL OR
       p_status IS NULL OR p_status NOT IN ('COLLECTED', 'COMPLETED') THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'A confirmed supported donation status is required.';
    END IF;
    SELECT * INTO donation_row FROM public.donations
    WHERE id = p_donation_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P0002',
            MESSAGE = 'Donation not found.';
    END IF;
    IF NOT ((donation_row.status = 'PENDING' AND
             p_status IN ('COLLECTED', 'COMPLETED')) OR
            (donation_row.status = 'COLLECTED' AND p_status = 'COMPLETED')) THEN
        RAISE EXCEPTION USING ERRCODE = 'P1003',
            MESSAGE = 'Only an unfinished donation can be collected or completed.';
    END IF;
    UPDATE public.donations SET status = p_status,
        completed_by = CASE WHEN p_status = 'COMPLETED' THEN p_actor_user_id
            ELSE completed_by END,
        completed_at = CASE WHEN p_status = 'COMPLETED' THEN now()
            ELSE completed_at END
    WHERE id = p_donation_id;
    INSERT INTO public.system_logs (
        actor_user_id, event_type, entity_type, entity_id,
        outcome, severity, payload
    ) VALUES (
        p_actor_user_id, 'DONATION_STATUS_CHANGED', 'donations',
        p_donation_id, 'SUCCESS', 'INFO',
        pg_catalog.jsonb_build_object('previous_status', donation_row.status,
            'new_status', p_status, 'daily_result_id', donation_row.daily_result_id,
            'completed_by', CASE WHEN p_status = 'COMPLETED' THEN p_actor_user_id ELSE NULL END)
    );
    RETURN pg_catalog.jsonb_build_object(
        'donationId', p_donation_id, 'status', p_status,
        'dailyResultId', donation_row.daily_result_id);
END;
$$;

REVOKE ALL ON FUNCTION public.allocate_leftover_with_audit(
    uuid, text, uuid, integer, uuid, text, text, boolean, uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.allocate_leftover_with_audit(
    uuid, text, uuid, integer, uuid, text, text, boolean, uuid) TO service_role;

COMMIT;
