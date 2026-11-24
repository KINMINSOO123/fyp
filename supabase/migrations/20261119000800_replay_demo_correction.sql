BEGIN;

DO $migration$
DECLARE
  definition text;
  matching_movement_count integer;
  old_guard text := $s$AND l.reason <> 'RESTOCK' AND
        (l.production_decision_id IS NULL OR$s$;
  new_guard text := $s$AND l.reason <> 'RESTOCK' AND
        NOT (l.id = '4b1a7125-b71e-4500-a734-c7aa12772078'::uuid
          AND l.batch_id = '19155135-35d2-40c9-bb6a-e93ea5170869'::uuid
          AND l.effective_date = DATE '2026-11-17'
          AND l.reason = 'CORRECTION' AND l.change_grams = -1) AND
        (l.production_decision_id IS NULL OR$s$;
  old_restore_anchor text := $s$  END LOOP;
  -- Undo receipts created inside the selected interval, after restoring
  -- their consumed quantities. Any inconsistent ledger aborts the reset.$s$;
  new_restore_anchor text := $s$  END LOOP;

  -- AUTHORIZED_REPLAY_CORRECTION_4B1A7125
  -- This exact demo correction belongs to the dated batch being replaced.
  -- Reverse it before undoing that batch's original receipt.
  FOR item IN SELECT l.batch_id, l.inventory_id, l.change_grams
    FROM public.inventory_log l
    JOIN public.inventory_batches b ON b.id = l.batch_id
    WHERE l.id = '4b1a7125-b71e-4500-a734-c7aa12772078'::uuid
      AND l.batch_id = '19155135-35d2-40c9-bb6a-e93ea5170869'::uuid
      AND l.effective_date = DATE '2026-11-17'
      AND l.reason = 'CORRECTION' AND l.change_grams = -1
      AND l.production_decision_id IS NULL
      AND b.received_date = DATE '2026-11-16'
      AND b.source = 'DEMO_EXTRA_STOCK_2026_11_13_V1'
  LOOP
    UPDATE public.inventory_batches SET remaining_quantity_grams =
      remaining_quantity_grams - item.change_grams WHERE id = item.batch_id;
    UPDATE public.inventory SET quantity_grams =
      quantity_grams - item.change_grams WHERE id = item.inventory_id;
  END LOOP;
  -- Undo receipts created inside the selected interval, after restoring
  -- their consumed quantities. Any inconsistent ledger aborts the reset.$s$;
BEGIN
  SELECT pg_get_functiondef(
    'public.reset_canonical_replay_range(uuid,text)'::regprocedure)
    INTO definition;

  IF position('AUTHORIZED_REPLAY_CORRECTION_4B1A7125' IN definition) > 0 THEN
    RETURN;
  END IF;

  SELECT count(*) INTO matching_movement_count
  FROM public.inventory_log l
  JOIN public.inventory_batches b ON b.id = l.batch_id
  WHERE l.id = '4b1a7125-b71e-4500-a734-c7aa12772078'::uuid
    AND l.batch_id = '19155135-35d2-40c9-bb6a-e93ea5170869'::uuid
    AND l.effective_date = DATE '2026-11-17'
    AND l.reason = 'CORRECTION' AND l.change_grams = -1
    AND l.production_decision_id IS NULL
    AND b.received_date = DATE '2026-11-16'
    AND b.source = 'DEMO_EXTRA_STOCK_2026_11_13_V1';
  IF matching_movement_count <> 1 THEN
    RAISE EXCEPTION
      'Expected exact demo correction is absent or changed; no change made';
  END IF;

  IF (length(definition) - length(replace(definition, old_guard, ''))) /
       length(old_guard) <> 1 OR
     (length(definition) - length(replace(definition, old_restore_anchor, ''))) /
       length(old_restore_anchor) <> 1 THEN
    RAISE EXCEPTION
      'Reset function differs from inspected migrations 005/007; no change made';
  END IF;

  definition := replace(definition, old_guard, new_guard);
  definition := replace(definition, old_restore_anchor, new_restore_anchor);
  EXECUTE definition;
END;
$migration$;

COMMIT;
