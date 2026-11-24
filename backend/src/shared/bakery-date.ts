export function bakeryDate(now: Date, timezone: string): string {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: timezone, year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(now);
  const get = (type: string) => parts.find((part) => part.type === type)?.value;
  return `${get("year")}-${get("month")}-${get("day")}`;
}

export function nextBakeryBoundary(now: Date, timezone: string): string {
  const today = bakeryDate(now, timezone);
  let low = now.getTime();
  let high = low + 48 * 60 * 60 * 1000;
  while (high - low > 1000) {
    const middle = Math.floor((low + high) / 2);
    if (bakeryDate(new Date(middle), timezone) === today) low = middle;
    else high = middle;
  }
  return new Date(high).toISOString();
}
