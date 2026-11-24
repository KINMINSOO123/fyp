from datetime import date
from statistics import fmean

from app.schemas.prediction import ColdStartFactorsDto, SelectedObservationDto


FEATURE_VERSION = 2
FEATURE_NAMES = (
    "weekday", "month", "days_since_last_observation", "last_observed_demand",
    "mean_last_7_demand", "same_weekday_demand_mean",
    "weekday_factor", "monsoon_factor", "weather_factor", "holiday_factor",
    "historical_context_defaulted",
)
LEGACY_FEATURE_NAMES = (
    "weekday", "month", "days_since_last_observation", "last_observed_units",
    "mean_last_7_observations", "same_weekday_mean",
    "weekday_factor", "monsoon_factor", "weather_factor", "holiday_factor",
    "historical_context_defaulted",
)


class FeaturePreparationService:
    """Prepare one-step-ahead features using only earlier observations."""

    @staticmethod
    def for_preview_date(target_date: date, observed: list[SelectedObservationDto],
                         projected: list[tuple[date, int]],
                         factors: ColdStartFactorsDto) -> list[float]:
        if any(item.sales_date >= target_date for item in observed) or any(
            day >= target_date for day, _ in projected
        ):
            raise ValueError("Preview features must precede the target date.")
        history = [(item.sales_date, item.demand_units) for item in observed]
        history.extend(projected)
        history.sort(key=lambda item: item[0])
        if not history or len({day for day, _ in history}) != len(history):
            raise ValueError("Preview history must have distinct earlier dates.")
        recent = history[-7:]
        weekday = [value for day, value in history
                   if day.weekday() == target_date.weekday()]
        return [float(target_date.weekday()), float(target_date.month),
                float((target_date - history[-1][0]).days), float(history[-1][1]),
                fmean(value for _, value in recent),
                fmean(weekday) if weekday else fmean(value for _, value in recent),
                factors.weekday_factor, factors.monsoon_factor,
                factors.weather_factor, factors.holiday_factor,
                0.0]

    @staticmethod
    def for_date(
        target_date: date,
        prior: list[SelectedObservationDto],
        factors: ColdStartFactorsDto | None,
        feature_version: int = FEATURE_VERSION,
    ) -> list[float]:
        if not prior:
            raise ValueError("At least one earlier observation is required for model features.")
        if any(item.sales_date >= target_date for item in prior):
            raise ValueError("Future or same-day sales cannot enter model features.")

        ordered = sorted(prior, key=lambda item: item.sales_date)
        if feature_version not in (1, FEATURE_VERSION):
            raise ValueError("Unsupported feature version.")
        target = (lambda item: item.units_sold) if feature_version == 1 else (
            lambda item: item.demand_units
        )
        if len({item.sales_date for item in ordered}) != len(ordered):
            raise ValueError("Feature history must contain distinct dates.")
        latest = ordered[-1]
        same_weekday = [
            target(item) for item in ordered
            if item.sales_date.weekday() == target_date.weekday()
        ]
        context = factors or ColdStartFactorsDto.model_validate({
            "weekdayFactor": 1, "monsoonFactor": 1,
            "weatherFactor": 1, "holidayFactor": 1,
        })
        return [
            float(target_date.weekday()),
            float(target_date.month),
            float((target_date - latest.sales_date).days),
            float(target(latest)),
            fmean(target(item) for item in ordered[-7:]),
            fmean(same_weekday) if same_weekday else fmean(
                target(item) for item in ordered[-7:]
            ),
            context.weekday_factor,
            context.monsoon_factor,
            context.weather_factor,
            context.holiday_factor,
            float(factors is None),
        ]

    @classmethod
    def training_rows(
        cls,
        observations: list[SelectedObservationDto],
        holdout_start: date,
    ) -> tuple[list[list[float]], list[int], list[list[float]], list[int]]:
        ordered = sorted(observations, key=lambda item: item.sales_date)
        train_x: list[list[float]] = []
        train_y: list[int] = []
        holdout_x: list[list[float]] = []
        holdout_y: list[int] = []
        for index, item in enumerate(ordered):
            if index == 0:
                continue
            features = cls.for_date(
                item.sales_date, ordered[:index], item.context_factors
            )
            if item.sales_date < holdout_start:
                train_x.append(features)
                train_y.append(item.demand_units)
            else:
                holdout_x.append(features)
                holdout_y.append(item.demand_units)
        return train_x, train_y, holdout_x, holdout_y
