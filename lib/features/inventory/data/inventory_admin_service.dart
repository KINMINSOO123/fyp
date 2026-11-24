import '../../../core/network/api_client.dart';

abstract interface class InventoryAdminGateway {
  Future<List<Map<String, dynamic>>> categories();
  Future<List<Map<String, dynamic>>> ingredients();
  Future<List<Map<String, dynamic>>> recipe(String categoryId);
  Future<List<Map<String, dynamic>>> batches(int page);
  Future<void> saveCategory(Map<String, dynamic> data, {String? id});
  Future<Map<String, dynamic>> categoryLifecycleStatus(String categoryId);
  Future<void> deleteUnusedCategory(String categoryId);
  Future<void> saveIngredient(Map<String, dynamic> data, {String? id});
  Future<void> replaceRecipe(
    String categoryId,
    List<Map<String, dynamic>> items,
  );
  Future<void> receiveBatch(Map<String, dynamic> data);
  Future<void> removeBatchStock(String batchId, Map<String, dynamic> data);
  Future<int> scanAlerts();
}

class InventoryAdminService implements InventoryAdminGateway {
  InventoryAdminService({ApiClient? apiClient})
    : _api = apiClient ?? ApiClient();
  final ApiClient _api;

  List<Map<String, dynamic>> _items(Map<String, dynamic> response) {
    final data = response['data'];
    final list = data is List
        ? data
        : data is Map
        ? data['items']
        : null;
    if (list is! List) {
      throw const FormatException('Invalid inventory response.');
    }
    return list.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid inventory item.');
      }
      return item;
    }).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> categories() async =>
      _items(await _api.getJson('/api/inventory/categories'));
  @override
  Future<List<Map<String, dynamic>>> ingredients() async =>
      _items(await _api.getJson('/api/inventory/ingredients'));
  @override
  Future<List<Map<String, dynamic>>> recipe(String categoryId) async => _items(
    await _api.getJson('/api/inventory/categories/$categoryId/recipe'),
  );
  @override
  Future<List<Map<String, dynamic>>> batches(int page) async =>
      _items(await _api.getJson('/api/inventory/batches?page=$page'));
  @override
  Future<void> saveCategory(Map<String, dynamic> data, {String? id}) async {
    if (id == null) {
      await _api.postJson('/api/inventory/categories', data);
    } else {
      await _api.patchJson('/api/inventory/categories/$id', data);
    }
  }

  @override
  Future<Map<String, dynamic>> categoryLifecycleStatus(
    String categoryId,
  ) async {
    final response = await _api.getJson(
      '/api/inventory/categories/$categoryId/lifecycle',
    );
    final data = response['data'];
    if (data is! Map<String, dynamic> ||
        data.values.any((value) => value is! int)) {
      throw const FormatException('Invalid category dependency status.');
    }
    return data;
  }

  @override
  Future<void> deleteUnusedCategory(String categoryId) async {
    await _api.deleteJson('/api/inventory/categories/$categoryId');
  }

  @override
  Future<void> saveIngredient(Map<String, dynamic> data, {String? id}) async {
    if (id == null) {
      await _api.postJson('/api/inventory/ingredients', data);
    } else {
      await _api.patchJson('/api/inventory/ingredients/$id', data);
    }
  }

  @override
  Future<void> replaceRecipe(
    String categoryId,
    List<Map<String, dynamic>> items,
  ) async {
    await _api.putJson('/api/inventory/categories/$categoryId/recipe', {
      'items': items,
    });
  }

  @override
  Future<void> receiveBatch(Map<String, dynamic> data) async {
    await _api.postJson('/api/inventory/batches', data);
  }

  @override
  Future<void> removeBatchStock(
    String batchId,
    Map<String, dynamic> data,
  ) async {
    await _api.patchJson('/api/inventory/batches/$batchId/stock', data);
  }

  @override
  Future<int> scanAlerts() async {
    final response = await _api.postJson(
      '/api/admin/inventory/scan-alerts',
      {},
    );
    final data = response['data'];
    if (data is! Map<String, dynamic> || data['detected'] is! int) {
      throw const FormatException('Invalid inventory alert result.');
    }
    return data['detected'] as int;
  }

  void close() => _api.close();
}
