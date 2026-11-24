import assert from "node:assert/strict";
import { test } from "node:test";
import type { DailySalesObservationRow } from "./history-selection.service.js";
import { eligibleCompletedSimulation,
  type OperationalResultSource } from "./operational-history-eligibility.js";

const sale: DailySalesObservationRow = {
  id: "sale", breadCategoryId: "bread", salesDate: "2026-06-01",
  unitsSold: 0, dataOrigin: "SIMULATION_GENERATED", isValidated: true,
  sourceDailyResultId: "result", externalSourceReference: null,
};
const result: OperationalResultSource = {
  result_date: sale.salesDate, bread_category_id: sale.breadCategoryId,
  units_sold: sale.unitsSold,
  lost_sales: 0,
  simulation_method: "SYNTHETIC_HISTORICAL_REPLAY_V1",
  simulation_snapshot: { method: "SYNTHETIC_HISTORICAL_REPLAY_V1" },
};

test("completed historical simulation enters ordinary history by canonical result link", () => {
  assert.equal(eligibleCompletedSimulation(sale, result), true);
  assert.equal(eligibleCompletedSimulation(sale, {
    ...result, bread_category_id: "other",
  }), false);
  assert.equal(eligibleCompletedSimulation(sale, {
    ...result, units_sold: 1,
  }), false);
  assert.equal(eligibleCompletedSimulation(sale, {
    ...result, result_date: "2026-06-02",
  }), false);
});

test("ordinary completed simulation methods are eligible; unknown methods are not", () => {
  assert.equal(eligibleCompletedSimulation(sale, {
    ...result, simulation_method: "INDEPENDENT_CURRENT_WEATHER_V3",
    simulation_snapshot: { method: "INDEPENDENT_CURRENT_WEATHER_V3" },
  }), true);
  assert.equal(eligibleCompletedSimulation(sale, {
    ...result, simulation_method: "INDEPENDENT_BASELINE_V2",
    simulation_snapshot: null,
  }), false);
  assert.equal(eligibleCompletedSimulation(sale, {
    ...result, simulation_method: "UNRELATED_METHOD",
  }), false);
});
