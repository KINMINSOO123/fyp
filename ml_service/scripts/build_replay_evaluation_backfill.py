"""Verify saved replay evaluations against backed-up artifacts and emit canonical rows.

Read-only with respect to the database. Usage:
  python ml_service/scripts/build_replay_evaluation_backfill.py BACKUP_DIRECTORY
"""

import json
import math
import sys
from collections import defaultdict
from hashlib import sha256
from pathlib import Path
from uuid import NAMESPACE_URL, uuid5

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.schemas.prediction import EvaluationInput, SelectedObservationDto
from app.services.model_artifact_store import ModelArtifactStore
from app.services.model_evaluation_service import ModelEvaluationService


def read(backup: Path, table: str) -> list[dict]:
    return json.loads((backup / f"{table}.json").read_text(encoding="utf-8"))


def equal_number(saved: object, calculated: object) -> bool:
    if saved is None or calculated is None:
        return saved is calculated
    return math.isclose(float(saved), float(calculated), rel_tol=1e-9, abs_tol=1e-8)


def main(backup: Path) -> None:
    runs = [row for row in read(backup, "synthetic_experiment_runs")
            if row["run_key"] == "may-2026-synthetic-replay-v1"]
    if len(runs) != 1 or runs[0]["status"] != "COMPLETED":
        raise ValueError("Designated operational replay is not complete.")
    run_id = runs[0]["id"]
    days = {row["replay_date"] for row in read(backup, "synthetic_experiment_days")
            if row["run_id"] == run_id}
    results = {row["id"]: row for row in read(backup, "daily_results")}
    predictions = {row["id"]: row for row in read(backup, "daily_predictions")}
    versions = {row["id"]: row for row in read(backup, "ml_model_versions")}
    experiments = [row for row in read(backup, "synthetic_experiment_models")
                   if row["run_id"] == run_id]
    by_category: dict[str, dict[str, SelectedObservationDto]] = defaultdict(dict)
    origin_priority = {"ACTUAL_TRANSACTION": 0, "IMPORTED_HISTORICAL": 1,
                       "SIMULATION_GENERATED": 2}
    for row in read(backup, "daily_sales_records"):
        if not row["is_validated"] or row["sales_date"] > runs[0]["last_date"]:
            continue
        context = None
        if row["data_origin"] == "SIMULATION_GENERATED":
            result = results.get(row["source_daily_result_id"])
            if not result or result["result_date"] != row["sales_date"] or \
                    result["bread_category_id"] != row["bread_category_id"]:
                raise ValueError("Replay sales/result relationship is invalid.")
            provenance = (result.get("simulation_snapshot") or {}).get("syntheticExperiment")
            if not provenance or provenance.get("runId") != run_id or \
                    row["sales_date"] not in days:
                continue
            prediction = predictions[result["prediction_id"]]
            if prediction["target_date"] != row["sales_date"] or \
                    prediction["bread_category_id"] != row["bread_category_id"]:
                raise ValueError("Replay prediction relationship is invalid.")
            context = (prediction.get("context_snapshot") or {}).get("factors")
        elif row["data_origin"] != "IMPORTED_HISTORICAL":
            # No real transaction data was part of the saved replay timeline.
            continue
        item = SelectedObservationDto.model_validate({
            "id": row["id"], "breadCategoryId": row["bread_category_id"],
            "salesDate": row["sales_date"], "unitsSold": row["units_sold"],
            "dataOrigin": row["data_origin"],
            "sourceDailyResultId": row["source_daily_result_id"],
            "externalSourceReference": row["external_source_reference"],
            "contextFactors": context,
        })
        selected = by_category[row["bread_category_id"]]
        existing = selected.get(row["sales_date"])
        if existing is None or origin_priority[item.data_origin] < \
                origin_priority[existing.data_origin]:
            selected[row["sales_date"]] = item
        elif item.data_origin == existing.data_origin:
            raise ValueError("Duplicate validated category/date/origin observation.")

    store = ModelArtifactStore(backup / "artifacts")
    evaluator = ModelEvaluationService(store)
    pairs: dict[tuple[str, str], dict[str, dict]] = defaultdict(dict)
    for row in experiments:
        pairs[(row["bread_category_id"], row["trained_on"])][row["model_type"]] = row
    output: list[dict] = []
    for (category, trained_on), pair in sorted(pairs.items()):
        if set(pair) != {"RANDOM_FOREST", "LINEAR_REGRESSION"}:
            raise ValueError("Replay training pair is incomplete.")
        rf, lr = pair["RANDOM_FOREST"], pair["LINEAR_REGRESSION"]
        previous = max((row for row in experiments
                        if row["bread_category_id"] == category and
                        row["activated_for_date"] and
                        row["activated_for_date"] < trained_on),
                       key=lambda row: row["activated_for_date"], default=None)
        references = []
        for role, row in [("CANDIDATE_RF", rf), ("BASELINE_LR", lr),
                          *(([("CURRENT_ACTIVE_RF", previous)]) if previous else [])]:
            model = versions[row["model_version_id"]]
            path = backup / "artifacts" / model["artifact_key"]
            if not path.is_file() or sha256(path.read_bytes()).hexdigest() != \
                    model["artifact_sha256"]:
                raise ValueError(f"Missing or altered artifact: {model['id']}")
            references.append({"role": role, "modelVersionId": model["id"],
                               "modelType": model["model_type"],
                               "artifactKey": model["artifact_key"]})
        observations = [item for date, item in sorted(by_category[category].items())
                        if date < trained_on]
        request = EvaluationInput.model_validate({
            "contractVersion": 1, "breadCategoryId": category,
            "holdoutStart": rf["holdout_metrics"]["holdoutStart"],
            "observations": [item.model_dump(mode="json", by_alias=True)
                             for item in observations], "models": references,
        })
        evaluated = evaluator.evaluate(request)
        saved = rf["holdout_metrics"]
        if evaluated["holdoutFingerprint"] != saved["holdoutFingerprint"] or \
                str(evaluated["holdoutEnd"]) != saved["holdoutEnd"] or \
                evaluated["evaluationLabel"] != saved["evaluationLabel"]:
            raise ValueError(f"Holdout identity mismatch: {category} {trained_on}")
        for item in evaluated["results"]:
            role = item["role"]
            expected = (rf if role == "CANDIDATE_RF" else lr)
            if role == "CURRENT_ACTIVE_RF":
                if not equal_number(item["mae"], rf["comparable_active_mae"]):
                    raise ValueError(f"Prior RF comparison mismatch: {category} {trained_on}")
            else:
                metrics = expected["holdout_metrics"]
                if metrics["holdoutFingerprint"] != evaluated["holdoutFingerprint"] or \
                        any(not equal_number(item[key], metrics[key])
                            for key in ("mae", "rmse", "mape", "rSquared")) or \
                        item["sampleCount"] != metrics["sampleCount"]:
                    raise ValueError(f"Saved metric mismatch: {category} {trained_on} {role}")
            model_id = str(item["modelVersionId"])
            output.append({
                "id": str(uuid5(NAMESPACE_URL, "smart-bakery/replay-evaluation/" +
                                model_id + "/" + evaluated["holdoutFingerprint"])),
                "model_version_id": model_id,
                "holdout_start": str(evaluated["holdoutStart"]),
                "holdout_end": str(evaluated["holdoutEnd"]),
                "holdout_manifest": evaluated["holdoutManifest"],
                "holdout_fingerprint": evaluated["holdoutFingerprint"],
                "data_origins": evaluated["dataOrigins"],
                "evaluation_label": evaluated["evaluationLabel"],
                "mae": item["mae"], "rmse": item["rmse"],
                "mape": item["mape"], "r_squared": item["rSquared"],
                "sample_count": item["sampleCount"],
                "mape_sample_count": item["mapeSampleCount"],
            })
        accepted = previous is None or evaluated["results"][0]["mae"] <= \
            evaluated["results"][2]["mae"]
        if (rf["activated_for_date"] == trained_on) != accepted:
            raise ValueError(f"Replay selection rule mismatch: {category} {trained_on}")
    target = backup / "verified_replay_evaluations.json"
    target.write_text(json.dumps(output, ensure_ascii=False, default=str,
                                 separators=(",", ":")), encoding="utf-8")
    print(f"Verified {len(pairs)} RF/LR comparisons; wrote {len(output)} "
          f"canonical evaluation rows to {target}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Provide the recoverable replay backup directory.")
    main(Path(sys.argv[1]).resolve())
