import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/model_management/data/model_management_service.dart';
import 'package:fyp/features/model_management/domain/model_review.dart';
import 'package:fyp/features/model_management/presentation/model_detail_screen.dart';
import 'package:fyp/features/model_management/presentation/model_list_screen.dart';

class _Gateway implements ModelManagementGateway {
  @override
  Future<ActiveModelSummary> activeSummary() async => active
      ? const ActiveModelSummary(1, {'category-1'})
      : const ActiveModelSummary(0, {});
  _Gateway(this.evaluation, {this.active = false, this.baseline});
  final ModelEvaluationReview? evaluation;
  final bool active;
  final ModelEvaluationReview? baseline;
  ModelVersionReview get model => ModelVersionReview(
    id: 'model-1',
    version: 1,
    breadCategoryId: 'category-1',
    breadCategoryName: 'Butter Sugar Bun',
    modelType: ModelType.randomForest,
    lifecycleStatus: active ? ModelStatus.active : ModelStatus.candidate,
    trainingStart: '2026-05-01',
    trainingEnd: '2026-05-24',
    holdoutStart: '2026-05-25',
    trainingGroupId: 'group-1',
    trainingOriginCounts: const {'IMPORTED_HISTORICAL': 24},
    holdoutOriginCounts: const {'IMPORTED_HISTORICAL': 6},
    latestEvaluation: evaluation,
  );
  @override
  Future<List<TrainingCategory>> listCategories() async => const [
    TrainingCategory(
      id: 'category-1',
      name: 'Butter Sugar Bun',
      displayOrder: 1,
      eligibleHistoryDays: 18,
    ),
  ];
  @override
  Future<List<TrainingCategory>> listBrowseCategories() => listCategories();
  @override
  Future<ModelReviewPage> listModels({
    String? breadCategoryId,
    String? lifecycleStatus,
    String? modelType,
    int? version,
    String? dateField,
    String? dateFrom,
    String? dateTo,
    int page = 1,
  }) async => ModelReviewPage(
    items: [
      model,
      if (baseline != null)
        ModelVersionReview(
          id: 'baseline',
          version: 2,
          breadCategoryId: 'category-1',
          breadCategoryName: 'Butter Sugar Bun',
          modelType: ModelType.linearRegression,
          lifecycleStatus: ModelStatus.candidate,
          trainingStart: '2026-05-01',
          trainingEnd: '2026-05-24',
          holdoutStart: '2026-05-25',
          trainingGroupId: 'group-1',
          trainingOriginCounts: null,
          holdoutOriginCounts: null,
          latestEvaluation: baseline,
        ),
    ],
    page: page,
    pageSize: 20,
    total: baseline == null ? 1 : 2,
  );
  @override
  Future<ModelVersionReview> getModel(String id) async => model;
  @override
  Future<void> train(String breadCategoryId) async {}
  @override
  Future<void> evaluate(String modelId) async {}
  @override
  Future<void> activate(String modelId, String evaluationId) async {}
  @override
  Future<void> restore(String modelId) async {}
}

class _PagedGateway extends _Gateway {
  _PagedGateway() : super(null);
  final requests =
      <
        ({
          int page,
          int? version,
          String? status,
          String? type,
          String? dateField,
          String? dateFrom,
          String? dateTo,
        })
      >[];

  @override
  Future<ModelReviewPage> listModels({
    String? breadCategoryId,
    String? lifecycleStatus,
    String? modelType,
    int? version,
    String? dateField,
    String? dateFrom,
    String? dateTo,
    int page = 1,
  }) async {
    requests.add((
      page: page,
      version: version,
      status: lifecycleStatus,
      type: modelType,
      dateField: dateField,
      dateFrom: dateFrom,
      dateTo: dateTo,
    ));
    return ModelReviewPage(
      items: version == null && lifecycleStatus != 'CANDIDATE' ? [model] : [],
      page: page,
      pageSize: 1,
      total: version == null && lifecycleStatus != 'CANDIDATE' ? 3 : 0,
    );
  }
}

void main() {
  testWidgets('overview shows the active version without opening history', (
    tester,
  ) async {
    const evaluation = ModelEvaluationReview(
      id: 'saved',
      holdoutStart: '2026-05-25',
      holdoutEnd: '2026-05-30',
      holdoutFingerprint: 'same',
      evaluationLabel: 'IMPORTED_HISTORICAL_ONLY',
      dataOrigins: ['IMPORTED_HISTORICAL'],
      mae: 5.26,
      rmse: 6,
      mape: null,
      rSquared: null,
      sampleCount: 6,
      mapeSampleCount: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ModelListScreen(gateway: _Gateway(evaluation, active: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 in use'), findsOneWidget);
    expect(
      find.text('Version 1 · Average test error 5.26 units'),
      findsOneWidget,
    );
    expect(find.text('Version history'), findsNothing);
    await tester.tap(find.text('Butter Sugar Bun'));
    await tester.pumpAndSettle();
    expect(find.text('Current model'), findsOneWidget);
    expect(find.text('Average test error 5.26 units'), findsOneWidget);
  });
  testWidgets('admin review shows the affected category on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: ModelListScreen(
          gateway: _Gateway(null),
          reviewCategoryIds: const {'category-1'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Prediction Models'), findsOneWidget);
    expect(find.text('Butter Sugar Bun'), findsOneWidget);
    expect(
      find.text('18 of 30 eligible sales days \u00b7 12 more needed'),
      findsOneWidget,
    );
    await tester.tap(find.text('Butter Sugar Bun'));
    await tester.pumpAndSettle();
    expect(find.text('Current model'), findsOneWidget);
    expect(find.text('Trial versions to review'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Version history'), 150);
    expect(find.text('Version history'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  setUp(() {});
  testWidgets('history filters remain readable on a narrow phone', (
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
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: ModelListScreen(gateway: _Gateway(null)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Butter Sugar Bun'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Version history'));
    await tester.tap(find.text('Version history'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Filter'));
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    final categoryLabel = find.text('Status').first;
    await tester.ensureVisible(categoryLabel);
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('Filter').first);
    final label = tester.getRect(categoryLabel);
    expect(label.top, greaterThan(title.bottom + 12));
    expect(find.text('Created date'), findsOneWidget);
    expect(find.textContaining('Start and end dates'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'list separates browsing and training and shows missing metrics',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: ModelListScreen(gateway: _Gateway(null)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Train a prediction model'), findsOneWidget);
      expect(find.text('Filter'), findsNothing);
      await tester.tap(find.text('Train a prediction model'));
      await tester.pumpAndSettle();
      expect(find.text('Bread category'), findsWidgets);
      expect(find.text('Start training'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('server filters reset pagination and show an empty state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final gateway = _PagedGateway();
    await tester.pumpWidget(
      MaterialApp(home: ModelListScreen(gateway: gateway)),
    );
    await tester.pumpAndSettle();
    expect(gateway.requests, isEmpty);
    await tester.tap(find.text('Butter Sugar Bun'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Version history'));
    await tester.tap(find.text('Version history'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Next'), 200);
    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(gateway.requests.last.page, 2);
    await tester.ensureVisible(find.text('Filter'));
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '49');
    await tester.tap(find.byTooltip('Search version'));
    await tester.pumpAndSettle();
    expect(gateway.requests.last.page, 1);
    expect(gateway.requests.last.version, 49);
    await tester.ensureVisible(find.text('Filter'));
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    expect(find.text('0 matching model versions'), findsOneWidget);
    expect(find.text('No model versions match these filters.'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail has one primary evaluate action before evaluation', (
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
        home: ModelDetailScreen(modelId: 'model-1', gateway: _Gateway(null)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Evaluation required'), findsOneWidget);
    expect(find.text('Evaluate candidate'), findsOneWidget);
    expect(find.text('Activate candidate'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('evaluated detail keeps secondary metrics and data collapsed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    const evaluation = ModelEvaluationReview(
      id: 'eval-1',
      holdoutStart: '2026-05-25',
      holdoutEnd: '2026-05-30',
      holdoutFingerprint: 'fingerprint',
      evaluationLabel: 'IMPORTED_HISTORICAL_ONLY',
      dataOrigins: ['IMPORTED_HISTORICAL'],
      mae: 12,
      rmse: 15,
      mape: null,
      rSquared: -0.5,
      sampleCount: 6,
      mapeSampleCount: 5,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ModelDetailScreen(
          modelId: 'model-1',
          gateway: _Gateway(evaluation),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('12.00 units'), findsWidgets);
    expect(find.text('Average prediction error'), findsOneWidget);
    expect(find.text('Average percentage error · N/A'), findsOneWidget);
    expect(find.text('RMSE · 15.00 units'), findsNothing);
    await tester.tap(find.text('More accuracy metrics'));
    await tester.pumpAndSettle();
    expect(find.text('RMSE · 15.00 units'), findsOneWidget);
    expect(find.text('R² · -0.50'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Re-evaluate'), 200);
    expect(find.text('Re-evaluate'), findsOneWidget);
    await tester.ensureVisible(find.text('Dates and data'));
    await tester.tap(find.text('Dates and data'));
    await tester.pumpAndSettle();
    expect(find.text('Testing period: 25–30 May 2026'), findsOneWidget);
    expect(find.text('Test records: 6'), findsOneWidget);
    expect(find.textContaining('fingerprint'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final sameTest in [true, false]) {
    testWidgets(
      'active version only compares matching test records ($sameTest)',
      (tester) async {
        ModelEvaluationReview evaluation(double mae, String fingerprint) =>
            ModelEvaluationReview(
              id: 'evaluation-$mae',
              holdoutStart: '2026-10-13',
              holdoutEnd: '2026-11-23',
              holdoutFingerprint: fingerprint,
              evaluationLabel: 'SIMULATION_BASED',
              dataOrigins: const ['SIMULATION_GENERATED'],
              mae: mae,
              rmse: 6.76,
              mape: 7.11,
              rSquared: -0.12,
              sampleCount: 42,
              mapeSampleCount: 42,
            );
        await tester.pumpWidget(
          MaterialApp(
            home: ModelDetailScreen(
              modelId: 'model-1',
              gateway: _Gateway(
                evaluation(5.26, 'shared'),
                active: true,
                baseline: evaluation(3.76, sameTest ? 'shared' : 'different'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Butter Sugar Bun'), findsOneWidget);
        expect(find.text('v1 · Random Forest'), findsOneWidget);
        expect(find.text('In use'), findsNWidgets(2));
        expect(
          find.text('13 Oct–23 Nov 2026 · 42 test records · Simulated sales'),
          findsOneWidget,
        );
        expect(
          find.text('Linear Regression (baseline)'),
          sameTest ? findsOneWidget : findsNothing,
        );
        expect(
          find.text(
            'Linear Regression was closer on this test: 3.76 units average error compared with 5.26 units.',
          ),
          sameTest ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
