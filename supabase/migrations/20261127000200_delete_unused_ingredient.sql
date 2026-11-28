BEGIN;

CREATE FUNCTION public.delete_unused_ingredient(
  p_actor_user_id uuid, p_ingredient_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  recipe_count integer;
  active_recipe boolean;
  batch_history boolean;
  other_history boolean;
  balance_id uuid;
  balance numeric;
  ingredient_active boolean;
BEGIN
  PERFORM 1 FROM public.user_profiles
  WHERE user_id = p_actor_user_id AND role = 'SYSTEM_ADMINISTRATOR'
    AND account_status = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Administrator permission is required.';
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('smart-bakery-inventory-master', 0));

  SELECT is_active INTO ingredient_active FROM public.ingredients
  WHERE id = p_ingredient_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'Ingredient not found.';
  END IF;
  SELECT id, quantity_grams INTO balance_id, balance FROM public.inventory
  WHERE ingredient_id = p_ingredient_id FOR UPDATE;

  SELECT count(*), coalesce(bool_or(category.is_active), false)
  INTO recipe_count, active_recipe
  FROM public.recipes AS recipe JOIN public.bread_categories AS category
    ON category.id = recipe.bread_category_id
  WHERE recipe.ingredient_id = p_ingredient_id;
  SELECT EXISTS (SELECT 1 FROM public.inventory_batches
    WHERE ingredient_id = p_ingredient_id) INTO batch_history;
  SELECT coalesce(balance > 0, false)
    OR EXISTS (SELECT 1 FROM public.inventory_log WHERE inventory_id = balance_id)
    OR EXISTS (SELECT 1 FROM public.restock_request_items WHERE ingredient_id = p_ingredient_id)
    INTO other_history;

  IF recipe_count > 0 OR batch_history OR other_history THEN
    RETURN jsonb_build_object('deleted', false, 'recipeCount', recipe_count,
      'batchHistory', batch_history, 'otherHistory', other_history,
      'canDeactivate', ingredient_active AND NOT active_recipe);
  END IF;

  DELETE FROM public.inventory WHERE id = balance_id;
  DELETE FROM public.ingredients WHERE id = p_ingredient_id;
  INSERT INTO public.system_logs
    (actor_user_id, event_type, entity_type, entity_id, outcome, severity, payload)
  VALUES (p_actor_user_id, 'DELETE_UNUSED_INGREDIENT', 'ingredients',
    p_ingredient_id, 'SUCCESS', 'INFO', '{}'::jsonb);
  RETURN jsonb_build_object('deleted', true);
END;
$$;

REVOKE ALL ON FUNCTION public.delete_unused_ingredient(uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.delete_unused_ingredient(uuid, uuid) TO service_role;

COMMIT;
