BEGIN;

-- Extend the existing atomic reset for the six inspected standard models.
-- The replacement is exact and fails if migration 005's function has changed.
DO $migration$
DECLARE
  definition text;
  old_selection text := $s$WHERE model_origin = 'HISTORICAL_SIMULATION'
      AND historical_planning_date BETWEEN job.first_date AND job.cutoff_date;$s$;
  new_selection text := $s$WHERE (model_origin = 'HISTORICAL_SIMULATION'
      AND historical_planning_date BETWEEN job.first_date AND job.cutoff_date)
      OR (model_origin = 'STANDARD' AND id IN (
        '017c889c-1d73-4b11-972d-8a82bbe4f867',
        '547e729d-46bb-47c6-945f-e29fc9a63533',
        '64a2e82c-fa48-4fcb-9c83-617c5087c8ef',
        '94ffff23-a6c6-44c2-8e0f-4026bdbdc1d4',
        '6c7e4d49-7104-4bdc-9458-53d774adf95d',
        '77111459-838d-4b81-87bf-09e1bbe6d370'));$s$;
  old_guard text := $s$AND m.training_end >= job.first_date) THEN$s$;
  new_guard text := $s$AND m.training_end >= job.first_date
         AND m.id NOT IN (SELECT id FROM replay_model_ids)) THEN$s$;
BEGIN
  SELECT pg_get_functiondef('public.reset_canonical_replay_range(uuid,text)'::regprocedure)
    INTO definition;
  IF definition IS NULL OR
     (length(definition) - length(replace(definition, old_selection, ''))) /
       length(old_selection) <> 1 OR
     (length(definition) - length(replace(definition, old_guard, ''))) /
       length(old_guard) <> 1 THEN
    RAISE EXCEPTION 'Reset function differs from inspected migration 005; no change made';
  END IF;
  definition := replace(definition, old_selection, new_selection);
  definition := replace(definition, old_guard, new_guard);
  EXECUTE definition;
END;
$migration$;

COMMIT;
