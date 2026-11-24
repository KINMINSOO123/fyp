import '../../inventory/domain/recommendation_plan.dart';
import '../../reports/domain/report_models.dart';

List<SuggestedAction> visibleTodayTasks(
  TodayTaskSet? taskSet, {
  required bool predictionsLoaded,
  required bool hasPredictions,
  required RecommendationPlan? tomorrowPlan,
  required bool planLookupFailed,
}) {
  return (taskSet?.actions ?? const <SuggestedAction>[]).where((task) {
    if (task.kind == 'ALLOCATION') return true;
    if (task.kind != 'PRODUCTION' || !predictionsLoaded ||
        planLookupFailed) {
      return false;
    }
    if (!hasPredictions) return true;
    final entries = tomorrowPlan?.entries;
    if (entries == null) return true; // Planning has not started yet.
    for (final entry in entries) {
      if (entry.breadCategoryName == task.breadCategoryName) {
        return entry.state != PlanningState.processed;
      }
    }
    return false;
  }).toList();
}
