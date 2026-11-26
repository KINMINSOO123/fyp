const dayMs = 86_400_000;

export type AccuracyRow = { date: string; absoluteError: number | null };
export type AccuracyRange = { fromDate: string; toDate: string };

function calendarDate(date: string) {
  return new Date(`${date}T00:00:00Z`);
}

function iso(date: Date) {
  return date.toISOString().slice(0, 10);
}

function addDays(date: string, days: number) {
  return iso(new Date(calendarDate(date).getTime() + days * dayMs));
}

function monthStart(date: string, offset = 0) {
  const value = calendarDate(date);
  value.setUTCDate(1);
  value.setUTCMonth(value.getUTCMonth() + offset);
  return iso(value);
}

export function accuracyRanges(period: string, range: AccuracyRange, today: string) {
  let selected = range;
  if (period === "MONTH") {
    const fromDate = monthStart(range.fromDate);
    const last = addDays(monthStart(fromDate, 1), -1);
    const previousFrom = monthStart(fromDate, -1);
    const previousLast = addDays(fromDate, -1);
    if (today <= last) {
      const elapsed = Math.min(calendarDate(today).getUTCDate(),
        calendarDate(previousLast).getUTCDate());
      return {
        selected: { fromDate, toDate: addDays(fromDate, elapsed - 1) },
        previous: { fromDate: previousFrom, toDate: addDays(previousFrom, elapsed - 1) },
      };
    }
    return { selected: { fromDate, toDate: last },
      previous: { fromDate: previousFrom, toDate: previousLast } };
  }
  if (period === "WEEK" && today < selected.toDate) {
    selected = { ...selected, toDate: today };
  }
  const previousTo = period === "WEEK"
    ? addDays(selected.toDate, -7) : addDays(selected.fromDate, -1);
  const length = (calendarDate(selected.toDate).getTime() -
    calendarDate(selected.fromDate).getTime()) / dayMs + 1;
  return { selected,
    previous: { fromDate: addDays(previousTo, 1 - length), toDate: previousTo } };
}

export function matchedForecastError(result: {
  date: string; categoryId: string; createdAt: string;
  predictionId: string; savedPrediction: number; unitsSold: number; lostSales: number;
}, prediction: {
  id: string; date: string; categoryId: string; createdAt: string; units: number;
} | null): number | null {
  if (!prediction ||
      prediction.id !== result.predictionId ||
      prediction.date !== result.date ||
      prediction.categoryId !== result.categoryId ||
      prediction.units !== result.savedPrediction ||
      ![prediction.units, result.unitsSold, result.lostSales]
        .every(value => Number.isSafeInteger(value) && value >= 0) ||
      !(Date.parse(prediction.createdAt) < Date.parse(result.createdAt))) {
    return null;
  }
  return Math.abs(result.unitsSold + result.lostSales - prediction.units);
}

export function accuracySummary(rows: AccuracyRow[]) {
  let sampleCount = 0;
  let errorSum = 0;
  for (const row of rows) {
    if (row.absoluteError === null) continue;
    sampleCount++;
    errorSum += row.absoluteError;
  }
  return { sampleCount, mae: sampleCount ? errorSum / sampleCount : null };
}

export function monthlyAccuracy(rows: AccuracyRow[]) {
  const byMonth = new Map<string, AccuracyRow[]>();
  for (const row of rows) {
    const month = monthStart(row.date);
    const bucket = byMonth.get(month) ?? [];
    bucket.push(row);
    byMonth.set(month, bucket);
  }
  const months = [...byMonth.keys()].sort();
  if (!months.length) return [];
  const series = [];
  for (let month = months[0]!; month <= months.at(-1)!; month = monthStart(month, 1)) {
    series.push({ month, ...accuracySummary(byMonth.get(month) ?? []) });
  }
  return series;
}
