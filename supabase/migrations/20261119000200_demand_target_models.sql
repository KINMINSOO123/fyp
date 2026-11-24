BEGIN;

-- Existing artifacts and evaluations retain their sold-units identity.
ALTER TABLE public.ml_model_versions
  ADD COLUMN target_definition text NOT NULL DEFAULT 'UNITS_SOLD_V1'
    CHECK (target_definition IN ('UNITS_SOLD_V1', 'DEMAND_SOLD_PLUS_LOST_V2')),
  ADD CONSTRAINT model_target_feature_version_check CHECK (
    target_definition = 'UNITS_SOLD_V1' OR feature_version = 2
  );

ALTER TABLE public.model_evaluations
  ADD COLUMN target_definition text GENERATED ALWAYS AS
    (coalesce(holdout_manifest->>'targetDefinition', 'UNITS_SOLD_V1')) STORED,
  ADD CONSTRAINT evaluation_target_definition_check CHECK (
    target_definition IN ('UNITS_SOLD_V1', 'DEMAND_SOLD_PLUS_LOST_V2')
  );



CREATE OR REPLACE FUNCTION public.create_model_candidates_with_audit(
    p_actor_user_id uuid,
    p_bread_category_id uuid,
    p_rf_model_version_id uuid,
    p_lr_model_version_id uuid,
    p_rf_artifact_key text,
    p_lr_artifact_key text,
    p_rf_artifact_sha256 text,
    p_lr_artifact_sha256 text,
    p_training_start date,
    p_training_end date,
    p_holdout_start date,
    p_training_fingerprint text,
    p_feature_version integer,
    p_training_origin_counts jsonb,
    p_holdout_origin_counts jsonb,
    p_historical_context_default_count integer
)
RETURNS TABLE (
    id uuid,
    version integer,
    model_type text,
    lifecycle_status text,
    training_group_id uuid
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    next_version integer;
    new_group_id uuid := gen_random_uuid();
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles AS actor
        WHERE actor.user_id = p_actor_user_id
          AND actor.role = 'SYSTEM_ADMINISTRATOR'
          AND actor.account_status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active System Administrator is required.';
    END IF;

    PERFORM 1 FROM public.bread_categories AS category
    WHERE category.id = p_bread_category_id AND category.is_active = true
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P0002',
            MESSAGE = 'An active bread category is required.';
    END IF;

    IF p_rf_model_version_id = p_lr_model_version_id
       OR p_training_start IS NULL OR p_training_end IS NULL
       OR p_holdout_start IS NULL
       OR p_training_start > p_training_end
       OR p_holdout_start <= p_training_end
       OR p_feature_version IS DISTINCT FROM 2
       OR p_training_fingerprint IS NULL
       OR p_training_fingerprint !~ '^[0-9a-f]{64}$'
       OR p_rf_artifact_sha256 IS NULL
       OR p_rf_artifact_sha256 !~ '^[0-9a-f]{64}$'
       OR p_lr_artifact_sha256 IS NULL
       OR p_lr_artifact_sha256 !~ '^[0-9a-f]{64}$'
       OR p_rf_artifact_key IS NULL OR length(trim(p_rf_artifact_key)) = 0
       OR p_lr_artifact_key IS NULL OR length(trim(p_lr_artifact_key)) = 0
       OR p_training_origin_counts IS NULL
       OR jsonb_typeof(p_training_origin_counts) <> 'object'
       OR p_holdout_origin_counts IS NULL
       OR jsonb_typeof(p_holdout_origin_counts) <> 'object'
       OR p_historical_context_default_count IS NULL
       OR p_historical_context_default_count < 0 THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Invalid candidate metadata.';
    END IF;

    SELECT coalesce(max(existing.version), 0) + 1 INTO next_version
    FROM public.ml_model_versions AS existing
    WHERE existing.bread_category_id = p_bread_category_id;

    INSERT INTO public.ml_model_versions (
        id, version, bread_category_id, model_type, artifact_key,
        artifact_sha256, training_start, training_end, holdout_start,
        training_fingerprint, training_group_id, feature_version,
        training_origin_counts, holdout_origin_counts,
        historical_context_default_count, target_definition,
        lifecycle_status
    ) VALUES
    (p_rf_model_version_id, next_version, p_bread_category_id,
     'RANDOM_FOREST', p_rf_artifact_key, p_rf_artifact_sha256,
     p_training_start, p_training_end, p_holdout_start,
     p_training_fingerprint, new_group_id, p_feature_version,
     p_training_origin_counts, p_holdout_origin_counts,
     p_historical_context_default_count, 'DEMAND_SOLD_PLUS_LOST_V2', 'CANDIDATE'),
    (p_lr_model_version_id, next_version + 1, p_bread_category_id,
     'LINEAR_REGRESSION', p_lr_artifact_key, p_lr_artifact_sha256,
     p_training_start, p_training_end, p_holdout_start,
     p_training_fingerprint, new_group_id, p_feature_version,
     p_training_origin_counts, p_holdout_origin_counts,
     p_historical_context_default_count, 'DEMAND_SOLD_PLUS_LOST_V2', 'CANDIDATE');

    INSERT INTO public.system_logs (
        actor_user_id, event_type, entity_type, entity_id,
        outcome, severity, payload
    ) VALUES (
        p_actor_user_id, 'MODEL_CANDIDATES_CREATED',
        'MODEL_TRAINING_GROUP', new_group_id, 'SUCCESS', 'INFO',
        jsonb_build_object(
            'bread_category_id', p_bread_category_id,
            'rf_model_version_id', p_rf_model_version_id,
            'lr_model_version_id', p_lr_model_version_id,
            'holdout_start', p_holdout_start,
            'training_fingerprint', p_training_fingerprint,
            'training_origin_counts', p_training_origin_counts,
            'holdout_origin_counts', p_holdout_origin_counts
        )
    );

    RETURN QUERY
    SELECT model.id, model.version, model.model_type,
           model.lifecycle_status, model.training_group_id
    FROM public.ml_model_versions AS model
    WHERE model.id IN (p_rf_model_version_id, p_lr_model_version_id)
    ORDER BY model.version;
END;
$$;

REVOKE ALL ON FUNCTION public.create_model_candidates_with_audit(
    uuid, uuid, uuid, uuid, text, text, text, text,
    date, date, date, text, integer, jsonb, jsonb, integer
) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_model_candidates_with_audit(
    uuid, uuid, uuid, uuid, text, text, text, text,
    date, date, date, text, integer, jsonb, jsonb, integer
) TO service_role;


CREATE OR REPLACE FUNCTION public.record_model_evaluations_with_audit(
    p_actor_user_id uuid,
    p_bread_category_id uuid,
    p_candidate_rf_id uuid,
    p_baseline_lr_id uuid,
    p_current_active_rf_id uuid,
    p_holdout_start date,
    p_holdout_end date,
    p_holdout_manifest jsonb,
    p_holdout_fingerprint text,
    p_data_origins text[],
    p_evaluation_label text,
    p_results jsonb
)
RETURNS TABLE (
    id uuid,
    model_version_id uuid,
    mae numeric,
    holdout_fingerprint text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    candidate public.ml_model_versions%ROWTYPE;
    baseline public.ml_model_versions%ROWTYPE;
    active_model public.ml_model_versions%ROWTYPE;
    result_item jsonb;
    result_role text;
    result_model_id uuid;
    inserted_id uuid;
    inserted_ids uuid[] := ARRAY[]::uuid[];
    seen_candidate boolean := false;
    seen_baseline boolean := false;
    seen_active boolean := false;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles AS actor
        WHERE actor.user_id = p_actor_user_id
          AND actor.role = 'SYSTEM_ADMINISTRATOR'
          AND actor.account_status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active System Administrator is required.';
    END IF;

    SELECT model.* INTO candidate
    FROM public.ml_model_versions AS model
    WHERE model.id = p_candidate_rf_id
    FOR UPDATE;
    SELECT model.* INTO baseline
    FROM public.ml_model_versions AS model
    WHERE model.id = p_baseline_lr_id
    FOR UPDATE;
    SELECT model.* INTO active_model
    FROM public.ml_model_versions AS model
    WHERE model.bread_category_id = p_bread_category_id
      AND model.lifecycle_status = 'ACTIVE'
    FOR UPDATE;

    IF candidate.id IS NULL OR baseline.id IS NULL
       OR candidate.bread_category_id <> p_bread_category_id
       OR baseline.bread_category_id <> p_bread_category_id
       OR candidate.model_type <> 'RANDOM_FOREST'
       OR baseline.model_type <> 'LINEAR_REGRESSION'
       OR candidate.lifecycle_status <> 'CANDIDATE'
       OR baseline.lifecycle_status <> 'CANDIDATE'
       OR candidate.training_group_id IS NULL
       OR candidate.training_group_id IS DISTINCT FROM baseline.training_group_id
       OR candidate.target_definition <> 'DEMAND_SOLD_PLUS_LOST_V2'
       OR baseline.target_definition <> 'DEMAND_SOLD_PLUS_LOST_V2'
       OR candidate.feature_version <> 2
       OR baseline.feature_version <> 2
       OR candidate.training_fingerprint IS DISTINCT FROM baseline.training_fingerprint
       OR candidate.training_end IS DISTINCT FROM baseline.training_end
       OR candidate.holdout_start IS NULL
       OR baseline.holdout_start IS NULL
       OR candidate.holdout_start > p_holdout_start
       OR baseline.holdout_start > p_holdout_start
       OR active_model.id IS DISTINCT FROM p_current_active_rf_id THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The model comparison is stale or invalid.';
    END IF;

    IF active_model.id IS NOT NULL AND (
        active_model.model_type <> 'RANDOM_FOREST'
        OR active_model.training_end >= p_holdout_start
        OR active_model.holdout_start > p_holdout_start
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The current model used the proposed holdout period.';
    END IF;

    IF p_holdout_start IS NULL OR p_holdout_end IS NULL
       OR p_holdout_start > p_holdout_end
       OR p_holdout_start <= candidate.training_end
       OR p_holdout_manifest IS NULL
       OR jsonb_typeof(p_holdout_manifest) <> 'object'
       OR p_holdout_manifest->>'breadCategoryId' IS DISTINCT FROM p_bread_category_id::text
       OR p_holdout_manifest->>'holdoutStart' IS DISTINCT FROM p_holdout_start::text
       OR p_holdout_manifest->>'targetDefinition' IS DISTINCT FROM 'DEMAND_SOLD_PLUS_LOST_V2'
       OR p_holdout_manifest->>'featureVersion' IS DISTINCT FROM '2'
       OR p_holdout_fingerprint IS NULL
       OR p_holdout_fingerprint !~ '^[0-9a-f]{64}$'
       OR p_results IS NULL OR jsonb_typeof(p_results) <> 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Invalid holdout evaluation metadata.';
    END IF;

    IF jsonb_array_length(p_results) < 2
       OR jsonb_array_length(p_results) > 3 THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The evaluation model count is invalid.';
    END IF;

    FOR result_item IN
        SELECT entry.item FROM jsonb_array_elements(p_results) AS entry(item)
    LOOP
        result_role := result_item->>'role';
        result_model_id := (result_item->>'modelVersionId')::uuid;
        IF result_role = 'CANDIDATE_RF' AND NOT seen_candidate
           AND result_model_id = candidate.id THEN
            seen_candidate := true;
        ELSIF result_role = 'BASELINE_LR' AND NOT seen_baseline
           AND result_model_id = baseline.id THEN
            seen_baseline := true;
        ELSIF result_role = 'CURRENT_ACTIVE_RF' AND NOT seen_active
           AND active_model.id IS NOT NULL
           AND result_model_id = active_model.id THEN
            seen_active := true;
        ELSE
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'Unexpected or duplicate evaluation model.';
        END IF;

        INSERT INTO public.model_evaluations AS evaluation (
            model_version_id, holdout_start, holdout_end,
            holdout_manifest, holdout_fingerprint,
            data_origins, evaluation_label,
            mae, rmse, mape, r_squared,
            sample_count, mape_sample_count
        ) VALUES (
            result_model_id, p_holdout_start, p_holdout_end,
            p_holdout_manifest, p_holdout_fingerprint,
            p_data_origins, p_evaluation_label,
            (result_item->>'mae')::numeric,
            (result_item->>'rmse')::numeric,
            (result_item->>'mape')::numeric,
            (result_item->>'rSquared')::numeric,
            (result_item->>'sampleCount')::integer,
            (result_item->>'mapeSampleCount')::integer
        ) RETURNING evaluation.id INTO inserted_id;
        inserted_ids := array_append(inserted_ids, inserted_id);
    END LOOP;

    IF NOT seen_candidate OR NOT seen_baseline
       OR (active_model.id IS NOT NULL AND NOT seen_active)
       OR (active_model.id IS NULL AND seen_active) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The same-dataset comparison is incomplete.';
    END IF;

    INSERT INTO public.system_logs (
        actor_user_id, event_type, entity_type, entity_id,
        outcome, severity, payload
    ) VALUES (
        p_actor_user_id, 'MODEL_EVALUATION_RECORDED',
        'MODEL_VERSION', candidate.id, 'SUCCESS', 'INFO',
        jsonb_build_object(
            'bread_category_id', p_bread_category_id,
            'holdout_fingerprint', p_holdout_fingerprint,
            'baseline_model_version_id', baseline.id,
            'active_model_version_id', active_model.id,
            'evaluation_ids', inserted_ids
        )
    );

    RETURN QUERY
    SELECT evaluation.id, evaluation.model_version_id,
           evaluation.mae, evaluation.holdout_fingerprint
    FROM public.model_evaluations AS evaluation
    WHERE evaluation.id = ANY(inserted_ids)
    ORDER BY evaluation.model_version_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_model_evaluations_with_audit(
    uuid, uuid, uuid, uuid, uuid, date, date, jsonb, text, text[], text, jsonb
) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.record_model_evaluations_with_audit(
    uuid, uuid, uuid, uuid, uuid, date, date, jsonb, text, text[], text, jsonb
) TO service_role;


CREATE OR REPLACE FUNCTION public.activate_model_candidate_with_audit(
    p_actor_user_id uuid,
    p_candidate_model_version_id uuid,
    p_candidate_evaluation_id uuid,
    p_expected_active_model_version_id uuid,
    p_active_evaluation_id uuid,
    p_verified_artifact_sha256 text,
    p_confirmed boolean
)
RETURNS TABLE (
    model_version_id uuid,
    lifecycle_status text,
    previous_active_model_version_id uuid,
    candidate_mae numeric,
    previous_mae numeric,
    holdout_fingerprint text,
    activated_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    target public.ml_model_versions%ROWTYPE;
    current_model public.ml_model_versions%ROWTYPE;
    candidate_eval public.model_evaluations%ROWTYPE;
    current_eval public.model_evaluations%ROWTYPE;
    activation_time timestamptz := now();
BEGIN
    IF p_confirmed IS DISTINCT FROM true THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Explicit activation confirmation is required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles AS actor
        WHERE actor.user_id = p_actor_user_id
          AND actor.role = 'SYSTEM_ADMINISTRATOR'
          AND actor.account_status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active System Administrator is required.';
    END IF;

    SELECT model.* INTO target
    FROM public.ml_model_versions AS model
    WHERE model.id = p_candidate_model_version_id;
    IF target.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0002',
            MESSAGE = 'The candidate model does not exist.';
    END IF;

    -- Serialise every activation for this category, including first activation.
    PERFORM 1 FROM public.bread_categories AS category
    WHERE category.id = target.bread_category_id
      AND category.is_active = true
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'An active bread category is required.';
    END IF;

    SELECT model.* INTO target
    FROM public.ml_model_versions AS model
    WHERE model.id = p_candidate_model_version_id
    FOR UPDATE;
    SELECT model.* INTO current_model
    FROM public.ml_model_versions AS model
    WHERE model.bread_category_id = target.bread_category_id
      AND model.lifecycle_status = 'ACTIVE'
    FOR UPDATE;

    IF target.lifecycle_status <> 'CANDIDATE'
       OR target.model_type <> 'RANDOM_FOREST'
       OR target.artifact_sha256 IS NULL
       OR target.artifact_sha256 IS DISTINCT FROM p_verified_artifact_sha256
       OR target.feature_version IS DISTINCT FROM 2
       OR target.target_definition <> 'DEMAND_SOLD_PLUS_LOST_V2'
       OR target.holdout_start IS NULL
       OR current_model.id IS DISTINCT FROM p_expected_active_model_version_id THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The candidate or current model changed; evaluate again.';
    END IF;

    SELECT evaluation.* INTO candidate_eval
    FROM public.model_evaluations AS evaluation
    WHERE evaluation.id = p_candidate_evaluation_id
      AND evaluation.model_version_id = target.id
    FOR SHARE;
    IF candidate_eval.id IS NULL
       OR candidate_eval.target_definition <> 'DEMAND_SOLD_PLUS_LOST_V2'
       OR candidate_eval.mae IS NULL
       OR candidate_eval.sample_count <= 0
       OR candidate_eval.holdout_start <= target.training_end
       OR candidate_eval.holdout_start < target.holdout_start
       OR candidate_eval.holdout_fingerprint !~ '^[0-9a-f]{64}$'
       OR NOT EXISTS (
           SELECT 1
           FROM public.ml_model_versions AS baseline
           JOIN public.model_evaluations AS baseline_eval
             ON baseline_eval.model_version_id = baseline.id
           WHERE baseline.training_group_id = target.training_group_id
             AND baseline.model_type = 'LINEAR_REGRESSION'
             AND baseline.lifecycle_status = 'CANDIDATE'
             AND baseline_eval.holdout_fingerprint = candidate_eval.holdout_fingerprint
             AND baseline_eval.holdout_manifest = candidate_eval.holdout_manifest
             AND baseline_eval.holdout_start = candidate_eval.holdout_start
             AND baseline_eval.holdout_end = candidate_eval.holdout_end
             AND baseline_eval.data_origins = candidate_eval.data_origins
             AND baseline_eval.sample_count = candidate_eval.sample_count
       ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'A complete comparable RF/LR evaluation is required.';
    END IF;

    IF current_model.id IS NULL THEN
        IF p_active_evaluation_id IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'No current model exists for this comparison.';
        END IF;
    ELSE
        IF current_model.model_type <> 'RANDOM_FOREST'
           OR current_model.training_end >= candidate_eval.holdout_start
           OR current_model.holdout_start IS NULL
           OR current_model.holdout_start > candidate_eval.holdout_start THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'The current model cannot use this holdout.';
        END IF;

        SELECT evaluation.* INTO current_eval
        FROM public.model_evaluations AS evaluation
        WHERE evaluation.id = p_active_evaluation_id
          AND evaluation.model_version_id = current_model.id
        FOR SHARE;
        IF current_eval.id IS NULL
           OR current_eval.holdout_fingerprint IS DISTINCT FROM candidate_eval.holdout_fingerprint
           OR current_eval.holdout_manifest IS DISTINCT FROM candidate_eval.holdout_manifest
           OR current_eval.holdout_start IS DISTINCT FROM candidate_eval.holdout_start
           OR current_eval.holdout_end IS DISTINCT FROM candidate_eval.holdout_end
           OR current_eval.data_origins IS DISTINCT FROM candidate_eval.data_origins
           OR current_eval.sample_count IS DISTINCT FROM candidate_eval.sample_count
           OR current_eval.target_definition <> 'DEMAND_SOLD_PLUS_LOST_V2'
           OR current_eval.mae IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = '22023',
                MESSAGE = 'Candidate and current model evaluations are not comparable.';
        END IF;

        IF candidate_eval.mae > current_eval.mae THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001',
                MESSAGE = 'Candidate MAE exceeds the current model MAE on the same holdout.';
        END IF;

        UPDATE public.ml_model_versions AS model
        SET lifecycle_status = 'INACTIVE'
        WHERE model.id = current_model.id;
    END IF;

    UPDATE public.ml_model_versions AS model
    SET lifecycle_status = 'ACTIVE',
        activated_by = p_actor_user_id,
        activated_at = activation_time
    WHERE model.id = target.id;

    INSERT INTO public.system_logs (
        actor_user_id, event_type, entity_type, entity_id,
        outcome, severity, payload
    ) VALUES (
        p_actor_user_id, 'MODEL_CANDIDATE_ACTIVATED',
        'MODEL_VERSION', target.id, 'SUCCESS', 'INFO',
        jsonb_build_object(
            'bread_category_id', target.bread_category_id,
            'previous_active_model_version_id', current_model.id,
            'candidate_evaluation_id', candidate_eval.id,
            'active_evaluation_id', current_eval.id,
            'candidate_mae', candidate_eval.mae,
            'previous_mae', current_eval.mae,
            'holdout_fingerprint', candidate_eval.holdout_fingerprint
        )
    );

    RETURN QUERY SELECT
        target.id, 'ACTIVE'::text, current_model.id,
        candidate_eval.mae, current_eval.mae,
        candidate_eval.holdout_fingerprint, activation_time;
END;
$$;

REVOKE ALL ON FUNCTION public.activate_model_candidate_with_audit(
    uuid, uuid, uuid, uuid, uuid, text, boolean
) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.activate_model_candidate_with_audit(
    uuid, uuid, uuid, uuid, uuid, text, boolean
) TO service_role;


CREATE OR REPLACE FUNCTION public.restore_previous_model_with_audit(
    p_actor_user_id uuid,
    p_previous_model_version_id uuid,
    p_expected_active_model_version_id uuid,
    p_verified_artifact_sha256 text,
    p_confirmed boolean
)
RETURNS TABLE (
    model_version_id uuid,
    lifecycle_status text,
    previous_active_model_version_id uuid,
    restored_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    target public.ml_model_versions%ROWTYPE;
    current_model public.ml_model_versions%ROWTYPE;
    restoration_time timestamptz := now();
BEGIN
    IF p_confirmed IS DISTINCT FROM true THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Explicit restoration confirmation is required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles AS actor
        WHERE actor.user_id = p_actor_user_id
          AND actor.role = 'SYSTEM_ADMINISTRATOR'
          AND actor.account_status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '42501',
            MESSAGE = 'An active System Administrator is required.';
    END IF;

    SELECT model.* INTO target
    FROM public.ml_model_versions AS model
    WHERE model.id = p_previous_model_version_id;
    IF target.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0002',
            MESSAGE = 'The previous model does not exist.';
    END IF;

    -- The category lock serialises restoration with candidate activation.
    PERFORM 1 FROM public.bread_categories AS category
    WHERE category.id = target.bread_category_id
      AND category.is_active = true
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'An active bread category is required.';
    END IF;

    SELECT model.* INTO target
    FROM public.ml_model_versions AS model
    WHERE model.id = p_previous_model_version_id
    FOR UPDATE;
    SELECT model.* INTO current_model
    FROM public.ml_model_versions AS model
    WHERE model.bread_category_id = target.bread_category_id
      AND model.lifecycle_status = 'ACTIVE'
    FOR UPDATE;

    IF target.lifecycle_status <> 'INACTIVE'
       OR target.model_type <> 'RANDOM_FOREST'
       OR target.activated_by IS NULL
       OR target.activated_at IS NULL
       OR target.artifact_sha256 IS NULL
       OR target.artifact_sha256 IS DISTINCT FROM p_verified_artifact_sha256
       OR target.feature_version IS DISTINCT FROM 2
       OR target.target_definition <> 'DEMAND_SOLD_PLUS_LOST_V2'
       OR target.holdout_start IS NULL
       OR current_model.id IS NULL
       OR current_model.id IS DISTINCT FROM p_expected_active_model_version_id
       OR current_model.model_type <> 'RANDOM_FOREST'
       OR NOT EXISTS (
           SELECT 1 FROM public.model_evaluations AS evaluation
           WHERE evaluation.model_version_id = target.id
             AND evaluation.target_definition = 'DEMAND_SOLD_PLUS_LOST_V2'
             AND evaluation.holdout_start > target.training_end
             AND evaluation.sample_count > 0
             AND evaluation.mae IS NOT NULL
             AND evaluation.holdout_fingerprint ~ '^[0-9a-f]{64}$'
       ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'The previous or current model changed or is invalid.';
    END IF;

    UPDATE public.ml_model_versions AS model
    SET lifecycle_status = 'INACTIVE'
    WHERE model.id = current_model.id;

    UPDATE public.ml_model_versions AS model
    SET lifecycle_status = 'ACTIVE',
        activated_by = p_actor_user_id,
        activated_at = restoration_time
    WHERE model.id = target.id;

    INSERT INTO public.system_logs (
        actor_user_id, event_type, entity_type, entity_id,
        outcome, severity, payload
    ) VALUES (
        p_actor_user_id, 'MODEL_VERSION_RESTORED',
        'MODEL_VERSION', target.id, 'SUCCESS', 'INFO',
        jsonb_build_object(
            'bread_category_id', target.bread_category_id,
            'replaced_model_version_id', current_model.id,
            'restored_model_version_id', target.id,
            'previous_activation_at', target.activated_at
        )
    );

    RETURN QUERY SELECT
        target.id, 'ACTIVE'::text, current_model.id, restoration_time;
END;
$$;

REVOKE ALL ON FUNCTION public.restore_previous_model_with_audit(
    uuid, uuid, uuid, text, boolean
) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.restore_previous_model_with_audit(
    uuid, uuid, uuid, text, boolean
) TO service_role;


COMMIT;
