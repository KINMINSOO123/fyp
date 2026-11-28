import assert from "node:assert/strict";
import { test } from "node:test";
import { ReportExportAdapter } from "./report-export.adapter.js";
import type { StoredReportRow } from "./report.repo.js";
import { ReportService, buildReport } from "./report.service.js";

const first: StoredReportRow = {
  dailyResultId: "result-1", date: "2026-11-09",
  breadCategoryId: "category-1", breadCategoryName: "Bread, butter",
  displayOrder: 1, predictedUnitsSold: 100, produced: 120,
  unitsSold: 80, lostSales: 10, estimatedDemand: 90, leftover: 40,
  donated: 10, wasted: 5, remainingUnallocated: 25,
  salesPredictionError: -20,
  revenue: 8, ingredientCost: 11, grossProfit: -3,
  evaluationUnitsSold: 75, evaluationDataOrigin: "IMPORTED_HISTORICAL",
  simulationMethod: "INDEPENDENT_CURRENT_WEATHER_V3",
  forecastHorizon: "NEXT_DAY",
};
const second: StoredReportRow = {
  ...first, dailyResultId: "result-2", breadCategoryId: "category-2",
  breadCategoryName: "Roti", displayOrder: 2,
  predictedUnitsSold: 0, produced: 0, unitsSold: 0,
  lostSales: 0, estimatedDemand: 0, leftover: 0,
  donated: 0, wasted: 0, remainingUnallocated: 0,
  salesPredictionError: 0, revenue: 0, ingredientCost: 0, grossProfit: 0,
  evaluationUnitsSold: 0, evaluationDataOrigin: "SIMULATION_GENERATED",
  simulationMethod: "SYNTHETIC_HISTORICAL_REPLAY_V1",
  forecastHorizon: "NEXT_DAY",
};
const filters = { period: "DAY" as const, fromDate: "2026-11-09",
  toDate: "2026-11-09", breadCategoryId: null };

test("disposal evidence uses the report result dates, category, and exact reason", async () => {
  const categoryId = "12345678-1234-4123-8123-123456789abc";
  const calls: unknown[][] = [];
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async list() { throw new Error("Evidence should use the disposal read."); },
    async categories() { return []; },
    async completedDonations() { return new Map(); },
    async disposalReasonsByResult() { return []; },
    async todayAllocationEligibility() { return new Set(); },
    async disposalEvidence(from, to, id, reason) {
      calls.push([from, to, id, reason]);
      return [{ id: reason, resultDate: "2026-11-20", disposalDate: "2026-11-24",
        categoryName: "Roti", quantity: 2, notes: null }];
    },
  }, () => new Date("2026-11-26T01:00:00Z"));
  const query = { period: "CUSTOM", fromDate: "2026-11-18",
    toDate: "2026-11-22", breadCategoryId: categoryId };
  for (const reason of ["DAMAGED", "EXPIRED"]) {
    const records = await service.disposalEvidence({ ...query, reason });
    assert.equal(records[0]?.disposalDate, "2026-11-24");
  }
  await assert.rejects(service.disposalEvidence({ ...query, reason: "OTHER" }));
  assert.deepEqual(calls, [
    ["2026-11-18", "2026-11-22", categoryId, "DAMAGED"],
    ["2026-11-18", "2026-11-22", categoryId, "EXPIRED"],
  ]);
});

test("Home reads compact summaries with bakery-local expiry and history bounds", async () => {
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async list() { throw new Error("Home must not load the full report."); },
    async categories() { throw new Error("Home must not load full categories."); },
    async completedDonations() { return new Map(); },
    async disposalReasonsByResult() { return []; },
    async todayAllocationEligibility() { return new Set(); },
    async homeStockSummary(today, through) {
      assert.equal(today, "2026-11-26");
      assert.equal(through, "2026-11-29");
      return { lowStock: 2, expiringBatches: 4 };
    },
    async homeHistory(today, from) {
      assert.equal(today, "2026-11-26");
      assert.equal(from, "2025-11-26");
      return [{ date: today, predicted: 80, sold: 67 }];
    },
  }, () => new Date("2026-11-25T16:01:00Z"));
  assert.deepEqual(await service.homeStock("2026-11-26"), { lowStock: 2, expiringBatches: 4 });
  assert.deepEqual(await service.homeHistory("2026-11-26"),
    [{ date: "2026-11-26", predicted: 80, sold: 67 }]);
  await assert.rejects(service.homeStock("2026-11-25"));
  await assert.rejects(service.homeHistory("2026-11-25"));
});

test("daily records page with the selected filters while CSV includes every page", async () => {
  const category = "12345678-1234-4123-8123-123456789abc";
  const query = { period: "CUSTOM", fromDate: "2026-11-01", toDate: "2026-11-30",
    breadCategoryId: category };
  const rows = Array.from({ length: 26 }, (_, index) => ({
    ...second, breadCategoryId: category, dailyResultId: `result-${index}`,
    date: `2026-11-${String(26 - index).padStart(2, "0")}`,
  }));
  const calls: unknown[][] = [];
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async listRecordPage(from, to, id, offset, limit) {
      calls.push([from, to, id, offset, limit]);
      return rows.slice(offset, offset + limit);
    },
    async list(from, to, id) {
      calls.push([from, to, id]);
      return rows;
    },
    async categories() { return []; },
    async completedDonations() { return new Map(); },
    async disposalReasonsByResult() { return []; },
    async todayAllocationEligibility() { return new Set(); },
  }, () => new Date("2026-11-30T01:00:00Z"));
  const page1 = await service.dailyRecords({ ...query, page: "1" });
  assert.equal(page1.hasMore, true);
  assert.equal(page1.rows.length, 25);
  assert.equal(page1.rows[0]?.date, "2026-11-26");
  const page2 = await service.dailyRecords({ ...query, page: "2" });
  assert.equal(page2.hasMore, false);
  assert.deepEqual(page2.rows.map(row => row.date), ["2026-11-01"]);
  await assert.rejects(service.dailyRecords({ ...query, page: "0" }));

  const csv = new ReportExportAdapter().render(await service.get(query), "CSV");
  const data = csv.bytes.toString("utf8");
  assert.ok(data.includes(`"2026-11-01","${category}","Roti"`));
  assert.ok(data.includes(`"2026-11-26","${category}","Roti"`));
  assert.equal(data.trimEnd().split("\r\n").length, 27);
  assert.deepEqual(calls, [
    ["2026-11-01", "2026-11-30", category, 0, 26],
    ["2026-11-01", "2026-11-30", category, 25, 26],
    ["2026-11-01", "2026-11-30", category],
  ]);
});

test("accuracy endpoints apply bakery-local dates and category scope", async () => {
  const categoryId = "12345678-1234-4123-8123-123456789abc";
  const calls: Array<[string | null, string, string | null]> = [];
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async accuracyRows(from, to, category) {
      calls.push([from, to, category]);
      return from === "2026-11-23"
        ? [{ date: "2026-11-25", absoluteError: 2 }] : [];
    },
    async list() { throw new Error("Accuracy has its own matched read path."); },
    async categories() { return []; },
    async completedDonations() { return new Map(); },
    async disposalReasonsByResult() { return []; },
    async todayAllocationEligibility() { return new Set(); },
  }, () => new Date("2026-11-24T16:01:00Z"));
  assert.deepEqual(await service.predictionAccuracy({ period: "WEEK",
    breadCategoryId: categoryId }, false), {
    selected: { fromDate: "2026-11-23", toDate: "2026-11-25", sampleCount: 1, mae: 2 },
    previous: { fromDate: "2026-11-16", toDate: "2026-11-18", sampleCount: 0, mae: null },
  });
  assert.deepEqual(await service.predictionAccuracy({ breadCategoryId: categoryId }, true),
    { months: [] });
  assert.deepEqual(calls, [
    ["2026-11-23", "2026-11-25", categoryId],
    ["2026-11-16", "2026-11-18", categoryId],
    [null, "2026-11-25", categoryId],
  ]);
  await assert.rejects(service.predictionAccuracy({ period: "MONTH" }, true));
});

test("T-RPT-AUTO-01 [FR-RPT-01, FR-RPT-04, FR-RPT-05]: aggregates at result grain and keeps signed/error/null semantics", () => {
  const report = buildReport(filters, "Asia/Kuala_Lumpur",
    "2026-11-09T00:00:00.000Z", [first,
      { ...second, forecastHorizon: "SAME_DAY" }], new Map([["result-1", 10]]));
  assert.equal(report.totals.resultCount, 2);
  assert.equal(report.totals.salesPredictionError, -20);
  assert.equal(report.totals.leftover, 40);
  assert.equal(report.totals.wasted, 5);
  assert.equal(report.totals.grossProfit, -3);
  assert.equal(report.totals.grossProfitMarginPct, -37.5);
  assert.equal(report.totals.leftoverRatePct, 40 / 120 * 100);
  assert.equal(report.totals.discardedWasteRatePct, 5 / 120 * 100);
  assert.equal(report.totals.salesFulfilmentPct, 80 / 90 * 100);
  assert.equal(report.rows[0]?.evaluationPredictionError, -25);
  assert.equal(report.rows[0]?.evaluationDataOrigin, "IMPORTED_HISTORICAL");
  assert.equal(report.rows[1]?.leftoverRatePct, null);
  assert.equal(report.rows[1]?.salesFulfilmentPct, null);
  assert.equal(report.rows[1]?.grossProfitMarginPct, null);
  const empty = buildReport(filters, "Asia/Kuala_Lumpur", "now", [], new Map());
  assert.equal(empty.totals.grossProfitMarginPct, null);
});

test("T-RPT-AUTO-02 [FR-RPT-02, FR-RPT-03]: date, week and category filters reach one read model", async () => {
  const calls: Array<[string, string, string | null]> = [];
  const selectedResultIds: string[][] = [];
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async categories() { return []; },
    async completedDonations() { return new Map([["result-1", 10]]); },
    async todayAllocationEligibility() { return new Set<string>(); },
    async disposalReasonsByResult(ids) { selectedResultIds.push(ids); return [{ dailyResultId: "result-1",
      reasonCode: "LEGACY_UNCLASSIFIED", quantity: 5 }]; },
    async list(from, to, category) {
      calls.push([from, to, category]);
      return [first];
    },
  }, () => new Date("2026-11-08T17:00:00Z"));
  const category = "12345678-1234-4123-8123-123456789abc";
  const report = await service.get({ period: "WEEK", date: "2026-11-08",
    breadCategoryId: category });
  assert.deepEqual(report.filters, { period: "WEEK", fromDate: "2026-11-02",
    toDate: "2026-11-08", breadCategoryId: category });
  assert.deepEqual(calls, [["2026-11-02", "2026-11-08", category]]);
  assert.deepEqual(selectedResultIds, [["result-1"]]);
  await service.get({ period: "CUSTOM", fromDate: "2026-11-01",
    toDate: "2026-11-09" });
  assert.deepEqual(calls[1], ["2026-11-01", "2026-11-09", null]);
  for (const invalid of [
    { period: "MONTH" }, { period: "CUSTOM", fromDate: "2026-02-30",
      toDate: "2026-11-09" }, { date: "2026-11-10" },
    { role: "SYSTEM_ADMINISTRATOR" },
    { period: "CUSTOM", fromDate: "2026-11-09", toDate: "2026-11-01" },
  ]) {
    await assert.rejects(service.get(invalid),
      (error: unknown) => typeof error === "object" && error !== null &&
        "code" in error && error.code === "VALIDATION_ERROR");
  }
  assert.equal(calls.length, 2);
});

test("today actions ignore historical filters and disappear after allocation", async () => {
  const calls: Array<[string, string, string | null]> = [];
  let remaining = 25;
  const today = "2026-11-23";
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async categories() { return []; },
    async list(from, to, category) {
      calls.push([from, to, category]);
      return from === today ? [{ ...first, date: today,
        dailyResultId: "result-today", donated: 35 - remaining,
        remainingUnallocated: remaining }] : [first];
    },
    async completedDonations(ids) {
      return new Map(ids.map((id) => [id,
        id === "result-today" ? 35 - remaining : 10]));
    },
    async disposalReasonsByResult(ids) { return ids.map((id) => ({
      dailyResultId: id, reasonCode: "OTHER", quantity: 5,
    })); },
    async todayAllocationEligibility() {
      return new Set([first.breadCategoryId]);
    },
  }, () => new Date("2026-11-22T17:00:00Z"));
  const query = { period: "DAY", date: "2026-11-09",
    breadCategoryId: "12345678-1234-4123-8123-123456789abc" };
  const historical = await service.get(query);
  assert.equal(historical.filters.fromDate, "2026-11-09");
  const before = await service.todayActions();
  assert.equal(before.date, today);
  assert.equal(before.actions.find((action) =>
    action.kind === "ALLOCATION")?.affectedUnits, 25);
  remaining = 0;
  const after = await service.todayActions();
  assert.equal(after.actions.some((action) =>
    action.kind === "ALLOCATION"), false);
  assert.deepEqual(calls, [
    ["2026-11-09", "2026-11-09", query.breadCategoryId],
    [today, today, null],
    [today, today, null],
  ]);
});

test("today action lookup failure cannot turn into a false empty task list", async () => {
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async categories() { return []; },
    async list(from) {
      if (from === "2026-11-23") throw new Error("current-day lookup failed");
      return [first];
    },
    async completedDonations() { return new Map([["result-1", 10]]); },
    async disposalReasonsByResult() { return [{ dailyResultId: "result-1",
      reasonCode: "OTHER", quantity: 5 }]; },
    async todayAllocationEligibility() { throw new Error("not reached"); },
  }, () => new Date("2026-11-22T17:00:00Z"));
  const report = await service.get({ date: "2026-11-09" });
  assert.equal(report.totals.resultCount, 1);
  await assert.rejects(service.todayActions(), /current-day lookup failed/);
});

test("today tasks switch at Kuala Lumpur midnight", async () => {
  let now = new Date("2026-11-22T15:59:59Z");
  const queried: string[] = [];
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async categories() { return []; },
    async list(from) { queried.push(from); return []; },
    async completedDonations() { return new Map(); },
    async disposalReasonsByResult() { return []; },
    async todayAllocationEligibility() { return new Set<string>(); },
  }, () => now);
  const before = await service.todayActions();
  assert.equal(before.date, "2026-11-22");
  assert.equal(before.status, "NO_COMPLETED_RESULTS");
  assert.ok(Date.parse(before.nextBoundaryAt!) >= Date.parse("2026-11-22T16:00:00Z"));
  assert.ok(Date.parse(before.nextBoundaryAt!) < Date.parse("2026-11-22T16:00:01Z"));
  now = new Date("2026-11-22T16:00:01Z");
  const after = await service.todayActions();
  assert.equal(after.date, "2026-11-23");
  assert.deepEqual(queried, ["2026-11-22", "2026-11-23"]);
});

test("disposal reasons sum quantities using the selected report filters", async () => {
  const calls: Array<[string, string, string | null]> = [];
  const service = new ReportService({
    async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async categories() { return []; },
    async completedDonations() { return new Map([["result-1", 10]]); },
    async todayAllocationEligibility() { return new Set<string>(); },
    async disposalReasonsByResult() { return [{ dailyResultId: "result-1",
      reasonCode: "LEGACY_UNCLASSIFIED", quantity: 5 }]; },
    async list() { return [first]; },
    async disposalByReason(from, to, category) {
      calls.push([from, to, category]);
      return [{ reasonCode: "LEGACY_UNCLASSIFIED", quantity: 2 },
        { reasonCode: "EXPIRED", quantity: 3 }];
    },
  }, () => new Date("2026-11-09T06:00:00Z"));
  const report = await service.get({ period: "DAY", date: "2026-11-09" });
  assert.deepEqual(calls, [["2026-11-09", "2026-11-09", null]]);
  assert.deepEqual(report.disposalByReason.map((item) => [item.label, item.quantity]),
    [["Legacy / Unclassified", 2], ["Expired", 3]]);
  assert.equal(report.disposalByReason.reduce((sum, item) => sum + item.quantity, 0),
    report.totals.wasted);
});

test("T-RPT-AUTO-03 [FR-RPT-06, NFR-ACC-07]: CSV/PDF use same values and label simulated records", () => {
  const report = buildReport(filters, "Asia/Kuala_Lumpur",
    "2026-11-09T00:00:00.000Z", [first,
      { ...second, forecastHorizon: "SAME_DAY" }], new Map([["result-1", 10]]));
  const exporter = new ReportExportAdapter();
  const csv = exporter.render(report, "CSV");
  const pdf = exporter.render(report, "PDF");
  assert.equal(csv.contentType, "text/csv; charset=utf-8");
  assert.match(csv.bytes.toString("utf8"), /"Bread, butter"/);
  assert.match(csv.bytes.toString("utf8"), /SIMULATION_GENERATED/);
  assert.match(csv.bytes.toString("utf8"), /IMPORTED_HISTORICAL/);
  assert.match(csv.bytes.toString("utf8"), /forecast_horizon/);
  assert.match(csv.bytes.toString("utf8"), /"SAME_DAY"/);
  assert.match(csv.bytes.toString("utf8"), /Not Applicable/);
  assert.match(csv.bytes.toString("utf8"), /"-3"/);
  assert.match(pdf.bytes.toString("latin1"), /^%PDF-1\.4/);
  assert.match(pdf.bytes.toString("latin1"), /SIMULATED DATA/);
  assert.match(pdf.bytes.toString("latin1"), /SAME_DAY/);
  assert.match(pdf.bytes.toString("latin1"), /Gross profit RM -3\.00/);
  assert.match(pdf.bytes.toString("latin1"), /%%EOF/);
  const body = pdf.bytes.toString("latin1");
  const xrefOffset = Number(/startxref\n(\d+)\n%%EOF/.exec(body)?.[1]);
  assert.equal(body.slice(xrefOffset, xrefOffset + 4), "xref");
  const many = new Array(140).fill(first).map((row, index) => ({
    ...row, dailyResultId: `result-${index}`,
  }));
  const paged = exporter.render(buildReport(filters, "Asia/Kuala_Lumpur",
    "2026-11-09T00:00:00.000Z", many, new Map(many.map((row) =>
      [row.dailyResultId, 10]))), "PDF");
  assert.ok((paged.bytes.toString("latin1").match(/\/Type \/Page \/Parent/g) ??
    []).length > 1);
});

test("waste trend keeps surplus after handover and separates unfinished donations", () => {
  const example: StoredReportRow = { ...first, produced: 100, unitsSold: 80,
    leftover: 20, donated: 15, wasted: 5, remainingUnallocated: 0,
    estimatedDemand: 90, salesPredictionError: -20 };
  const complete = buildReport(filters, "Asia/Kuala_Lumpur", "now",
    [example], new Map([["result-1", 15]]));
  assert.equal(complete.rows[0]?.leftover, 20);
  assert.equal(complete.rows[0]?.completedDonated, 15);
  assert.equal(complete.rows[0]?.wasted, 5);
  assert.equal(complete.rows[0]?.trendToAllocate, 0);

  const pending = buildReport(filters, "Asia/Kuala_Lumpur", "now",
    [example], new Map([["result-1", 10]]));
  assert.equal(pending.rows[0]?.completedDonated, 10);
  assert.equal(pending.rows[0]?.unfinishedDonationUnits, 5);
  assert.equal(pending.rows[0]?.trendToAllocate, 5);
  assert.throws(() => buildReport(filters, "Asia/Kuala_Lumpur", "now",
    [example], new Map([["result-1", 16]])), /do not reconcile/);
  assert.throws(() => buildReport(filters, "Asia/Kuala_Lumpur", "now",
    [example, example], new Map([["result-1", 15]])), /Duplicate completed result/);
});
