import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/inventory/data/recommendation_service.dart';
import 'package:fyp/features/inventory/data/restock_service.dart';
import 'package:fyp/features/inventory/domain/recommendation_plan.dart';
import 'package:fyp/features/inventory/presentation/production_planning_screen.dart';
import 'package:fyp/features/prediction/data/prediction_service.dart';
import 'package:fyp/features/prediction/domain/daily_prediction.dart';

const date = '2026-11-05';
const predictionId = '00000000-0000-4000-8000-000000000001';

Map<String, dynamic> planJson({
  bool confirmed = false,
  bool shortage = false,
  bool processed = false,
  String targetDate = date,
}) => {
  'targetDate': targetDate,
  'status': shortage ? 'COMMITMENT_SHORTAGE' : 'READY',
  'entries': [
    {
      'breadCategoryName': 'Wholemeal Bread',
      'predictionId': predictionId,
      'predictedUnitsSold': 6,
      'predictionMode': 'COLD_START',
      'confidence': null,
      'lowConfidence': true,
      'state': processed
          ? 'PROCESSED'
          : confirmed
          ? 'CONFIRMED'
          : 'UNCONFIRMED',
      'recommendedProduction': shortage ? null : 6,
      'maxProducible': shortage ? null : 10,
      'finalSelectedQty': confirmed ? 6 : null,
      'ingredientRequirements': [
        {
          'ingredientName': 'Flour',
          'gramsPerUnit': 100,
          'recommendedGrams': shortage ? null : 600,
        },
      ],
    },
  ],
  'shortages': shortage
      ? [
          {'ingredientName': 'Flour', 'shortageGrams': 200},
        ]
      : [],
};

class FakePredictionGateway implements PredictionGateway {
  final requestedDates = <String>[];
  final savedDates = <String>{};
  int generations = 0;
  @override
  Future<List<DailyPrediction>> getByDate(String date) async {
    requestedDates.add(date);
    if (!savedDates.contains(date)) return [];
    return [
      DailyPrediction.fromJson({
        'id': predictionId,
        'targetDate': date,
        'breadCategoryId': 'category-1',
        'breadCategoryName': 'Wholemeal Bread',
        'predictedUnitsSold': 6,
        'predictionMode': 'COLD_START',
        'confidence': null,
        'modelVersionId': null,
      }),
    ];
  }

  @override
  Future<NextPredictionState> getNextDayState() async => NextPredictionState(
    targetDate: date,
    predictions: [
      DailyPrediction.fromJson({
        'id': predictionId,
        'targetDate': date,
        'breadCategoryId': 'category-1',
        'breadCategoryName': 'Wholemeal Bread',
        'predictedUnitsSold': 6,
        'predictionMode': 'COLD_START',
        'confidence': null,
        'modelVersionId': null,
      }),
    ],
  );
  @override
  Future<void> generateNextDay() async {
    generations++;
  }

  @override
  Future<void> generateForDate(String targetDate) async {
    generations++;
  }
}

class FakeRecommendationGateway implements RecommendationGateway {
  FakeRecommendationGateway(this.plan);
  RecommendationPlan plan;
  int confirmations = 0;
  final requestedDates = <String>[];
  final plansByDate = <String, RecommendationPlan>{};

  @override
  Future<RecommendationPlan> getPlan(
    String targetDate, {
    String? revisingPredictionId,
  }) async {
    requestedDates.add(targetDate);
    return plansByDate[targetDate] ?? plan;
  }

  @override
  Future<RecommendationPlan> confirm({
    required String predictionId,
    required int finalSelectedQty,
    required String selectedOption,
    required String? decisionReason,
  }) async {
    expect(finalSelectedQty, 6);
    expect(selectedOption, 'ACCEPT_RECOMMENDATION');
    expect(decisionReason, isNull);
    confirmations++;
    plan = RecommendationPlan.fromJson(planJson(confirmed: true));
    return plan;
  }
}

class FakeRestockGateway implements RestockGateway {
  FakeRestockGateway({this.shortage = false});
  final bool shortage;
  int submissions = 0;
  @override
  Future<RestockPreview> preview(String targetDate) async => RestockPreview(
    targetDate: targetDate,
    desiredQuantities: const [
      {
        'breadCategoryId': 'category-1',
        'breadCategoryName': 'Wholemeal Bread',
        'desiredQty': 6,
        'basis': 'PREDICTION',
      },
    ],
    shortages: shortage
        ? const [
            {
              'ingredientId': 'flour',
              'ingredientName': 'Flour',
              'requiredGrams': 600,
              'availableGrams': 400,
              'additionalGrams': 200,
            },
          ]
        : const [],
  );
  @override
  Future<Map<String, dynamic>> submit(RestockPreview preview) async {
    submissions++;
    return {
      'id': 'request',
      'productionDate': preview.targetDate,
      'status': 'PENDING',
    };
  }

  @override
  Future<List<Map<String, dynamic>>> list({
    required bool administrator,
  }) async => submissions > 0
      ? [
          {'productionDate': date, 'status': 'PENDING'},
        ]
      : [];
  @override
  Future<void> cancel(String requestId, String reason) async {}
}

void main() {
  testWidgets(
    'planning filters do not change saved progress or gram precision',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final json = planJson();
      final rows = json['entries'] as List<Map<String, dynamic>>;
      rows.add({
        ...rows.first,
        'breadCategoryName': 'Coconut Bun',
        'predictionId': '00000000-0000-4000-8000-000000000002',
        'state': 'CONFIRMED',
        'finalSelectedQty': 4,
        'ingredientRequirements': [
          {
            'ingredientName': 'Flour',
            'gramsPerUnit': 2052,
            'recommendedGrams': 8208,
          },
        ],
      });
      final fake = FakeRecommendationGateway(RecommendationPlan.fromJson(json));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: ProductionPlanningScreen(
            gateway: fake,
            predictionGateway: FakePredictionGateway(),
            restockGateway: FakeRestockGateway(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('1 of 2 categories confirmed'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'COCONUT');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('1 of 2 categories'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('1 of 2 categories'), findsOneWidget);
      await tester.tap(find.text('Unconfirmed'));
      await tester.pumpAndSettle();
      expect(find.text('0 of 2 categories'), findsOneWidget);
      await tester.tap(find.text('Confirmed').first);
      await tester.pumpAndSettle();
      expect(find.text('Coconut Bun'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Planning details'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Planning details'));
      await tester.pumpAndSettle();
      expect(find.text('Flour: 2,052 g/unit'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(fake.confirmations, 0);
    },
  );

  test(
    'T-INV-UI-01 [FR-INV-07]: shortage plan keeps recommendation unavailable',
    () {
      final plan = RecommendationPlan.fromJson(planJson(shortage: true));
      expect(plan.hasShortage, isTrue);
      expect(plan.entries.single.recommendedProduction, isNull);
      expect(plan.shortages.single.shortageGrams, 200);
    },
  );

  testWidgets(
    'T-INV-UI-02 [FR-INV-09]: manager explicitly confirms a saved prediction',
    (tester) async {
      final fake = FakeRecommendationGateway(
        RecommendationPlan.fromJson(planJson()),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ProductionPlanningScreen(
            gateway: fake,
            predictionGateway: FakePredictionGateway(),
            restockGateway: FakeRestockGateway(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('Confirming a plan does not deduct inventory.'),
        findsOneWidget,
      );
      expect(find.text('Current recommendation'), findsOneWidget);
      expect(
        tester.widget<Card>(
          find.ancestor(
            of: find.text('Wholemeal Bread'),
            matching: find.byType(Card),
          ).first,
        ).color,
        Colors.white,
      );
      await tester.scrollUntilVisible(find.text('Planning details'), 220,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Planning details'));
      await tester.pumpAndSettle();
      expect(find.text('Maximum with available ingredients: 10 units'),
          findsOneWidget);
      expect(
        find.byTooltip(
          'Confirmed quantities and earlier recommendations reserve shared stock for planning. Confirmation does not deduct stock.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Planning details'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Confirm Production'), 220,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Confirm Production').first);
      await tester.pumpAndSettle();
      expect(fake.confirmations, 0);
      await tester.tap(find.byKey(const Key('save-production-decision')));
      await tester.pumpAndSettle();
      expect(fake.confirmations, 1);
      expect(fake.requestedDates.length, greaterThan(1));
      expect(find.text('1 of 1 categories confirmed'), findsOneWidget);
      expect(find.text('Confirmed decision'), findsOneWidget);
      expect(
        tester.widget<Card>(
          find.ancestor(
            of: find.text('Wholemeal Bread'),
            matching: find.byType(Card),
          ).first,
        ).color,
        Colors.white,
      );
      await tester.scrollUntilVisible(find.text('Planning details'), 220,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Planning details'));
      await tester.pumpAndSettle();
      expect(find.text('Maximum when confirmed: 10 units'),
          findsOneWidget);
    },
  );

  testWidgets(
    'T-INV-UI-03 [FR-INV-07]: stock shortage blocks new confirmation',
    (tester) async {
      final fake = FakeRecommendationGateway(
        RecommendationPlan.fromJson(planJson(shortage: true)),
      );
      final restock = FakeRestockGateway(shortage: true);
      await tester.pumpWidget(
        MaterialApp(
          home: ProductionPlanningScreen(
            gateway: fake,
            predictionGateway: FakePredictionGateway(),
            restockGateway: restock,
            restockScreenBuilder: (ingredientId, grams) {
              expect(ingredientId, 'flour');
              expect(grams, 200);
              return Scaffold(
                body: TextButton(
                  onPressed: () {
                    fake.plan = RecommendationPlan.fromJson(planJson());
                    Navigator.of(
                      tester.element(find.text('Record mock batch')),
                    ).pop(true);
                  },
                  child: const Text('Record mock batch'),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Confirmed commitments exceed valid stock'),
        findsOneWidget,
      );
      expect(find.text('Confirm Production'), findsNothing);
      await tester.tap(find.textContaining('ingredient(s) need more stock'));
      await tester.pumpAndSettle();
      expect(find.text('200 g additional'), findsOneWidget);
      expect(find.text('Restock'), findsOneWidget);
      await tester.tap(find.text('Restock'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record mock batch'));
      await tester.pumpAndSettle();
      expect(fake.requestedDates.length, greaterThan(1));
      expect(find.text('Current recommendation'), findsOneWidget);
      expect(fake.confirmations, 0);
      expect(restock.submissions, 0);
    },
  );

  testWidgets(
    'T-INV-UI-04 [FR-INV-07, FR-INV-09]: date switching shows empty and completed read-only plans',
    (tester) async {
      final predictions = FakePredictionGateway()..savedDates.add('2026-11-07');
      final plans =
          FakeRecommendationGateway(RecommendationPlan.fromJson(planJson()))
            ..plansByDate['2026-11-07'] = RecommendationPlan.fromJson(
              planJson(
                processed: true,
                confirmed: true,
                targetDate: '2026-11-07',
              ),
            );
      await tester.pumpWidget(
        MaterialApp(
          home: ProductionPlanningScreen(
            gateway: plans,
            predictionGateway: predictions,
            restockGateway: FakeRestockGateway(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(date), findsOneWidget);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('6').last);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(predictions.requestedDates, contains('2026-11-06'));
      expect(
        find.text('No predictions available for this date.'),
        findsOneWidget,
      );
      expect(plans.requestedDates, isNot(contains('2026-11-06')));
      expect(predictions.generations, 0);

      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('7').last);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(plans.requestedDates, contains('2026-11-07'));
      expect(find.text('Production completed'), findsOneWidget);
      expect(find.textContaining('read-only'), findsOneWidget);
      expect(find.text('Revise Decision'), findsNothing);
      expect(find.text('Confirm Production'), findsNothing);
      expect(predictions.generations, 0);
    },
  );
}
