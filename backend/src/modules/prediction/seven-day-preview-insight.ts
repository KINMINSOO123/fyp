type DailyUnits = { date: string; units: number };
type Conditions = ReadonlyMap<string, boolean>;

export function previewInsight(input: {
  history: DailyUnits[];
  forecast: DailyUnits[];
  previousDates: string[];
  wetDays: Conditions;
  holidays: Conditions;
  newCategoryUnits: number;
  comparable: boolean;
}) {
  const { history, forecast, previousDates, wetDays, holidays } = input;
  const average = (days: DailyUnits[]) =>
    days.reduce((sum, day) => sum + day.units, 0) / days.length;
  const direction = input.comparable && history.length
    ? Math.sign(average(forecast) - average(history)) : 0;
  const reason = (text: string) => ({ label: "Reason", text });
  if (direction > 0 && input.newCategoryUnits > 0 &&
      average(forecast) - input.newCategoryUnits / forecast.length <= average(history)) {
    return reason("Demand is expected to rise with the addition of new bread varieties.");
  }

  const dateShift = (conditions: Conditions) => {
    const futureDates = forecast.map(day => day.date);
    if (![...previousDates, ...futureDates].every(date => conditions.has(date))) return 0;
    return Math.sign(futureDates.filter(date => conditions.get(date)).length -
      previousDates.filter(date => conditions.get(date)).length);
  };
  const historicalEffect = (conditions: Conditions) => {
    const matching = history.filter(day => conditions.get(day.date) === true);
    const other = history.filter(day => conditions.get(day.date) === false);
    return matching.length && other.length
      ? Math.sign(average(matching) - average(other)) : 0;
  };
  const wetShift = dateShift(wetDays);
  if (direction && wetShift * -1 === direction && historicalEffect(wetDays) < 0) {
    return reason(`Demand tends to be lower on wet days, and ${wetShift > 0 ? "more" : "fewer"} are forecast.`);
  }
  const holidayShift = dateShift(holidays);
  if (direction && holidayShift * historicalEffect(holidays) === direction) {
    return reason(`${holidayShift > 0 ? "More" : "Fewer"} public holidays are expected, and demand usually ${historicalEffect(holidays) > 0 ? "rises" : "falls"} on holidays.`);
  }
  const weekday = (day: DailyUnits) => {
    const weekdayNumber = new Date(`${day.date}T00:00:00Z`).getUTCDay();
    return weekdayNumber >= 1 && weekdayNumber <= 5;
  };
  const recordedWeekdays = history.filter(weekday);
  const forecastWeekdays = forecast.filter(weekday);
  if (direction && recordedWeekdays.length && forecastWeekdays.length &&
      Math.sign(average(forecastWeekdays) - average(recordedWeekdays)) === direction) {
    return reason(`Average weekday demand is forecast to be ${direction > 0 ? "higher" : "lower"} than on recorded weekdays.`);
  }
  const peak = forecast.reduce((best, day) => day.units > best.units ? day : best);
  const date = new Intl.DateTimeFormat("en-GB", {
    day: "numeric", month: "short", timeZone: "UTC",
  }).format(new Date(`${peak.date}T00:00:00Z`));
  return { label: "Forecast insight", text: `Predicted demand is highest on ${date}.` };
}
