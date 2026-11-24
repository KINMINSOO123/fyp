BEGIN;

ALTER TABLE public.waste_records DROP CONSTRAINT waste_reason_code_check;
ALTER TABLE public.waste_records ADD CONSTRAINT waste_reason_code_check
  CHECK (reason_code IS NULL OR reason_code IN
    ('OVERPRODUCTION','EXPIRED','QUALITY_ISSUE','DAMAGED','OTHER',
     'UNALLOCATED_AT_CUTOFF'));
ALTER TABLE public.waste_records ALTER COLUMN confirmed_by DROP NOT NULL;
ALTER TABLE public.waste_records ADD CONSTRAINT waste_auto_actor_check
  CHECK ((reason_code = 'UNALLOCATED_AT_CUTOFF' AND confirmed_by IS NULL)
    OR (reason_code IS DISTINCT FROM 'UNALLOCATED_AT_CUTOFF'
        AND confirmed_by IS NOT NULL));
CREATE UNIQUE INDEX waste_one_cutoff_per_result
  ON public.waste_records(daily_result_id)
  WHERE reason_code = 'UNALLOCATED_AT_CUTOFF';

CREATE FUNCTION public.close_unallocated_leftovers_at_cutoff()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE bakery_day date; item record; donated_units integer;
  wasted_units integer; closed_count integer := 0; waste_id uuid;
BEGIN
  SELECT (now() AT TIME ZONE timezone)::date INTO STRICT bakery_day
  FROM public.bakery_settings WHERE singleton_guard = true;

  -- Historical replay owns its dates while running. No retrospective alerts.
  IF to_regclass('public.historical_replay_jobs') IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.historical_replay_jobs
               WHERE status = 'RUNNING') THEN
      RETURN 0;
    END IF;
  END IF;

  FOR item IN
    SELECT id, result_date, leftover, remaining_unallocated_leftover
    FROM public.daily_results
    WHERE result_date < bakery_day AND remaining_unallocated_leftover > 0
    ORDER BY result_date, id FOR UPDATE SKIP LOCKED
  LOOP
    SELECT COALESCE(sum(quantity), 0) INTO donated_units
      FROM public.donations WHERE daily_result_id = item.id;
    SELECT COALESCE(sum(quantity), 0) INTO wasted_units
      FROM public.waste_records WHERE daily_result_id = item.id;
    IF item.leftover <> donated_units + wasted_units +
       item.remaining_unallocated_leftover THEN
      RAISE EXCEPTION 'Leftover balance is inconsistent for result %', item.id;
    END IF;
    INSERT INTO public.waste_records
      (daily_result_id, waste_date, quantity, disposal_reason, reason_code,
       notes, confirmed_by)
    VALUES (item.id, bakery_day, item.remaining_unallocated_leftover,
      'Unallocated at cutoff', 'UNALLOCATED_AT_CUTOFF', NULL, NULL)
    RETURNING id INTO waste_id;
    UPDATE public.daily_results SET remaining_unallocated_leftover = 0
      WHERE id = item.id;
    INSERT INTO public.system_logs
      (actor_user_id, event_type, entity_type, entity_id,
       outcome, severity, payload)
    VALUES (NULL, 'LEFTOVER_AUTO_DISPOSED', 'waste_records', waste_id,
      'SUCCESS', 'INFO', jsonb_build_object(
        'dailyResultId', item.id, 'resultDate', item.result_date,
        'cutoffDate', bakery_day, 'quantity', item.remaining_unallocated_leftover,
        'reasonCode', 'UNALLOCATED_AT_CUTOFF'));
    closed_count := closed_count + 1;
  END LOOP;
  RETURN closed_count;
END;
$$;
REVOKE ALL ON FUNCTION public.close_unallocated_leftovers_at_cutoff()
  FROM PUBLIC, anon, authenticated, service_role;

-- Require the database scheduler; a missing scheduler must not silently
-- leave automatic disposal inactive.
DO $$ BEGIN
  IF to_regprocedure('cron.schedule(text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'pg_cron is required before installing automatic cutoff';
  END IF;
  PERFORM cron.schedule('smart-bakery-leftover-cutoff', '*/5 * * * *',
    'SELECT public.close_unallocated_leftovers_at_cutoff()');
END $$;

COMMIT;
