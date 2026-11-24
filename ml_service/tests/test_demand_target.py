from datetime import date
from uuid import UUID

from app.schemas.prediction import SelectedObservationDto
from app.services.dataset_manifest_service import DatasetManifestService
from app.services.feature_preparation_service import FeaturePreparationService


def observation(day: int, sold: int, lost: int | None) -> SelectedObservationDto:
    simulated = lost is not None
    return SelectedObservationDto.model_validate({
        "id": str(UUID(int=day)),
        "breadCategoryId": str(UUID(int=100)),
        "salesDate": f"2026-05-{day:02d}",
        "unitsSold": sold,
        "lostSales": lost,
        "dataOrigin": "SIMULATION_GENERATED" if simulated else "IMPORTED_HISTORICAL",
        "sourceDailyResultId": str(UUID(int=1000 + day)) if simulated else None,
        "externalSourceReference": None if simulated else f"may-demo-{day}",
    })


def test_demand_target_and_prior_features() -> None:
    imported = observation(1, 12, None)
    known_zero = observation(2, 50, 0)
    stockout = observation(3, 50, 20)
    future = observation(4, 100, 50)
    assert imported.demand_units == 12  # Explicit sold-only startup proxy.
    assert known_zero.demand_units == 50
    assert stockout.demand_units == 70
    assert FeaturePreparationService.for_date(
        date(2026, 5, 4), [imported, known_zero, stockout], None,
    )[3] == 70
    assert FeaturePreparationService.for_date(
        date(2026, 5, 4), [imported, known_zero, stockout], None,
        feature_version=1,
    )[3] == 50  # Legacy sales model receives its original feature meaning.
    train_x, train_y, holdout_x, holdout_y = (
        FeaturePreparationService.training_rows(
            [imported, known_zero, stockout, future], date(2026, 5, 4)
        )
    )
    assert train_y == [50, 70]
    assert holdout_y == [150]
    assert holdout_x[0][3] == 70  # No current-day demand in its own features.
    changed = observation(3, 50, 21)
    assert DatasetManifestService.fingerprint(UUID(int=100), [imported, stockout]) != (
        DatasetManifestService.fingerprint(UUID(int=100), [imported, changed])
    )
