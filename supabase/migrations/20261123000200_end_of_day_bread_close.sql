BEGIN;

DO $$ BEGIN
  IF to_regclass('cron.job') IS NULL OR NOT EXISTS (
    SELECT 1 FROM cron.job
    WHERE jobname = 'smart-bakery-leftover-cutoff' AND active = true
      AND command = 'SELECT public.close_unallocated_leftovers_at_cutoff()'
      AND schedule = '*/5 * * * *'
  ) THEN
    RAISE EXCEPTION 'The existing active bakery cutoff job is required';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.daily_results r
    LEFT JOIN LATERAL (
      SELECT COALESCE(sum(quantity), 0) AS qty FROM public.donations
      WHERE daily_result_id = r.id AND status <> 'CANCELLED'
    ) d ON true
    LEFT JOIN LATERAL (
      SELECT COALESCE(sum(quantity), 0) AS qty FROM public.waste_records
      WHERE daily_result_id = r.id
    ) w ON true
    WHERE r.leftover <> d.qty + w.qty + r.remaining_unallocated_leftover
  ) THEN
    RAISE EXCEPTION 'Existing cancelled donations need separate balance review';
  END IF;
END $$;

-- A cancelled reservation is no longer an allocation. Historical rows are
-- preserved; inconsistent legacy balances must be reviewed separately.
ALTER TABLE public.donations
  ADD COLUMN IF NOT EXISTS cancelled_at timestamptz,
  ADD COLUMN IF NOT EXISTS cancellation_reason text;

-- The first automatic production date is fixed when this migration is applied.
-- A missed scheduler run may catch up after this date without sweeping legacy
-- unallocated results from before installation.
CREATE TABLE public.bread_cutoff_control (
  singleton_guard boolean PRIMARY KEY DEFAULT true CHECK (singleton_guard),
  first_result_date date NOT NULL
);
INSERT INTO public.bread_cutoff_control (singleton_guard, first_result_date)
SELECT true, (now() AT TIME ZONE timezone)::date
FROM public.bakery_settings WHERE singleton_guard = true;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.bread_cutoff_control
                 WHERE singleton_guard = true) THEN
    RAISE EXCEPTION 'Bakery timezone configuration is required for cutoff';
  END IF;
END $$;
REVOKE ALL ON public.bread_cutoff_control FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE VIEW public.leftover_allocation_summary
WITH (security_invoker = true) AS
SELECT result.id AS daily_result_id, result.result_date,
       result.bread_category_id, category.name AS bread_category_name,
       result.produced, result.units_sold, result.leftover,
       COALESCE(donation.total, 0)::integer AS donated,
       COALESCE(waste.total, 0)::integer AS wasted,
       result.remaining_unallocated_leftover
FROM public.daily_results AS result
JOIN public.bread_categories AS category ON category.id = result.bread_category_id
LEFT JOIN (
  SELECT daily_result_id, sum(quantity) AS total
  FROM public.donations WHERE status <> 'CANCELLED'
  GROUP BY daily_result_id
) AS donation ON donation.daily_result_id = result.id
LEFT JOIN (
  SELECT daily_result_id, sum(quantity) AS total
  FROM public.waste_records GROUP BY daily_result_id
) AS waste ON waste.daily_result_id = result.id;
REVOKE ALL ON public.leftover_allocation_summary FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.leftover_allocation_summary TO service_role;

-- The existing allocation RPC locks daily_results. This trigger takes that
-- same lock before any late direct insert/status change, so midnight and
-- the scheduler cannot race a new handover or disposal.
CREATE FUNCTION public.guard_bread_allocation_day()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE result_day date; bakery_day date;
BEGIN
  IF TG_TABLE_NAME = 'waste_records' THEN
    IF NEW.reason_code = 'UNALLOCATED_AT_CUTOFF' THEN
      IF current_setting('app.bread_cutoff', true) IS DISTINCT FROM 'on' THEN
        RAISE EXCEPTION 'Automatic bread disposal requires the cutoff operation';
      END IF;
      RETURN NEW;
    END IF;
  END IF;
  IF TG_TABLE_NAME = 'donations' THEN
    -- A collected handover may be recorded as completed later; it is not
    -- physically available for end-of-day disposal.
    IF TG_OP = 'UPDATE' AND OLD.status = 'COLLECTED' AND
       NEW.status = 'COMPLETED' THEN
      RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.status NOT IN ('COLLECTED', 'COMPLETED') THEN
      RETURN NEW;
    END IF;
  END IF;
  IF EXISTS (SELECT 1 FROM public.historical_replay_jobs
             WHERE status = 'RUNNING') THEN
    RETURN NEW;
  END IF;
  SELECT result_date INTO STRICT result_day FROM public.daily_results
    WHERE id = NEW.daily_result_id FOR UPDATE;
  SELECT (now() AT TIME ZONE timezone)::date INTO STRICT bakery_day
    FROM public.bakery_settings WHERE singleton_guard = true;
  IF result_day <> bakery_day THEN
    RAISE EXCEPTION USING ERRCODE = 'P1003',
      MESSAGE = 'Bread allocation is closed after its bakery-local day.';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_bread_allocation_day()
  FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER donations_day_guard
  BEFORE INSERT OR UPDATE OF status ON public.donations
  FOR EACH ROW EXECUTE FUNCTION public.guard_bread_allocation_day();
CREATE TRIGGER waste_day_guard
  BEFORE INSERT ON public.waste_records
  FOR EACH ROW EXECUTE FUNCTION public.guard_bread_allocation_day();

-- pg_cron already invokes this function every five minutes. Catch up only
-- production dates at or after installation; older balances need review.
CREATE OR REPLACE FUNCTION public.close_unallocated_leftovers_at_cutoff()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE bakery_day date; item record; active_donated integer;
  wasted_units integer; pending_units integer; disposal_units integer;
  closed_count integer := 0; waste_id uuid;
BEGIN
  SELECT (now() AT TIME ZONE timezone)::date INTO STRICT bakery_day
    FROM public.bakery_settings WHERE singleton_guard = true;
  IF EXISTS (SELECT 1 FROM public.historical_replay_jobs
             WHERE status = 'RUNNING') THEN
    RETURN 0;
  END IF;
  FOR item IN
    SELECT id, result_date, leftover, remaining_unallocated_leftover
    FROM public.daily_results
    WHERE result_date >= (SELECT first_result_date
                         FROM public.bread_cutoff_control WHERE singleton_guard = true)
      AND result_date < bakery_day
      AND (remaining_unallocated_leftover > 0 OR EXISTS (
        SELECT 1 FROM public.donations d
        WHERE d.daily_result_id = daily_results.id AND d.status = 'PENDING'))
    ORDER BY id FOR UPDATE SKIP LOCKED
  LOOP
    SELECT COALESCE(sum(quantity), 0) INTO active_donated
      FROM public.donations WHERE daily_result_id = item.id
        AND status <> 'CANCELLED';
    SELECT COALESCE(sum(quantity), 0) INTO pending_units
      FROM public.donations WHERE daily_result_id = item.id
        AND status = 'PENDING';
    SELECT COALESCE(sum(quantity), 0) INTO wasted_units
      FROM public.waste_records WHERE daily_result_id = item.id;
    IF item.leftover <> active_donated + wasted_units +
       item.remaining_unallocated_leftover THEN
      RAISE EXCEPTION 'Leftover balance is inconsistent for result %', item.id;
    END IF;
    disposal_units := item.remaining_unallocated_leftover + pending_units;
    IF disposal_units <= 0 THEN CONTINUE; END IF;
    IF EXISTS (SELECT 1 FROM public.waste_records
      WHERE daily_result_id = item.id AND reason_code = 'UNALLOCATED_AT_CUTOFF') THEN
      RAISE EXCEPTION 'A previous cutoff exists but bread remains for result %', item.id;
    END IF;
    PERFORM set_config('app.bread_cutoff', 'on', true);
    WITH cancelled AS (
      UPDATE public.donations SET status = 'CANCELLED',
        cancelled_at = now(), cancellation_reason = 'End-of-day unsold bread'
      WHERE daily_result_id = item.id AND status = 'PENDING'
      RETURNING id, quantity
    )
    INSERT INTO public.system_logs
      (actor_user_id, event_type, entity_type, entity_id,
       outcome, severity, payload)
    SELECT NULL, 'DONATION_CANCELLED_AT_CUTOFF', 'donations', id,
      'SUCCESS', 'INFO', jsonb_build_object(
        'dailyResultId', item.id, 'resultDate', item.result_date,
        'quantity', quantity, 'reason', 'End-of-day unsold bread')
    FROM cancelled;
    INSERT INTO public.waste_records
      (daily_result_id, waste_date, quantity, disposal_reason, reason_code,
       notes, confirmed_by)
    VALUES (item.id, item.result_date + 1, disposal_units,
      'End-of-day unsold bread', 'UNALLOCATED_AT_CUTOFF', NULL, NULL)
    RETURNING id INTO waste_id;
    UPDATE public.daily_results SET remaining_unallocated_leftover = 0
      WHERE id = item.id;
    INSERT INTO public.system_logs
      (actor_user_id, event_type, entity_type, entity_id,
       outcome, severity, payload)
    VALUES (NULL, 'LEFTOVER_AUTO_DISPOSED', 'waste_records', waste_id,
      'SUCCESS', 'INFO', jsonb_build_object(
        'dailyResultId', item.id, 'resultDate', item.result_date,
        'cutoffDate', item.result_date + 1,
        'quantity', disposal_units, 'reasonCode', 'UNALLOCATED_AT_CUTOFF',
        'pendingReservationUnitsCancelled', pending_units));
    closed_count := closed_count + 1;
  END LOOP;
  RETURN closed_count;
END;
$$;
REVOKE ALL ON FUNCTION public.close_unallocated_leftovers_at_cutoff()
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
