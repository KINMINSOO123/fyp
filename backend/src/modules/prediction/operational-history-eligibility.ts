import type { DailySalesObservationRow } from "./history-selection.service.js";

export interface OperationalResultSource {
  result_date: string;
  bread_category_id: string;
  units_sold: number;
  lost_sales: number;
  simulation_method: string;
  simulation_snapshot: Record<string, unknown> | null;
}

const normalMethods = new Set([
  "PREDICTION_SCALED_V1",
  "INDEPENDENT_BASELINE_V2",
  "INDEPENDENT_CURRENT_WEATHER_V3",
  "SYNTHETIC_HISTORICAL_REPLAY_V1",
]);

export function eligibleCompletedSimulation(
  sale: DailySalesObservationRow,
  result: OperationalResultSource | undefined,
): boolean {
  if (!result || result.result_date !== sale.salesDate ||
      result.bread_category_id !== sale.breadCategoryId ||
      result.units_sold !== sale.unitsSold ||
      !Number.isSafeInteger(result.lost_sales) || result.lost_sales < 0 ||
      !Number.isSafeInteger(result.units_sold + result.lost_sales)) return false;
  return normalMethods.has(result.simulation_method) &&
    (result.simulation_method === "PREDICTION_SCALED_V1" ||
      result.simulation_snapshot !== null);
}
