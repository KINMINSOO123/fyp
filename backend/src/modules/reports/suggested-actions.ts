import { AppError } from "../../shared/AppError.js";
import type { ReportRow } from "./report.service.js";

export const SUGGESTION_RULES = {
  minimumCompletedDays: 7,
  minimumSurplusDays: 3,
  minimumSurplusRate: 0.10,
  maximumLostDemandRate: 0.05,
  minimumDonatedSurplusShare: 0.50,
} as const;

export type DisposalEvidence = {
  dailyResultId: string; reasonCode: string | null; quantity: number;
};
export type SuggestedAction = {
  kind: "PRODUCTION" | "DONATION" | "DISPOSAL" | "BALANCE" | "ALLOCATION";
  title: string; evidence: string; why: string; actionLabel: string;
  affectedUnits: number; breadCategoryId: string | null;
  breadCategoryName: string | null;
  details: Array<{ label: string; value: string }>;
};
export type SuggestionResult = {
  status: "NO_COMPLETED_RESULTS" | "INSUFFICIENT_HISTORY" |
    "MISSING_LOST_SALES" | "NO_MATCH" | "MATCHES";
  actions: SuggestedAction[];
};

type Category = { id: string; name: string; order: number; rows: ReportRow[];
  disposal: Map<string, number> };
const pct = (value: number) => `${(value * 100).toFixed(1)}%`;
const sum = (rows: ReportRow[], field: (row: ReportRow) => number) =>
  rows.reduce((total, row) => total + field(row), 0);

export function buildSuggestedActions(rows: ReportRow[],
  disposals: DisposalEvidence[]): SuggestionResult {
  if (rows.length === 0) return { status: "NO_COMPLETED_RESULTS", actions: [] };
  const byResult = new Map<string, ReportRow>();
  const categoryDays = new Set<string>();
  const byCategory = new Map<string, Category>();
  for (const row of rows) {
    if (byResult.has(row.dailyResultId)) throw new AppError(503,
      "SUGGESTED_ACTIONS_INCONSISTENT", "Duplicate completed result.");
    const categoryDay = `${row.breadCategoryId}|${row.date}`;
    if (categoryDays.has(categoryDay)) throw new AppError(503,
      "SUGGESTED_ACTIONS_INCONSISTENT", "Duplicate completed category-day.");
    categoryDays.add(categoryDay);
    byResult.set(row.dailyResultId, row);
    let category = byCategory.get(row.breadCategoryId);
    if (!category) {
      category = { id: row.breadCategoryId, name: row.breadCategoryName,
        order: row.displayOrder, rows: [], disposal: new Map() };
      byCategory.set(row.breadCategoryId, category);
    }
    category.rows.push(row);
  }
  const wasteByResult = new Map<string, number>();
  for (const disposal of disposals) {
    const row = byResult.get(disposal.dailyResultId);
    if (!row || !Number.isSafeInteger(disposal.quantity) || disposal.quantity <= 0) {
      throw new AppError(503, "SUGGESTED_ACTIONS_INCONSISTENT",
        "Disposal evidence does not match completed results.");
    }
    wasteByResult.set(row.dailyResultId,
      (wasteByResult.get(row.dailyResultId) ?? 0) + disposal.quantity);
    const category = byCategory.get(row.breadCategoryId)!;
    const code = disposal.reasonCode ?? "LEGACY_UNCLASSIFIED";
    category.disposal.set(code,
      (category.disposal.get(code) ?? 0) + disposal.quantity);
  }
  for (const row of rows) {
    if ((wasteByResult.get(row.dailyResultId) ?? 0) !== row.wasted) {
      throw new AppError(503, "SUGGESTED_ACTIONS_INCONSISTENT",
        "Disposal evidence does not reconcile with recorded waste.");
    }
  }

  const candidates: Array<SuggestedAction & { order: number }> = [];
  const categories = [...byCategory.values()];
  for (const category of categories) {
    const data = category.rows;
    const surplus = sum(data, (row) => row.leftover);
    const produced = sum(data, (row) => row.produced);
    const surplusDays = data.filter((row) => row.leftover > 0).length;
    const completedDonated = sum(data, (row) => row.completedDonated);
    const lostKnown = data.every((row) => row.lostSales !== null &&
      row.lostSales !== undefined);
    const lost = lostKnown ? sum(data, (row) => row.lostSales) : null;
    const demand = lostKnown ? sum(data, (row) => row.unitsSold + row.lostSales) : null;
    const recurring = surplusDays >= SUGGESTION_RULES.minimumSurplusDays;
    const donatedMainly = recurring && surplus > 0 &&
      completedDonated / surplus >= SUGGESTION_RULES.minimumDonatedSurplusShare;
    const productionEligible = data.length >= SUGGESTION_RULES.minimumCompletedDays &&
      recurring && produced > 0 && demand !== null && demand > 0 &&
      lost !== null && surplus / produced >= SUGGESTION_RULES.minimumSurplusRate &&
      lost / demand <= SUGGESTION_RULES.maximumLostDemandRate;
    if (productionEligible) {
      candidates.push({ kind: "PRODUCTION", order: category.order,
        breadCategoryId: category.id, breadCategoryName: category.name,
        title: `Review ${category.name} production`,
        evidence: `Surplus on ${surplusDays} of ${data.length} days · ${surplus} units · ${pct(surplus / produced)} surplus rate${donatedMainly ? ` · ${completedDonated} donated` : ""}`,
        why: `Lost-demand rate was ${pct(lost! / demand!)} (${lost} lost of ${demand} demand). Review the next production plan; donation uses surplus but does not erase it. These are simulated results, not a measured real-world cause.`,
        actionLabel: "Review production", affectedUnits: surplus,
        details: [
          { label: "Completed days", value: `${data.length}` },
          { label: "Produced", value: `${produced} units` },
          { label: "Surplus", value: `${surplus} units` },
          { label: "Completed donations", value: `${completedDonated} units` },
          { label: "Lost sales", value: `${lost} units` },
        ] });
    } else if (donatedMainly) {
      candidates.push({ kind: "DONATION", order: category.order,
        breadCategoryId: category.id, breadCategoryName: category.name,
        title: `Review ${category.name} donated surplus`,
        evidence: `${completedDonated} of ${surplus} surplus units donated · surplus on ${surplusDays} days`,
        why: "Completed donations keep surplus bread in use. Review its production volume without assuming all categories need less bread. These are simulated results.",
        actionLabel: "View evidence", affectedUnits: completedDonated,
        details: [
          { label: "Surplus", value: `${surplus} units` },
          { label: "Completed donations", value: `${completedDonated} units` },
          { label: "Surplus days", value: `${surplusDays} of ${data.length}` },
        ] });
    }
    const quality = (category.disposal.get("QUALITY_ISSUE") ?? 0) +
      (category.disposal.get("DAMAGED") ?? 0);
    const expired = category.disposal.get("EXPIRED") ?? 0;
    if (quality + expired > 0) {
      const reasons = [
        ...(quality > 0 ? [`${quality} quality/damage units`] : []),
        ...(expired > 0 ? [`${expired} expired-bread units`] : []),
      ];
      candidates.push({ kind: "DISPOSAL", order: category.order,
        breadCategoryId: category.id, breadCategoryName: category.name,
        title: `Review ${category.name} disposal`,
        evidence: reasons.join(" · "),
        why: [
          ...(quality > 0 ? ["Recorded quality/damage reasons suggest checking preparation, storage or packaging."] : []),
          ...(expired > 0 ? ["Recorded expired-bread reasons suggest checking bread shelf life, storage and donation timing."] : []),
          "Recorded reasons are evidence, not proof of the underlying cause. They do not indicate ingredient expiry.",
        ].join(" "),
        actionLabel: "View reasons", affectedUnits: quality + expired,
        details: [
          { label: "Quality issue", value: `${category.disposal.get("QUALITY_ISSUE") ?? 0} units` },
          { label: "Damaged", value: `${category.disposal.get("DAMAGED") ?? 0} units` },
          { label: "Expired bread", value: `${expired} units` },
        ] });
    }
  }
  const surplusCategories = categories.filter((item) =>
    sum(item.rows, (row) => row.leftover) > 0).sort((a, b) =>
    sum(b.rows, (row) => row.leftover) - sum(a.rows, (row) => row.leftover) ||
    a.order - b.order || a.id.localeCompare(b.id));
  const lostCategories = categories.filter((item) =>
    item.rows.every((row) => row.lostSales !== null && row.lostSales !== undefined) &&
    sum(item.rows, (row) => row.lostSales) > 0).sort((a, b) =>
    sum(b.rows, (row) => row.lostSales) - sum(a.rows, (row) => row.lostSales) ||
    a.order - b.order || a.id.localeCompare(b.id));
  if (surplusCategories.length > 0 && lostCategories.length > 0) {
    const surplusCategory = surplusCategories[0]!;
    const lostCategory = lostCategories[0]!;
    const surplus = sum(surplusCategory.rows, (row) => row.leftover);
    const lost = sum(lostCategory.rows, (row) => row.lostSales);
    candidates.push({ kind: "BALANCE", order: Math.min(surplusCategory.order,
      lostCategory.order), breadCategoryId: null, breadCategoryName: null,
      title: "Check category balance",
      evidence: `${surplusCategory.name}: ${surplus} surplus · ${lostCategory.name}: ${lost} lost sales`,
      why: "Review production allocation by category. Aggregate surplus and lost sales do not mean every category needs less production. These are simulated outcomes.",
      actionLabel: "View categories", affectedUnits: surplus + lost,
      details: [
        { label: "Surplus category", value: `${surplusCategory.name}: ${surplus} units` },
        { label: "Lost-sales category", value: `${lostCategory.name}: ${lost} units` },
      ] });
  }
  const rank = { PRODUCTION: 0, DISPOSAL: 1, BALANCE: 2,
    DONATION: 3, ALLOCATION: 4 };
  candidates.sort((a, b) => b.affectedUnits - a.affectedUnits ||
    rank[a.kind] - rank[b.kind] || a.order - b.order ||
    (a.breadCategoryId ?? "").localeCompare(b.breadCategoryId ?? ""));
  const actions = candidates.slice(0, 3).map(({ order: _order, ...item }) => item);
  const hasMissingLostSales = categories.some((item) => item.rows.some((row) =>
    row.lostSales === null || row.lostSales === undefined));
  return { status: actions.length > 0 ? "MATCHES" :
    hasMissingLostSales ? "MISSING_LOST_SALES" :
    categories.every((item) => item.rows.length < SUGGESTION_RULES.minimumCompletedDays)
      ? "INSUFFICIENT_HISTORY" : "NO_MATCH", actions };
}
