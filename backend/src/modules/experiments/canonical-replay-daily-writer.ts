export interface ReplayDayCounts {
  predictions: number;
  decisions: number;
  production: number;
  results: number;
  sales: number;
}

export interface ReplayDayStore {
  counts(date: string, runKey: string): Promise<ReplayDayCounts>;
  savePredictions(date: string, runKey: string): Promise<void>;
  receiveNeededStock(date: string, runKey: string): Promise<void>;
  confirmPlan(date: string, runKey: string): Promise<void>;
  completeDay(date: string, runKey: string): Promise<void>;
}

export class CanonicalReplayDailyWriter {
  constructor(private readonly store: ReplayDayStore) {}

  async run(date: string, runKey: string, categoryCount: number): Promise<void> {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) ||
        runKey.trim().length < 8 || !Number.isSafeInteger(categoryCount) ||
        categoryCount < 1) {
      throw new Error("Invalid historical replay day.");
    }
    let state = await this.store.counts(date, runKey);
    const complete = (value: number) => value === categoryCount;
    const partial = (value: number) => value !== 0 && !complete(value);
    if (Object.values(state).some(partial)) {
      throw new Error(`${date} has partial canonical operation records; inspect before retrying.`);
    }
    if (complete(state.results)) {
      if (!complete(state.predictions) || !complete(state.decisions) ||
          !complete(state.production) || !complete(state.sales)) {
        throw new Error(`${date} has incomplete links after POS completion.`);
      }
      return;
    }
    if (state.production || state.sales) {
      throw new Error(`${date} has production or sales without a complete POS result.`);
    }
    if (!state.predictions) {
      await this.store.savePredictions(date, runKey);
      state = await this.store.counts(date, runKey);
      if (!complete(state.predictions)) {
        throw new Error(`${date} prediction save did not produce every category.`);
      }
    }
    if (!state.decisions) {
      await this.store.receiveNeededStock(date, runKey);
      await this.store.confirmPlan(date, runKey);
      state = await this.store.counts(date, runKey);
      if (!complete(state.decisions)) {
        throw new Error(`${date} plan confirmation did not cover every category.`);
      }
    }
    await this.store.completeDay(date, runKey);
    state = await this.store.counts(date, runKey);
    if (!complete(state.predictions) || !complete(state.decisions) ||
        !complete(state.production) || !complete(state.results) ||
        !complete(state.sales)) {
      throw new Error(`${date} POS completion did not produce a complete canonical day.`);
    }
  }
}
