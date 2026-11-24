import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/reports/data/report_service.dart';
import 'package:fyp/features/reports/domain/report_models.dart';
import 'package:fyp/features/reports/presentation/reports_screen.dart';

class _ReportGateway implements ReportGateway {
  final calls = <Map<String, String>>[];
  Map<String, String>? exportFilters;
  String? exportFormat;

  @override
  Future<List<ReportCategory>> categories() async => const [
    ReportCategory(id: 'category-1', name: 'Butter Sugar Bun'),
    ReportCategory(id: 'category-2', name: 'Red Bean Bun'),
  ];

  @override
  Future<BakeryReport> get(Map<String, String> filters) async {
    calls.add({...filters});
    final date = filters['date'] ?? '2026-11-17';
    final from = filters['fromDate'] ?? date;
    final to = filters['toDate'] ?? date;
    return BakeryReport.fromJson({
      'sourceLabel': 'SIMULATED_OPERATIONAL_RESULTS',
      'generatedAt': '2026-11-17T10:00:00Z',
      'suggestedActions': {'status': 'INSUFFICIENT_HISTORY', 'actions': []},
      'filters': {
        'period': filters['period'] ?? 'DAY',
        'fromDate': from,
        'toDate': to,
        'breadCategoryId': filters['breadCategoryId'],
      },
      'totals': {
        'resultCount': 2,
        'predictedUnitsSold': 12,
        'produced': 10,
        'unitsSold': 8,
        'lostSales': 1,
        'estimatedDemand': 9,
        'leftover': 2,
        'donated': 1,
        'wasted': 0,
        'remainingUnallocated': 1,
        'salesPredictionError': -4,
        'revenue': 24,
        'ingredientCost': 7,
        'grossProfit': 17,
        'leftoverRatePct': 20,
        'discardedWasteRatePct': 0,
        'salesFulfilmentPct': 88.89,
        'grossProfitMarginPct': 70.83,
      },
      'rows': [
        for (final (name, produced, sold, leftover) in [
          ('Butter Sugar Bun', 6, 5, 1),
          ('Red Bean Bun', 4, 3, 1),
        ])
          {
            'date': from == to ? from : '2026-11-17',
            'breadCategoryName': name,
            'dataOrigin': 'SIMULATION_GENERATED',
            'simulationMethod': 'INDEPENDENT_BASELINE_V3',
            'forecastHorizon': 'NEXT_DAY',
            'predictedUnitsSold': 6,
            'produced': produced,
            'unitsSold': sold,
            'leftover': leftover,
            'donated': 0,
            'wasted': 0,
            'completedDonated': 0,
            'trendToAllocate': leftover,
            'unfinishedDonationUnits': 0,
            'salesPredictionError': sold - 6,
            'revenue': sold * 3,
            'ingredientCost': 3.5,
            'grossProfit': sold * 3 - 3.5,
            'evaluationDataOrigin': null,
            'evaluationUnitsSold': null,
            'evaluationPredictionError': null,
          },
      ],
    });
  }

  @override
  Future<String> export(Map<String, String> filters, String format) async {
    exportFilters = {...filters};
    exportFormat = format;
    return 'report.$format';
  }
}

void main() {
  testWidgets('reports keep month, category and export filters together', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final gateway = _ReportGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 640),
            textScaler: TextScaler.linear(1.3),
          ),
          child: ReportsScreen(gateway: gateway),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reports'), findsOneWidget);
    expect(find.text('Period totals'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Produced vs sold'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Produced vs sold'), findsOneWidget);
    expect(find.text('By bread category'), findsOneWidget);
    expect(tester.takeException(), isNull);

    tester.state<ScrollableState>(find.byType(Scrollable).first)
        .position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(gateway.calls.last['period'], 'CUSTOM');
    expect(gateway.calls.last['fromDate'], '2026-11-01');
    expect(gateway.calls.last['toDate'], '2026-11-30');

    await tester.scrollUntilVisible(find.text('Daily completed results'), 180,
      scrollable: find.byType(Scrollable).first);
    expect(find.text('Daily completed results'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('All categories'), -180,
      scrollable: find.byType(Scrollable).first);

    await tester.tap(find.text('All categories'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Search bread category'),
      'red bean',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Red Bean Bun').last);
    await tester.pumpAndSettle();
    expect(gateway.calls.last['breadCategoryId'], 'category-2');

    await tester.scrollUntilVisible(
      find.text('Export'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export CSV'));
    await tester.pumpAndSettle();
    expect(gateway.exportFormat, 'CSV');
    expect(gateway.exportFilters, gateway.calls.last);
    expect(tester.takeException(), isNull);
  });
}
