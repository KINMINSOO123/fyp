import { HistorySelectionService, type DailySalesObservationRow } from
  "../prediction/history-selection.service.js";
import type { ReportRow } from "./report.service.js";

export type PlanningComparison = {
  status: "MATCHES" | "NO_MATCH";
  pairedCategoryDays: number;
  categoryCount: number;
  modelSurplus: number;
  historicalMeanSurplus: number;
  modelLostSales: number;
  historicalMeanLostSales: number;
  demandUnits: number;
  importedProxyPairs: number;
  excluded: { notModel: number; noEarlierHistory: number };
};

export function buildPlanningComparison(rows: ReportRow[],
  validModelResultIds: Set<string>,
  historyByCategory: Map<string, DailySalesObservationRow[]>): PlanningComparison {
  const selector = new HistorySelectionService();
  const result: PlanningComparison = {
    status: "NO_MATCH", pairedCategoryDays: 0, categoryCount: 0,
    modelSurplus: 0, historicalMeanSurplus: 0,
    modelLostSales: 0, historicalMeanLostSales: 0, demandUnits: 0,
    importedProxyPairs: 0, excluded: { notModel: 0, noEarlierHistory: 0 },
  };
  const categories = new Set<string>();
  for (const row of rows) {
    if (row.forecastHorizon !== "NEXT_DAY" ||
        !validModelResultIds.has(row.dailyResultId)) {
      result.excluded.notModel++;
      continue;
    }
    const earlier = selector.selectForCategory(
      historyByCategory.get(row.breadCategoryId) ?? [],
      row.breadCategoryId, row.date).observations;
    if (!earlier.length) {
      result.excluded.noEarlierHistory++;
      continue;
    }
    const priorDemand = earlier.map((item) =>
      item.unitsSold + (item.lostSales ?? 0));
    const historicalMean = Math.round(priorDemand.reduce((a, b) => a + b, 0) /
      priorDemand.length);
    const demand = row.unitsSold + row.lostSales;
    const predicted = row.predictedUnitsSold;
    result.modelSurplus += Math.max(0, predicted - demand);
    result.historicalMeanSurplus += Math.max(0, historicalMean - demand);
    result.modelLostSales += Math.max(0, demand - predicted);
    result.historicalMeanLostSales += Math.max(0, demand - historicalMean);
    result.demandUnits += demand;
    result.pairedCategoryDays++;
    if (earlier.some((item) => item.dataOrigin === "IMPORTED_HISTORICAL" &&
        item.lostSales === null)) result.importedProxyPairs++;
    categories.add(row.breadCategoryId);
  }
  result.categoryCount = categories.size;
  if (result.pairedCategoryDays) result.status = "MATCHES";
  return result;
}
