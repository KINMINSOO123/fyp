BEGIN;

-- A swap has a temporary duplicate until the original row finishes updating.
ALTER TABLE public.bread_categories
  DROP CONSTRAINT bread_categories_display_order_key,
  ADD CONSTRAINT bread_categories_display_order_key
    UNIQUE (display_order) DEFERRABLE INITIALLY IMMEDIATE;

CREATE FUNCTION public.swap_bread_category_position()
RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE
  occupied_id uuid;
BEGIN
  -- The reciprocal update invokes this trigger again. It only needs to write
  -- the old position, which the outer update will vacate.
  IF pg_catalog.pg_trigger_depth() > 1 THEN
    RETURN NEW;
  END IF;

  SELECT id INTO occupied_id
  FROM public.bread_categories
  WHERE display_order = NEW.display_order AND id <> OLD.id
  FOR UPDATE;

  IF occupied_id IS NOT NULL THEN
    SET CONSTRAINTS public.bread_categories_display_order_key DEFERRED;
    UPDATE public.bread_categories
    SET display_order = OLD.display_order
    WHERE id = occupied_id;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER swap_bread_category_position
  BEFORE UPDATE OF display_order ON public.bread_categories
  FOR EACH ROW
  WHEN (OLD.display_order IS DISTINCT FROM NEW.display_order)
  EXECUTE FUNCTION public.swap_bread_category_position();

COMMIT;
