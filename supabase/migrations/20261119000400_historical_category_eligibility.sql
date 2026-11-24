BEGIN;

-- This is a replay eligibility boundary, not a normal prediction restriction.
-- Persist the agreed start for catalogue entries without validated May history.
ALTER TABLE public.bread_categories
  ADD COLUMN historical_first_eligible_date date;

UPDATE public.bread_categories AS category
SET historical_first_eligible_date = CASE WHEN EXISTS (
  SELECT 1 FROM public.daily_sales_records AS sale
  WHERE sale.bread_category_id = category.id
    AND sale.data_origin = 'IMPORTED_HISTORICAL'
    AND sale.is_validated = true
    AND sale.sales_date BETWEEN DATE '2026-05-02' AND DATE '2026-05-31'
) THEN DATE '2026-06-01' ELSE DATE '2026-11-19' END
WHERE category.historical_first_eligible_date IS NULL;

CREATE FUNCTION public.set_historical_category_start()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.historical_first_eligible_date IS NOT NULL THEN
    RAISE EXCEPTION 'Historical category start is assigned by the database';
  END IF;
  SELECT (now() AT TIME ZONE timezone)::date
    INTO NEW.historical_first_eligible_date
  FROM public.bakery_settings WHERE singleton_guard = true;
  IF NEW.historical_first_eligible_date IS NULL THEN
    RAISE EXCEPTION 'Bakery timezone is required for category creation';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER set_historical_category_start_on_insert
BEFORE INSERT ON public.bread_categories
FOR EACH ROW EXECUTE FUNCTION public.set_historical_category_start();

CREATE FUNCTION public.preserve_historical_category_start()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF NEW.historical_first_eligible_date IS DISTINCT FROM
     OLD.historical_first_eligible_date THEN
    RAISE EXCEPTION 'Historical category start is immutable';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER preserve_historical_category_start_on_update
BEFORE UPDATE OF historical_first_eligible_date ON public.bread_categories
FOR EACH ROW EXECUTE FUNCTION public.preserve_historical_category_start();

ALTER TABLE public.bread_categories
  ALTER COLUMN historical_first_eligible_date SET NOT NULL;

COMMIT;
