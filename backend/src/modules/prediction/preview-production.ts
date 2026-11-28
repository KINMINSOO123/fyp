export interface PreviewProductionRow {
  categoryId: string;
  date: string;
  units: number;
}

function key(categoryId: string, date: string): string {
  return `${categoryId}:${date}`;
}

function weekday(date: string): string {
  return String(new Date(`${date}T00:00:00Z`).getUTCDay());
}

export function previewProduction(
  confirmed: PreviewProductionRow[],
  recent: PreviewProductionRow[],
) {
  const plans = new Map(confirmed.map(row => [key(row.categoryId, row.date), row.units]));
  const totals = new Map<string, { units: number; count: number }>();
  for (const row of recent) {
    const id = key(row.categoryId, weekday(row.date));
    const total = totals.get(id) ?? { units: 0, count: 0 };
    total.units += row.units;
    total.count++;
    totals.set(id, total);
  }
  return (categoryId: string, date: string, demand: number) => {
    const confirmedUnits = plans.get(key(categoryId, date));
    const history = totals.get(key(categoryId, weekday(date)));
    const productionUnits = confirmedUnits ?? (history
      ? Math.round(history.units / history.count) : null);
    return {
      productionUnits,
      productionSource: confirmedUnits !== undefined ? "CONFIRMED_PLAN"
        : productionUnits !== null ? "RECENT_PRODUCTION" : null,
      projectedLeftovers: productionUnits !== null ? Math.max(0, productionUnits - demand) : null,
    };
  };
}
