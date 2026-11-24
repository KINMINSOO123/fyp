import type { ReportRow } from "./report.service.js";
import type { SuggestedAction } from "./suggested-actions.js";

export type TodayActions = {
  date: string;
  status: "NO_COMPLETED_RESULTS" | "NO_ACTIONS" |
    "ELIGIBILITY_UNVERIFIED" | "MATCHES";
  actions: SuggestedAction[];
  hasUnverifiedBread: boolean;
  nextBoundaryAt?: string;
};

export function buildTodayActions(date: string, rows: ReportRow[],
  eligibleCategoryIds: Set<string>): TodayActions {
  if (rows.length === 0) {
    return { date, status: "NO_COMPLETED_RESULTS", actions: [],
      hasUnverifiedBread: false };
  }
  const candidates: Array<SuggestedAction & { order: number }> = [];
  let unverifiedLeftover = false;
  for (const row of rows) {
    if (row.date !== date) {
      throw new Error("Current-day action has a mismatched result date.");
    }
    if (row.remainingUnallocated > 0) {
      if (eligibleCategoryIds.has(row.breadCategoryId)) {
        candidates.push({
          kind: "ALLOCATION", order: row.displayOrder,
          title: "Allocate remaining bread",
          evidence: `${row.remainingUnallocated} units awaiting allocation · ${row.breadCategoryName}`,
          why: "Today's completed result has bread still unallocated. Confirm a handover or disposal in Leftovers & Donations.",
          actionLabel: "Manage leftovers", affectedUnits: row.remainingUnallocated,
          breadCategoryId: row.breadCategoryId,
          breadCategoryName: row.breadCategoryName,
          details: [
            { label: "Bakery date", value: date },
            { label: "Remaining", value: `${row.remainingUnallocated} units` },
            { label: "Source", value: "Completed simulated operation" },
          ],
        });
      } else {
        unverifiedLeftover = true;
      }
    }
    if (row.lostSales > 0) {
      candidates.push({
        kind: "PRODUCTION", order: row.displayOrder,
        title: "Review tomorrow's plan",
        evidence: `${row.lostSales} lost sales · ${row.breadCategoryName}`,
        why: "Review the editable plan and ingredient availability. This is evidence for a decision, not an automatic production increase.",
        actionLabel: "Review plan", affectedUnits: row.lostSales,
        breadCategoryId: row.breadCategoryId,
        breadCategoryName: row.breadCategoryName,
        details: [
          { label: "Bakery date", value: date },
          { label: "Lost sales", value: `${row.lostSales} simulated units` },
        ],
      });
    }
  }
  candidates.sort((a, b) =>
    (a.kind === "ALLOCATION" ? 0 : 1) -
      (b.kind === "ALLOCATION" ? 0 : 1) ||
    b.affectedUnits - a.affectedUnits || a.order - b.order ||
    (a.breadCategoryId ?? "").localeCompare(b.breadCategoryId ?? ""));
  const actions = candidates.map(({ order: _order, ...action }) => action);
  return { date,
    status: actions.length > 0 ? "MATCHES" : unverifiedLeftover ?
      "ELIGIBILITY_UNVERIFIED" : "NO_ACTIONS", actions,
    hasUnverifiedBread: unverifiedLeftover };
}
