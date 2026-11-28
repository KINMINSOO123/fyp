import 'package:flutter/services.dart';

import '../../../core/network/api_client.dart';
import '../domain/report_models.dart';
import '../domain/prediction_accuracy.dart';

abstract interface class ReportGateway {
  Future<List<DisposalEvidenceRecord>> getDisposalEvidence(
    ReportFilters filters,
    String reason,
  );
  Future<BakeryReport> get(Map<String, String> filters);
  Future<List<ReportCategory>> categories();
  Future<DailyRecordsPage> getDailyRecords(
    ReportFilters filters, {
    required int page,
  });
  Future<String> export(Map<String, String> filters, String format);
  Future<AccuracyComparison> getAccuracy(Map<String, String> filters);
  Future<List<AccuracySample>> getAccuracyHistory(String? categoryId);
}

class ReportService implements ReportGateway {
  ReportService({ApiClient? apiClient}) : _apiClient = apiClient ?? ApiClient();
  final ApiClient _apiClient;
  static const _channel = MethodChannel('smart_bakery/report_exports');

  String _path(String path, Map<String, String> filters) => Uri(
    path: path,
    queryParameters: filters.isEmpty ? null : filters,
  ).toString();

  @override
  Future<List<DisposalEvidenceRecord>> getDisposalEvidence(
    ReportFilters filters,
    String reason,
  ) async {
    final data = (await _apiClient.getJson(
      _path('/api/reports/disposal-evidence', {
        'period': 'CUSTOM',
        'fromDate': filters.fromDate,
        'toDate': filters.toDate,
        'breadCategoryId': ?filters.breadCategoryId,
        'reason': reason,
      }),
    ))['data'];
    if (data is! List || data.any((row) => row is! Map<String, dynamic>)) {
      throw const FormatException('Invalid disposal evidence.');
    }
    return [
      for (final row in data)
        DisposalEvidenceRecord.fromJson(row as Map<String, dynamic>),
    ];
  }

  @override
  Future<BakeryReport> get(Map<String, String> filters) async {
    final response = await _apiClient.getJson(
      _path('/api/reports', filters),
      timeout: const Duration(seconds: 35),
    );
    if (response['data'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid report response.');
    }
    return BakeryReport.fromJson(response['data'] as Map<String, dynamic>);
  }

  Future<TodayTaskSet> getTodayActions() async {
    final response = await _apiClient.getJson('/api/reports/today-actions');
    final data = response['data'];
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid today actions response.');
    }
    return TodayTaskSet.fromJson(data);
  }

  @override
  Future<DailyRecordsPage> getDailyRecords(
    ReportFilters filters, {
    required int page,
  }) async {
    final response = await _apiClient.getJson(
      _path('/api/reports/daily-records', {
        'period': 'CUSTOM',
        'fromDate': filters.fromDate,
        'toDate': filters.toDate,
        'breadCategoryId': ?filters.breadCategoryId,
        'page': '$page',
      }),
    );
    final data = response['data'];
    if (data is! Map<String, dynamic> || data['page'] != page) {
      throw const FormatException('Invalid daily records response.');
    }
    return DailyRecordsPage.fromJson(data);
  }

  Future<Map<String, dynamic>> _accuracy(
    String path,
    Map<String, String> filters,
  ) async {
    final response = await _apiClient.getJson(
      _path(path, filters),
      timeout: const Duration(seconds: 35),
    );
    final data = response['data'];
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid prediction accuracy response.');
    }
    return data;
  }

  @override
  Future<AccuracyComparison> getAccuracy(Map<String, String> filters) async {
    final data = await _accuracy('/api/reports/prediction-accuracy', filters);
    final selected = data['selected'];
    final previous = data['previous'];
    if (selected is! Map<String, dynamic> ||
        previous is! Map<String, dynamic>) {
      throw const FormatException('Invalid prediction accuracy comparison.');
    }
    return AccuracyComparison(
      selected: AccuracySample.fromJson(selected),
      previous: AccuracySample.fromJson(previous),
    );
  }

  @override
  Future<List<AccuracySample>> getAccuracyHistory(String? categoryId) async {
    final data = await _accuracy('/api/reports/prediction-accuracy/history', {
      'breadCategoryId': ?categoryId,
    });
    final months = data['months'];
    if (months is! List ||
        months.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid prediction accuracy history.');
    }
    return [
      for (final item in months)
        AccuracySample.fromJson(item as Map<String, dynamic>, monthly: true),
    ];
  }

  @override
  Future<List<ReportCategory>> categories() async {
    final response = await _apiClient.getJson('/api/reports/categories');
    final data = response['data'];
    if (data is! List || data.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid report categories.');
    }
    return data
        .map((item) => ReportCategory.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<String> export(Map<String, String> filters, String format) async {
    if (format != 'CSV' && format != 'PDF') {
      throw const FormatException('Invalid export format.');
    }
    final path = _path('/api/reports/export', {...filters, 'format': format});
    final mimeType = format == 'CSV' ? 'text/csv' : 'application/pdf';
    final file = await _apiClient.getFile(path, contentType: mimeType);
    final saved = await _channel.invokeMethod<String>('saveToDownloads', {
      'filename': file.filename,
      'mimeType': mimeType,
      'bytes': file.bytes,
    });
    if (saved == null) throw const FormatException('Unable to save report.');
    return saved;
  }

  void close() => _apiClient.close();
}
