from datetime import date
from uuid import uuid4

import pytest

from app.schemas.prediction import ColdStartFactorsDto, SelectedObservationDto
from app.services.feature_preparation_service import FeaturePreparationService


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
