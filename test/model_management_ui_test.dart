import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/model_management/data/model_management_service.dart';
import 'package:fyp/features/model_management/domain/model_review.dart';
import 'package:fyp/features/model_management/presentation/model_detail_screen.dart';
import 'package:fyp/features/model_management/presentation/model_list_screen.dart';

class _Gateway implements ModelManagementGateway {
  @override
  Future<ActiveModelSummary> activeSummary() async =>
      const ActiveModelSummary(0, {});
  _Gateway(this.evaluation);
  final ModelEvaluationReview? evaluation;
  ModelVersionReview get model => ModelVersionReview(
    id: 'model-1',
    version: 1,
    breadCategoryId: 'category-1',
    breadCategoryName: 'Butter Sugar Bun',
    modelType: ModelType.randomForest,
    lifecycleStatus: ModelStatus.candidate,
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
  }) async =>
      ModelReviewPage(items: [model], page: page, pageSize: 20, total: 1);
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
      items: version == null ? [model] : [],
      page: page,
      pageSize: 1,
      total: version == null ? 3 : 0,
    );
  }
}

void main() {
  setUp(() {});
  testWidgets('expanded filters keep the category label clear on a narrow phone',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: ModelListScreen(gateway: _Gateway(null)),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    final categoryLabel = find.text('Browse model category').first;
    await tester.ensureVisible(categoryLabel);
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('Filters').first);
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
      expect(find.text('Train models'), findsOneWidget);
      expect(find.text('Not evaluated'), findsOneWidget);
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();
      expect(find.text('Browse model category'), findsWidgets);
      await tester.tap(find.text('Train models'));
      await tester.pumpAndSettle();
      expect(find.text('Active category to train'), findsWidgets);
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
    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(gateway.requests.last.page, 2);
    await tester.ensureVisible(find.text('Filters'));
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '49');
    await tester.tap(find.byTooltip('Search version'));
    await tester.pumpAndSettle();
    expect(gateway.requests.last.page, 1);
    expect(gateway.requests.last.version, 49);
    await tester.ensureVisible(find.text('Filters'));
    await tester.tap(find.text('Filters'));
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

  testWidgets(
    'evaluated detail shows four metrics and no duplicate active row',
    (tester) async {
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
      expect(find.text('MAE'), findsWidgets);
      expect(find.text('RMSE'), findsWidgets);
      expect(find.text('MAPE'), findsOneWidget);
      expect(find.text('N/A'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Re-evaluate'), 200);
      expect(find.text('Re-evaluate'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
