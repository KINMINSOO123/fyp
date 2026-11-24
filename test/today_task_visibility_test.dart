import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/home/domain/today_task_visibility.dart';
import 'package:fyp/features/inventory/domain/recommendation_plan.dart';
import 'package:fyp/features/reports/domain/report_models.dart';

void main() {
  const allocation = SuggestedAction(kind: 'ALLOCATION',
    title: 'Allocate remaining bread', evidence: '4 units', why: '',
    actionLabel: 'Manage leftovers', details: [],
    breadCategoryName: 'Coconut Bun');
  const planning = SuggestedAction(kind: 'PRODUCTION',
    title: 'Review tomorrow\'s plan', evidence: '3 lost sales', why: '',
    actionLabel: 'Review plan', details: [],
    breadCategoryName: 'Coconut Bun');
  const tasks = TodayTaskSet(date: '2026-11-23', status: 'MATCHES',
    actions: [allocation, planning]);
  RecommendationPlan plan(PlanningState state) => RecommendationPlan(
    targetDate: '2026-11-24', hasShortage: false, shortages: const [],
    entries: [RecommendationEntry(
      breadCategoryName: 'Coconut Bun', predictionId: 'prediction',
      predictedUnitsSold: 10, predictionMode: 'COLD_START', confidence: null,
      lowConfidence: true, state: state, recommendedProduction: 10,
      maxProducible: 10, finalSelectedQty: null,
      ingredientRequirements: const [],
    )],
  );

  test('editable plans keep the review task; processed plans hide it', () {
    List<SuggestedAction> visible(RecommendationPlan? tomorrowPlan) =>
        visibleTodayTasks(tasks, predictionsLoaded: true,
          hasPredictions: true, tomorrowPlan: tomorrowPlan,
          planLookupFailed: false);
    expect(visible(plan(PlanningState.unconfirmed)), [allocation, planning]);
    expect(visible(plan(PlanningState.confirmed)), [allocation, planning]);
    expect(visible(plan(PlanningState.processed)), [allocation]);
    expect(visible(null), [allocation, planning]);
  });

  test('missing prediction or failed plan lookup cannot imply editable plan', () {
    expect(visibleTodayTasks(tasks, predictionsLoaded: false,
      hasPredictions: false, tomorrowPlan: null, planLookupFailed: false),
      [allocation]);
    expect(visibleTodayTasks(tasks, predictionsLoaded: true,
      hasPredictions: false, tomorrowPlan: null, planLookupFailed: false),
      [allocation, planning]);
    expect(visibleTodayTasks(tasks, predictionsLoaded: true,
      hasPredictions: true, tomorrowPlan: null, planLookupFailed: true),
      [allocation]);
  });
}
