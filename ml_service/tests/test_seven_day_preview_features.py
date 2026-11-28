from datetime import date, timedelta
from types import SimpleNamespace
from uuid import uuid4

import pytest
from pydantic import ValidationError

from app.schemas.prediction import ColdStartFactorsDto, PreviewInput, SelectedObservationDto
from app.services.feature_preparation_service import FEATURE_VERSION, FeaturePreparationService
from app.services.prediction_service import PredictionService


def test_projected_demand_changes_later_lags_without_rewriting_observed_history():
    category = uuid4()
    observed = [SelectedObservationDto.model_validate({
        "id": str(uuid4()), "breadCategoryId": str(category),
        "salesDate": "2026-11-20", "unitsSold": 20, "lostSales": None,
        "dataOrigin": "IMPORTED_HISTORICAL", "sourceDailyResultId": None,
        "externalSourceReference": "fixture", "contextFactors": None,
    })]
    factors = ColdStartFactorsDto.model_validate({
        "weekdayFactor": 1, "monsoonFactor": 1,
        "weatherFactor": .95, "holidayFactor": 1,
    })
    first = FeaturePreparationService.for_preview_date(
        date(2026, 11, 21), observed, [], factors)
    later = FeaturePreparationService.for_preview_date(
        date(2026, 11, 22), observed, [(date(2026, 11, 21), 35)], factors)
    assert first[3] == 20
    assert later[3] == 35
    assert later[4] == 27.5
    assert observed[0].units_sold == 20
    with pytest.raises(ValueError):
        FeaturePreparationService.for_preview_date(
            date(2026, 11, 22), observed, [(date(2026, 11, 22), 99)], factors)


def preview_payload(days):
    category = str(uuid4())
    start = date(2026, 12, 30)
    factors = {name: 1 for name in (
        "weekdayFactor", "monsoonFactor", "weatherFactor", "holidayFactor")}
    return {
        "category": {
            "contractVersion": 1, "breadCategoryId": category,
            "targetDate": start, "observations": [], "configuredBaseQuantity": 20,
            "factors": factors, "confidenceThreshold": 75,
            "activeModel": {
                "modelVersionId": str(uuid4()), "breadCategoryId": category,
                "modelType": "RANDOM_FOREST", "lifecycleStatus": "ACTIVE",
                "artifactKey": "model.joblib",
            },
        },
        "steps": [
            {"targetDate": start + timedelta(days=i), "factors": factors}
            for i in range(days)
        ],
    }


@pytest.mark.parametrize("days", [7, 30])
def test_preview_model_steps_use_each_previous_projection(days, monkeypatch):
    class LagPlusOne:
        def predict(self, samples):
            return [samples[0][3] + 1]

    bundle = SimpleNamespace(feature_version=FEATURE_VERSION,
                             estimator=SimpleNamespace(estimators_=[LagPlusOne()]))
    store = SimpleNamespace(load_random_forest=lambda _: bundle)
    service = PredictionService(store=store, artifact_is_valid=lambda _: True)
    request = PreviewInput.model_validate(preview_payload(days))
    monkeypatch.setattr(service, "predict_category", lambda category: {
        "targetDate": category.target_date, "predictionMode": "MODEL",
        "predictedUnitsSold": 20,
    })
    results = service.preview(request)
    assert [row["predictedUnitsSold"] for row in results] == list(range(20, 20 + days))
    assert results[-1]["targetDate"] == date(2026, 12, 30) + timedelta(days=days - 1)
    assert request.category.observations == []


def test_preview_validation_rejects_unsupported_length_and_date_gap():
    with pytest.raises(ValidationError, match="7 or 30"):
        PreviewInput.model_validate(preview_payload(8))
    malformed = preview_payload(30)
    malformed["steps"][-1]["targetDate"] += timedelta(days=1)
    with pytest.raises(ValidationError, match="consecutive dates"):
        PreviewInput.model_validate(malformed)
