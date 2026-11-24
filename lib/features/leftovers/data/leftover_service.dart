import 'dart:convert';
import 'dart:math';

import '../../../core/network/api_client.dart';
import '../domain/leftover_models.dart';

abstract interface class LeftoverGateway {
  Future<LeftoverDay> list({String? date});
  Future<List<CharityPartner>> activeCharities();
  Future<List<DonationRow>> donations(String date);
  Future<List<WasteRow>> waste(String date);
  Future<void> donate(
    String resultId,
    int quantity,
    String charityId,
    String? notes,
  );
  Future<void> recordWaste(
    String resultId,
    int quantity,
    String reason,
    String? notes,
  );
  Future<void> advanceDonation(String donationId, String status);
}

class LeftoverService implements LeftoverGateway {
  LeftoverService({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient();
  final ApiClient _apiClient;
  final Map<String, String> _pendingAllocationKeys = {};

  String _requestId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<void> _sendAllocation(String path, Map<String, dynamic> body) async {
    final fingerprint = '$path:${jsonEncode(body)}';
    final requestId = _pendingAllocationKeys.putIfAbsent(
      fingerprint,
      _requestId,
    );
    await _apiClient.postJson(path, {'requestId': requestId, ...body});
    _pendingAllocationKeys.remove(fingerprint);
  }

  dynamic _data(Map<String, dynamic> response) {
    if (!response.containsKey('data')) {
      throw const FormatException('Invalid leftover response.');
    }
    return response['data'];
  }

  @override
  Future<LeftoverDay> list({String? date}) async {
    final path = date == null
        ? '/api/leftovers'
        : Uri(
            path: '/api/leftovers',
            queryParameters: {'date': date},
          ).toString();
    final data = _data(await _apiClient.getJson(path));
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid leftover list.');
    }
    return LeftoverDay.fromJson(data);
  }

  @override
  Future<List<CharityPartner>> activeCharities() async {
    final data = _data(await _apiClient.getJson('/api/leftovers/charities'));
    if (data is! List || data.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid charity list.');
    }
    return data
        .map((item) => CharityPartner.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<List<DonationRow>> donations(String date) async {
    final result = <DonationRow>[];
    for (var page = 1; ; page++) {
      final uri = Uri(
        path: '/api/donations',
        queryParameters: {'date': date, 'page': '$page'},
      );
      final data = _data(await _apiClient.getJson(uri.toString()));
      if (data is! Map<String, dynamic> || data['items'] is! List) {
        throw const FormatException('Invalid donation list.');
      }
      final rows = data['items'] as List;
      if (rows.any((item) => item is! Map<String, dynamic>)) {
        throw const FormatException('Invalid donation record.');
      }
      result.addAll(
        rows.map((item) => DonationRow.fromJson(item as Map<String, dynamic>)),
      );
      if (rows.length < 50) return result;
    }
  }

  @override
  Future<List<WasteRow>> waste(String date) async {
    final uri = Uri(
      path: '/api/waste-records',
      queryParameters: {'date': date},
    );
    final data = _data(await _apiClient.getJson(uri.toString()));
    if (data is! List || data.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid disposal history.');
    }
    return data
        .map((item) => WasteRow.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<void> donate(
    String resultId,
    int quantity,
    String charityId,
    String? notes,
  ) async {
    await _sendAllocation('/api/donations', {
      'dailyResultId': resultId,
      'quantity': quantity,
      'charityPartnerId': charityId,
      'notes': notes,
      'confirm': true,
    });
  }

  @override
  Future<void> recordWaste(
    String resultId,
    int quantity,
    String reason,
    String? notes,
  ) async {
    await _sendAllocation('/api/waste-records', {
      'dailyResultId': resultId,
      'quantity': quantity,
      'disposalReason': reason,
      'notes': notes,
      'confirm': true,
    });
  }

  @override
  Future<void> advanceDonation(String donationId, String status) async {
    await _apiClient.patchJson(
      '/api/donations/${Uri.encodeComponent(donationId)}/status',
      {'status': status, 'confirm': true},
    );
  }

  void close() => _apiClient.close();
}

abstract interface class CharityAdminGateway {
  Future<List<CharityPartner>> list();
  Future<void> save({
    String? id,
    required String name,
    required String? contactInfo,
    required bool isActive,
  });
}

class CharityAdminService implements CharityAdminGateway {
  CharityAdminService({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient();
  final ApiClient _apiClient;

  @override
  Future<List<CharityPartner>> list() async {
    final response = await _apiClient.getJson('/api/admin/charity-partners');
    final data = response['data'];
    if (data is! List || data.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid charity list.');
    }
    return data
        .map((item) => CharityPartner.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<void> save({
    String? id,
    required String name,
    required String? contactInfo,
    required bool isActive,
  }) async {
    final body = {
      'name': name,
      'contactInfo': contactInfo,
      'isActive': isActive,
    };
    if (id == null) {
      await _apiClient.postJson('/api/admin/charity-partners', body);
    } else {
      await _apiClient.patchJson(
        '/api/admin/charity-partners/${Uri.encodeComponent(id)}',
        body,
      );
    }
  }

  void close() => _apiClient.close();
}
