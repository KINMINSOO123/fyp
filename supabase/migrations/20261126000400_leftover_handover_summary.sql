BEGIN;
CREATE OR REPLACE VIEW public.leftover_allocation_summary
WITH (security_invoker = true) AS
SELECT result.id AS daily_result_id, result.result_date,
       result.bread_category_id, category.name AS bread_category_name,
       result.produced, result.units_sold, result.leftover,
       COALESCE(donation.total, 0)::integer AS donated,
       COALESCE(waste.total, 0)::integer AS wasted,
       result.remaining_unallocated_leftover,
       COALESCE(donation.reserved, 0)::integer AS reserved_for_handover
FROM public.daily_results AS result
JOIN public.bread_categories AS category ON category.id = result.bread_category_id
LEFT JOIN (
  SELECT daily_result_id, sum(quantity) AS total,
         sum(quantity) FILTER (WHERE status IN ('PENDING', 'COLLECTED')) AS reserved
  FROM public.donations WHERE status <> 'CANCELLED'
  GROUP BY daily_result_id
) AS donation ON donation.daily_result_id = result.id
LEFT JOIN (
  SELECT daily_result_id, sum(quantity) AS total
  FROM public.waste_records GROUP BY daily_result_id
) AS waste ON waste.daily_result_id = result.id;
REVOKE ALL ON public.leftover_allocation_summary FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.leftover_allocation_summary TO service_role;

COMMIT;
