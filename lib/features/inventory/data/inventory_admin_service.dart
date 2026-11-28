import 'dart:math';

import '../../../core/network/api_client.dart';

String newBatchReceiptKey() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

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
  Future<void> receiveBatches(List<Map<String, dynamic>> rows);
  Future<void> removeBatchStock(String batchId, Map<String, dynamic> data);
  Future<int> scanAlerts();
}

abstract interface class StockExpiryGateway {
  Future<Map<String, dynamic>> stockExpiry({
    String? ingredientId,
    int page = 1,
  });
  Future<List<Map<String, dynamic>>> ingredientHistory(
    String ingredientId,
    int page,
  );
  Future<List<String>> recipesUsingIngredient(String ingredientId);
}

abstract interface class InventoryBatchLookup {
  Future<List<Map<String, dynamic>>> lookupBatches({
    String? ingredientId,
    String? batchReference,
    required int page,
  });
}

abstract interface class IngredientDeletionGateway {
  Future<Map<String, dynamic>> deleteUnusedIngredient(String ingredientId);
}

class InventoryAdminService
    implements
        InventoryAdminGateway,
        StockExpiryGateway,
        InventoryBatchLookup,
        IngredientDeletionGateway {
  InventoryAdminService({ApiClient? apiClient})
    : _api = apiClient ?? ApiClient();
  final ApiClient _api;

  @override
  Future<List<String>> recipesUsingIngredient(String ingredientId) async =>
      _items(
        await _api.getJson('/api/inventory/ingredients/$ingredientId/recipes'),
      ).map((item) => item['name'] as String).toList();

  @override
  Future<Map<String, dynamic>> stockExpiry({
    String? ingredientId,
    int page = 1,
  }) async {
    final uri = Uri(
      path: '/api/inventory/stock-expiry',
      queryParameters: {
        'ingredientId': ?ingredientId,
        if (ingredientId != null) 'page': '$page',
      },
    );
    final response = await _api.getJson(uri.toString());
    final data = response['data'];
    if (data is! Map<String, dynamic> || data['today'] is! String) {
      throw const FormatException('Invalid stock expiry response.');
    }
    return {'today': data['today'], 'items': _items(response)};
  }

  @override
  Future<List<Map<String, dynamic>>> ingredientHistory(
    String ingredientId,
    int page,
  ) => lookupBatches(ingredientId: ingredientId, page: page);

  @override
  Future<List<Map<String, dynamic>>> lookupBatches({
    String? ingredientId,
    String? batchReference,
    required int page,
  }) => _api
      .getJson(
        Uri(
          path: '/api/inventory/batches',
          queryParameters: {
            'ingredientId': ?ingredientId,
            'batchReference': ?batchReference,
            'page': '$page',
          },
        ).toString(),
      )
      .then(_items);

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
  Future<Map<String, dynamic>> deleteUnusedIngredient(
    String ingredientId,
  ) async {
    final response = await _api.deleteJson(
      '/api/inventory/ingredients/$ingredientId',
    );
    final result = response['data'];
    if (result is! Map<String, dynamic> || result['deleted'] is! bool) {
      throw const FormatException('Invalid ingredient deletion response.');
    }
    return result;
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
  Future<void> receiveBatches(List<Map<String, dynamic>> rows) async {
    await _api.postJson('/api/inventory/batches/bulk', {'rows': rows});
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
