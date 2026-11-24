BEGIN;

ALTER TABLE public.waste_records
  ADD COLUMN reason_code text,
  ADD COLUMN notes text,
  ADD CONSTRAINT waste_reason_code_check CHECK (reason_code IS NULL OR
    reason_code IN ('OVERPRODUCTION','EXPIRED','QUALITY_ISSUE','DAMAGED','OTHER')),
  ADD CONSTRAINT waste_notes_length_check CHECK (notes IS NULL OR length(notes) <= 500);

CREATE FUNCTION public.allocate_structured_waste_with_audit(
  p_actor_user_id uuid, p_daily_result_id uuid, p_quantity integer,
  p_reason_code text, p_notes text, p_request_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE result jsonb; allocation_id uuid;
BEGIN
  IF p_reason_code IS NULL OR p_reason_code NOT IN
      ('OVERPRODUCTION','EXPIRED','QUALITY_ISSUE','DAMAGED','OTHER') OR
     (p_notes IS NOT NULL AND length(p_notes) > 500) THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid disposal reason or notes.';
  END IF;
  result := public.allocate_leftover_with_audit(
    p_actor_user_id, 'WASTE', p_daily_result_id, p_quantity,
    NULL::uuid, p_reason_code, p_notes, true, p_request_id);
  allocation_id := (result->>'allocationId')::uuid;
  UPDATE public.waste_records SET reason_code = p_reason_code,
    notes = NULLIF(pg_catalog.btrim(p_notes), '')
    WHERE id = allocation_id AND
      (reason_code IS NULL OR reason_code = p_reason_code);
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = 'P1003', MESSAGE = 'Disposal request conflicts with saved reason.';
  END IF;
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.allocate_structured_waste_with_audit(
  uuid,uuid,integer,text,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.allocate_structured_waste_with_audit(
  uuid,uuid,integer,text,text,uuid) TO service_role;

CREATE FUNCTION public.report_disposal_by_reason(
  p_from_date date, p_to_date date, p_bread_category_id uuid DEFAULT NULL
) RETURNS TABLE(reason_code text, quantity bigint)
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  SELECT COALESCE(w.reason_code, 'LEGACY_UNCLASSIFIED'), SUM(w.quantity)::bigint
  FROM public.waste_records w
  JOIN public.daily_results r ON r.id = w.daily_result_id
  WHERE r.result_date BETWEEN p_from_date AND p_to_date
    AND (p_bread_category_id IS NULL OR r.bread_category_id = p_bread_category_id)
  GROUP BY COALESCE(w.reason_code, 'LEGACY_UNCLASSIFIED');
$$;
REVOKE ALL ON FUNCTION public.report_disposal_by_reason(date,date,uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.report_disposal_by_reason(date,date,uuid)
  TO service_role;

COMMIT;
