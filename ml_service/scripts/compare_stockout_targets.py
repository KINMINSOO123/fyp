"""Read-only comparison of sold versus observable synthetic demand targets."""

import hashlib
import json
from dataclasses import dataclass
from datetime import date, timedelta
from math import sqrt
from pathlib import Path
from uuid import uuid5, NAMESPACE_URL

from sklearn.ensemble import RandomForestRegressor
from sklearn.linear_model import LinearRegression

from app.services.confidence_service import ConfidenceService
from app.services.feature_preparation_service import FeaturePreparationService
from app.services.model_metrics_service import ModelMetricsService


ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "data/experiments/stockout-comparison-source-v1.json"
OUTPUT = ROOT / "data/experiments/stockout-comparison-results-v1.json"


@dataclass(frozen=True)
class Factors:
    weekday_factor: float
    monsoon_factor: float
    weather_factor: float
    holiday_factor: float


@dataclass(frozen=True)
class Observation:
    sales_date: date
    units_sold: int
    context_factors: Factors | None


def parsed_factors(raw: dict | None) -> Factors | None:
    if raw is None:
        return None
    return Factors(*(float(raw[key]) for key in (
        "weekdayFactor", "monsoonFactor", "weatherFactor", "holidayFactor"
    )))


def model_prediction(model: RandomForestRegressor, features: list[float]) -> int:
    return ConfidenceService.calculate([
        float(tree.predict([features])[0]) for tree in model.estimators_
    ]).predicted_units_sold


def evaluate(model: RandomForestRegressor | LinearRegression,
             features: list[list[float]], actual: list[int]) -> dict:
    if isinstance(model, RandomForestRegressor):
        values = [model_prediction(model, row) for row in features]
    else:
        values = [max(0, int(float(value) + 0.5))
                  for value in model.predict(features)]
    metrics = ModelMetricsService.calculate(actual, values)
    return {"mae": metrics.mae, "rmse": metrics.rmse,
            "mape": metrics.mape, "rSquared": metrics.r_squared,
            "sampleCount": metrics.sample_count}


def run_branch(category: dict, source_rows: list[dict], branch: str,
               dates: list[date]) -> tuple[list[dict], list[dict]]:
    by_date = {date.fromisoformat(row["date"]): row for row in source_rows}
    if len(by_date) != len(source_rows) or len(source_rows) != 195:
        raise ValueError("Category history must contain exactly 195 distinct dates.")
    selected: list[Observation] = []
    for row in source_rows:
        day = date.fromisoformat(row["date"])
        target = row["unitsSold"] if branch == "A_UNITS_SOLD" or day < dates[0] \
            else row["simulatedDemand"]
        if type(target) is not int or target < 0:
            raise ValueError("Invalid saved branch target.")
        selected.append(Observation(day, target, parsed_factors(row["contextFactors"])))
    selected.sort(key=lambda item: item.sales_date)
    active = None
    active_meta = None
    daily: list[dict] = []
    weekly: list[dict] = []
    for day in dates:
        prior = [item for item in selected if item.sales_date < day]
        if len(prior) < 30:
            raise ValueError("Weekly training needs 30 earlier dates.")
        if day.weekday() == 0:
            holdout_count = -(-len(prior) // 5)
            holdout_start = prior[-holdout_count].sales_date
            train_x, train_y, _, _ = FeaturePreparationService.training_rows(
                prior, holdout_start
            )
            rf = RandomForestRegressor(
                n_estimators=64, min_samples_leaf=2, random_state=42, n_jobs=1
            ).fit(train_x, train_y)
            lr = LinearRegression().fit(train_x, train_y)
            common_start = max(holdout_start,
                               active_meta["holdoutStart"] if active_meta else holdout_start,
                               active_meta["trainingEnd"] + timedelta(days=1)
                               if active_meta else holdout_start)
            _, _, test_x, test_y = FeaturePreparationService.training_rows(
                prior, common_start
            )
            candidate_score = evaluate(rf, test_x, test_y)
            lr_score = evaluate(lr, test_x, test_y)
            active_score = evaluate(active, test_x, test_y) if active else None
            accepted = active_score is None or candidate_score["mae"] <= active_score["mae"]
            candidate_id = str(uuid5(NAMESPACE_URL,
                f"stockout-comparison-v1:{branch}:{category['id']}:{day}:RF"))
            if accepted:
                active = rf
                active_meta = {"modelVersionId": candidate_id,
                               "trainingEnd": prior[-holdout_count - 1].sales_date,
                               "holdoutStart": holdout_start}
            weekly.append({"date": day.isoformat(), "categoryId": category["id"],
                           "branch": branch, "target": "units_sold" if branch.startswith("A")
                           else "saved_simulated_demand", "candidateModelVersionId": candidate_id,
                           "fitThrough": prior[-holdout_count - 1].sales_date.isoformat(),
                           "holdoutStart": common_start.isoformat(),
                           "holdoutEnd": prior[-1].sales_date.isoformat(),
                           "candidateRF": candidate_score, "baselineLR": lr_score,
                           "priorActiveRF": active_score, "activated": accepted,
                           "activeModelVersionId": active_meta["modelVersionId"]})
        if active is None or active_meta["trainingEnd"] >= day:
            raise ValueError("Only an earlier activated model may predict.")
        current = by_date[day]
        factors = parsed_factors(current["contextFactors"])
        if factors is None:
            raise ValueError("Replay target context is missing.")
        prediction = model_prediction(active,
            FeaturePreparationService.for_date(day, prior, factors))
        daily.append({"date": day.isoformat(), "categoryId": category["id"],
                      "branch": branch, "predictedUnits": prediction,
                      "savedSimulatedDemand": current["simulatedDemand"],
                      "modelVersionId": active_meta["modelVersionId"]})
    return daily, weekly


def monthly(rows: list[dict], branch: str) -> list[dict]:
    output = []
    for month in sorted({row["date"][:7] for row in rows}):
        group = [row for row in rows if row["date"].startswith(month)
                 and row["branch"] == branch]
        errors = [row["savedSimulatedDemand"] - row["predictedUnits"]
                  for row in group]
        output.append({"month": month, "branch": branch, "categoryDays": len(errors),
                       "mae": sum(map(abs, errors)) / len(errors),
                       "rmse": sqrt(sum(value * value for value in errors) /
                                    len(errors))})
    return output


def main() -> None:
    source_bytes = SOURCE.read_bytes()
    source = json.loads(source_bytes)
    if source["label"] != "SYNTHETIC_STOCKOUT_COMPARISON_SOURCE_V1" or \
       source["firstDate"] != "2026-06-01" or \
       source["lastDate"] != "2026-11-12" or \
       len(source["observations"]) != 1560:
        raise ValueError("Unexpected completed replay source.")
    start, end = date(2026, 6, 1), date(2026, 11, 12)
    dates = [start + timedelta(days=index) for index in range((end-start).days+1)]
    daily, weekly = [], []
    for category in source["categories"]:
        category_rows = [row for row in source["observations"]
                         if row["categoryId"] == category["id"]]
        for branch in ("A_UNITS_SOLD", "B_FULL_DEMAND"):
            branch_daily, branch_weekly = run_branch(category, category_rows,
                                                      branch, dates)
            daily.extend(branch_daily)
            weekly.extend(branch_weekly)
        print(f"Compared {category['name']} across both branches.", flush=True)
    result = {"label": "SYNTHETIC_STOCKOUT_COMPARISON_V1",
              "sourceReplayId": source["sourceReplayId"],
              "sourceSha256": hashlib.sha256(source_bytes).hexdigest(),
              "method": "64-tree RF, fixed parameters, weekly chronological 20% holdout; "
                        "same-branch MAE no-worse activation; branch B uses prior "
                        "saved demand for labels and demand-derived features",
              "branchBMeaning": "Full demand is observable only within this synthetic experiment.",
              "daily": daily, "weekly": weekly,
              "monthly": [*monthly(daily, "A_UNITS_SOLD"),
                          *monthly(daily, "B_FULL_DEMAND")]}
    OUTPUT.write_text(json.dumps(result, separators=(",", ":")), encoding="utf-8")
    print(json.dumps({"output": str(OUTPUT), "monthly": result["monthly"],
                      "weeklyComparisons": len(weekly)}), flush=True)


if __name__ == "__main__":
    main()
