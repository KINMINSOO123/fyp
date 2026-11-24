import '../../../core/network/api_client.dart';
import '../domain/model_review.dart';

abstract interface class ModelManagementGateway {
  Future<ActiveModelSummary> activeSummary();
  Future<List<TrainingCategory>> listCategories();
  Future<List<TrainingCategory>> listBrowseCategories();
  Future<ModelReviewPage> listModels({
    String? breadCategoryId,
    String? lifecycleStatus,
    String? modelType,
    int? version,
    String? dateFrom,
    String? dateTo,
    int page,
  });
  Future<ModelVersionReview> getModel(String id);
  Future<void> train(String breadCategoryId);
  Future<void> evaluate(String modelId);
  Future<void> activate(String modelId, String evaluationId);
  Future<void> restore(String modelId);
}

class ActiveModelSummary {
  const ActiveModelSummary(this.count, this.categoryIds);
  final int count;
  final Set<String> categoryIds;

  factory ActiveModelSummary.fromJson(Map<String, dynamic> json) {
    final count = json['activeModelCount'];
    final ids = json['usableCategoryIds'];
    if (count is! int ||
        count < 0 ||
        ids is! List ||
        ids.any((id) => id is! String) ||
        ids.length != count ||
        ids.toSet().length != ids.length) {
      throw const FormatException('Invalid active model summary.');
    }
    return ActiveModelSummary(count, ids.cast<String>().toSet());
  }
}

class ModelManagementService implements ModelManagementGateway {
  ModelManagementService({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient();
  final ApiClient _apiClient;

  Map<String, dynamic> _data(Map<String, dynamic> response) {
    final data = response['data'];
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid model-management response.');
    }
    return data;
  }

  @override
  Future<ActiveModelSummary> activeSummary() async =>
      ActiveModelSummary.fromJson(
        _data(await _apiClient.getJson('/api/admin/models/active-summary')),
      );

  @override
  Future<List<TrainingCategory>> listCategories() async {
    final response = await _apiClient.getJson('/api/admin/models/categories');
    final data = response['data'];
    if (data is! List || data.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid category list.');
    }
    return data
        .map((item) => TrainingCategory.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<List<TrainingCategory>> listBrowseCategories() async {
    final response = await _apiClient.getJson(
      '/api/admin/models/browse-categories',
    );
    final data = response['data'];
    if (data is! List || data.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid browse category list.');
    }
    return data
        .map((item) => TrainingCategory.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<ModelReviewPage> listModels({
    String? breadCategoryId,
    String? lifecycleStatus,
    String? modelType,
    int? version,
    String? dateFrom,
    String? dateTo,
    int page = 1,
  }) async {
    final query = <String, String>{'page': '$page', 'pageSize': '20'};
    if (breadCategoryId != null) query['breadCategoryId'] = breadCategoryId;
    if (lifecycleStatus != null) query['lifecycleStatus'] = lifecycleStatus;
    if (modelType != null) query['modelType'] = modelType;
    if (version != null) query['version'] = '$version';
    if (dateFrom != null) query['dateFrom'] = dateFrom;
    if (dateTo != null) query['dateTo'] = dateTo;
    final uri = Uri(path: '/api/admin/models', queryParameters: query);
    return ModelReviewPage.fromJson(
      _data(await _apiClient.getJson(uri.toString())),
    );
  }

  @override
  Future<ModelVersionReview> getModel(String id) async =>
      ModelVersionReview.fromJson(
        _data(
          await _apiClient.getJson(
            '/api/admin/models/${Uri.encodeComponent(id)}',
          ),
        ),
      );

  @override
  Future<void> train(String breadCategoryId) async {
    await _apiClient.postJson('/api/admin/models/train', {
      'breadCategoryId': breadCategoryId,
    }, timeout: const Duration(seconds: 150));
  }

  @override
  Future<void> evaluate(String modelId) async {
    await _apiClient.postJson(
      '/api/admin/models/${Uri.encodeComponent(modelId)}/evaluate',
      {},
      timeout: const Duration(seconds: 150),
    );
  }

  @override
  Future<void> activate(String modelId, String evaluationId) async {
    await _apiClient.postJson(
      '/api/admin/models/${Uri.encodeComponent(modelId)}/activate',
      {'confirm': true, 'evaluationId': evaluationId},
    );
  }

  @override
  Future<void> restore(String modelId) async {
    await _apiClient.postJson(
      '/api/admin/models/${Uri.encodeComponent(modelId)}/restore',
      {'confirm': true},
    );
  }

  void close() => _apiClient.close();
}
