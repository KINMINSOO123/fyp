import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/reports/presentation/synthetic_experiment_screen.dart';

class _Gateway implements SyntheticExperimentGateway {
  @override
  Future<Map<String, dynamic>?> getExperiment() async => {
    'status': 'COMPLETED',
    'firstDate': '2026-06-01',
    'lastDate': '2026-11-12',
    'completedDays': 165,
    'expectedDays': 165,
    'importedMayRows': 240,
    'demoRestockBatches': 2310,
    'candidateModels': 4,
    'activatedModels': 2,
    'rejectedByMae': 2,
    'monthly': [
      {
        'month': '2026-06',
        'observationCount': 240,
        'demandMae': 25.57,
        'demandRmse': 30.17,
        'soldMae': 2.06,
        'soldRmse': 9.28,
        'historicalMeanDemandMae': 22.24,
        'historicalMeanDemandRmse': 25.43,
        'stockoutCategoryDays': 205,
        'stockoutDistinctDays': 30,
      },
      {
        'month': '2026-11',
        'observationCount': 96,
        'demandMae': 24.1,
        'demandRmse': 29.5,
        'soldMae': 1.2,
        'soldRmse': 3.4,
        'historicalMeanDemandMae': 21.2,
        'historicalMeanDemandRmse': 25.1,
        'stockoutCategoryDays': 42,
        'stockoutDistinctDays': 11,
      },
    ],
    'weeklyTraining': [
      {
        'date': '2026-06-01',
        'breadCategoryId': 'butter',
        'candidateMae': 29.33,
        'candidateRmse': 32.2,
        'comparableActiveMae': null,
        'evaluationLabel': 'IMPORTED_HISTORICAL_ONLY',
        'activated': true,
        'decision': 'FIRST_EVALUATED_MODEL',
      },
      {
        'date': '2026-06-08',
        'breadCategoryId': 'butter',
        'candidateMae': 31.33,
        'candidateRmse': 34.2,
        'comparableActiveMae': 29.33,
        'evaluationLabel': 'IMPORTED_HISTORICAL_ONLY',
        'activated': false,
        'decision': 'HIGHER_MAE_RETAINED_PRIOR_MODEL',
      },
    ],
  };

  @override
  Future<Map<String, String>> getCategoryNames() async => {
    'butter': 'Butter Sugar Bun',
  };

  @override
  void close() {}
}

void main() {
  testWidgets('shows replay, monthly metrics and named model decisions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(home: SyntheticExperimentScreen(gateway: _Gateway())),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Synthetic data — not real customer accuracy'),
      findsOneWidget,
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('Monthly demand error'), findsOneWidget);
    expect(find.text('Candidates rejected'), findsNothing);
    await tester.tap(find.text('RMSE').first);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>))
          .selected,
      contains('RMSE'),
    );

    DefaultTabController.of(tester.element(find.byType(TabBar))).animateTo(1);
    await tester.pumpAndSettle();
    expect(find.text('Jun 2026'), findsOneWidget);
    expect(find.text('Nov 2026 - partial month'), findsOneWidget);
    await tester.tap(find.text('Jun 2026'));
    await tester.pumpAndSettle();
    expect(find.text('RF vs demand'), findsOneWidget);
    expect(find.text('Calendar days with stockout'), findsOneWidget);
    expect(find.text('Category-days with stockout'), findsOneWidget);

    DefaultTabController.of(tester.element(find.byType(TabBar))).animateTo(2);
    await tester.pumpAndSettle();
    expect(find.text('Butter Sugar Bun'), findsWidgets);
    expect(find.text('2 decisions'), findsOneWidget);
    tester
        .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Rejected'))
        .onSelected!(true);
    await tester.pumpAndSettle();
    expect(find.text('1 decisions'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('model decision details fit a narrow screen with larger text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: SyntheticExperimentScreen(gateway: _Gateway()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    DefaultTabController.of(tester.element(find.byType(TabBar))).animateTo(2);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Butter Sugar Bun').first);
    await tester.pumpAndSettle();
    expect(find.text('Candidate MAE'), findsOneWidget);
    expect(find.text('No previous model'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
