import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/home/presentation/role_navigation_controller.dart';
import 'package:fyp/features/reports/data/report_service.dart';
import 'package:fyp/features/reports/domain/prediction_accuracy.dart';
import 'package:fyp/features/reports/domain/report_models.dart';
import 'package:fyp/features/reports/presentation/report_quantity_chart.dart';
import 'package:fyp/features/reports/presentation/reports_screen.dart';
import 'package:fyp/features/reports/presentation/waste_comparison.dart';

class _ReportGateway implements ReportGateway {
  final calls = <Map<String, String>>[];
  final emptyFromDates = <String>{};
  Map<String, String>? exportFilters;
  String? exportFormat;
  final accuracyCalls = <Map<String, String>>[];
  final accuracyHistoryCalls = <String?>[];
  final dailyRecordCalls = <(ReportFilters, int)>[];
  final evidenceCalls = <(ReportFilters, String)>[];
  Completer<List<DisposalEvidenceRecord>>? pendingEvidence;

  @override
  Future<List<DisposalEvidenceRecord>> getDisposalEvidence(
    ReportFilters filters,
    String reason,
  ) async {
    evidenceCalls.add((filters, reason));
    final pending = pendingEvidence;
    if (pending != null) return pending.future;
    return [
      DisposalEvidenceRecord(
        categoryName: 'Red Bean Bun',
        resultDate: '2026-11-17',
        disposalDate: '2026-11-18',
        quantity: reason == 'DAMAGED' ? 3 : 1,
      ),
    ];
  }

  @override
  Future<AccuracyComparison> getAccuracy(Map<String, String> filters) async {
    accuracyCalls.add({...filters});
    final month = filters['period'] == 'MONTH';
    final week = filters['period'] == 'WEEK';
    final category = filters['breadCategoryId'] != null;
    return AccuracyComparison(
      selected: AccuracySample(
        fromDate: month ? '2026-11-01' : '2026-11-17',
        toDate: '2026-11-17',
        sampleCount: 3,
        mae: week ? 0 : 4,
      ),
      previous: AccuracySample(
        fromDate: month ? '2026-10-01' : '2026-11-16',
        toDate: month ? '2026-10-17' : '2026-11-16',
        sampleCount: category ? 0 : 2,
        mae: category
            ? null
            : (month || week)
            ? 0
            : 5,
      ),
    );
  }

  @override
  Future<List<AccuracySample>> getAccuracyHistory(String? categoryId) async {
    accuracyHistoryCalls.add(categoryId);
    return const [
      AccuracySample(fromDate: '2026-09-01', sampleCount: 5, mae: 7),
      AccuracySample(fromDate: '2026-10-01', sampleCount: 0, mae: null),
      AccuracySample(fromDate: '2026-11-01', sampleCount: 3, mae: 0),
    ];
  }

  @override
  Future<List<ReportCategory>> categories() async => const [
    ReportCategory(id: 'category-1', name: 'Butter Sugar Bun'),
    ReportCategory(id: 'category-2', name: 'Red Bean Bun'),
  ];

  @override
  Future<BakeryReport> get(Map<String, String> filters) async {
    calls.add({...filters});
    return _reportFor(filters);
  }

  @override
  Future<DailyRecordsPage> getDailyRecords(
    ReportFilters filters, {
    required int page,
  }) async {
    dailyRecordCalls.add((filters, page));
    final byDay = filters.fromDate == filters.toDate;
    final dates = byDay
        ? [filters.fromDate]
        : page == 1
        ? ['2026-11-17', '2026-11-16']
        : ['2026-11-15'];
    return DailyRecordsPage(
      page: page,
      hasMore: !byDay && page == 1,
      rows: [
        for (final date in dates)
          ..._reportFor({
            'date': date,
            'breadCategoryId': ?filters.breadCategoryId,
          }).rows,
      ],
    );
  }

  BakeryReport _reportFor(Map<String, String> filters) {
    final date = filters['date'] ?? '2026-11-17';
    final day = DateTime.parse('${date}T00:00:00Z');
    final monday = day.subtract(Duration(days: day.weekday - 1));
    final week = filters['period'] == 'WEEK';
    final from =
        filters['fromDate'] ??
        (week ? monday.toIso8601String().substring(0, 10) : date);
    final to =
        filters['toDate'] ??
        (week
            ? monday
                  .add(const Duration(days: 6))
                  .toIso8601String()
                  .substring(0, 10)
            : date);
    return BakeryReport.fromJson({
      'sourceLabel': 'SIMULATED_OPERATIONAL_RESULTS',
      'generatedAt': '2026-11-17T10:00:00Z',
      'disposalByReason': [
        {'reasonCode': 'DAMAGED', 'label': 'Damaged', 'quantity': 1},
        {'reasonCode': 'EXPIRED', 'label': 'Expired', 'quantity': 1},
      ],
      'suggestedActions': {
        'status': 'MATCHES',
        'actions': [
          {
            'kind': 'DISPOSAL',
            'title': 'Review Red Bean Bun disposal',
            'breadCategoryName': 'Red Bean Bun',
            'evidence': 'One damaged unit.',
            'why': 'Review packaging.',
            'actionLabel': 'View evidence',
            'details': [
              {'label': 'Damaged', 'value': '1 units'},
            ],
          },
        ],
      },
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
          if (!emptyFromDates.contains(from) &&
              (filters['breadCategoryId'] != 'category-2' ||
                  name == 'Red Bean Bun'))
            {
              'date': date.compareTo(from) >= 0 && date.compareTo(to) <= 0
                  ? date
                  : from,
              'breadCategoryName': name,
              'dataOrigin': 'SIMULATION_GENERATED',
              'simulationMethod': 'INDEPENDENT_BASELINE_V3',
              'forecastHorizon': 'SAME_DAY',
              'predictedUnitsSold': 6,
              'produced': produced,
              'unitsSold': sold,
              'lostSales': name == 'Red Bean Bun' ? 1 : 0,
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
  testWidgets('waste comparison distinguishes missing records from zero', (
    tester,
  ) async {
    final gateway = _ReportGateway()..emptyFromDates.add('2026-11-16');
    final report = await gateway.get({'date': '2026-11-17'});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WasteComparison(
            gateway: gateway,
            report: report,
            period: 'DAY',
            today: '2026-11-17',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No data'), findsOneWidget);
    expect(find.text('0 units discarded'), findsOneWidget);
    expect(find.text('No change'), findsNothing);
  });

  testWidgets('prediction accuracy compares periods and filters full history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = _ReportGateway();
    await tester.pumpWidget(MaterialApp(home: ReportsScreen(gateway: gateway)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate((widget) => widget is DropdownButtonFormField),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prediction Accuracy Report').last);
    await tester.pumpAndSettle();

    expect(find.text('Average forecast error'), findsOneWidget);
    expect(find.text('↓ Lower error · −20.00%'), findsOneWidget);
    expect(find.text('3 samples'), findsOneWidget);
    expect(find.text('2 samples'), findsOneWidget);
    await tester.tap(find.byTooltip('About average forecast error'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This measures how far forecasts were from simulated customer demand. Lower is better.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Week'));
    await tester.pumpAndSettle();
    expect(find.text('No change'), findsOneWidget);

    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(gateway.accuracyCalls.last, {
      'period': 'MONTH',
      'date': '2026-11-17',
    });
    expect(find.text('↑ Higher error · +4.00 units'), findsOneWidget);
    expect(find.text('1 Oct 2026 – 17 Oct 2026'), findsOneWidget);

    await tester.tap(find.text('Full Data Prediction Accuracy'));
    await tester.pumpAndSettle();
    expect(gateway.accuracyHistoryCalls.last, isNull);
    expect(find.text('Choose month'), findsNothing);
    expect(find.text('MAE (units)'), findsOneWidget);
    expect(find.text('0 samples'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    await tester.tap(find.text('All categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Red Bean Bun').last);
    await tester.pumpAndSettle();
    expect(gateway.accuracyHistoryCalls.last, 'category-2');

    await tester.ensureVisible(find.text('Period Comparison'));
    await tester.tap(find.text('Period Comparison'));
    await tester.pumpAndSettle();
    expect(gateway.accuracyCalls.last, {
      'period': 'MONTH',
      'date': '2026-11-17',
      'breadCategoryId': 'category-2',
    });
    expect(
      find.text('No matching forecast and sales simulation records'),
      findsOneWidget,
    );
    expect(find.textContaining('Higher error'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('report types isolate sections and share filters and export', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final gateway = _ReportGateway();
    final navigation = RoleNavigationController.instance;
    navigation.configure(
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
      ],
      onSelected: (_) {},
    );
    navigation.select(1);
    addTearDown(navigation.clear);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => PersistentRoleNavigation(child: child!),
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
    final scrollable = find.byType(Scrollable).first;
    final position = tester.state<ScrollableState>(scrollable).position;

    Future<void> showSection(String label) async {
      await tester.scrollUntilVisible(
        find.text(label),
        180,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
    }

    Future<void> selectType(String label) async {
      position.jumpTo(12);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate((widget) => widget is DropdownButtonFormField),
      );
      await tester.pumpAndSettle();
      expect(find.text('Produced vs Sold Report'), findsNothing);
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(position.pixels, 0);
    }

    expect(find.text('Reports'), findsOneWidget);
    expect(find.text('Operational Report'), findsOneWidget);
    expect(find.text('Period totals'), findsOneWidget);
    expect(find.text('Waste Trend'), findsNothing);
    expect(find.text('Insights'), findsNothing);
    await showSection('Operations details');
    await tester.tap(find.text('Operations details'));
    await tester.pumpAndSettle();
    await showSection('Sales fulfilment');
    expect(find.text('Estimated customer demand'), findsOneWidget);
    expect(
      find.textContaining('signed error', findRichText: true),
      findsNothing,
    );
    expect(find.text('Waste rates'), findsNothing);
    await showSection('Produced vs sold');
    expect(find.text('Production & Sales by Category'), findsNothing);
    await showSection('View daily records');
    expect(find.text('Daily category records'), findsNothing);
    expect(gateway.dailyRecordCalls, isEmpty);
    expect(tester.takeException(), isNull);

    await selectType('Waste Report');
    expect(find.text('Waste Trend'), findsOneWidget);
    await showSection('Disposal by reason');
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Waste Comparison'), findsOneWidget);
    expect(find.text('Operations details'), findsNothing);

    position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(gateway.calls.last['period'], 'CUSTOM');
    expect(gateway.calls.last['fromDate'], '2026-11-01');
    expect(gateway.calls.last['toDate'], '2026-11-30');

    await showSection('Waste Comparison');
    expect(find.text('Waste Comparison'), findsOneWidget);

    position.jumpTo(0);
    await tester.pumpAndSettle();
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
    await showSection('Waste Comparison');
    expect(
      gateway.calls.any(
        (call) =>
            call['fromDate'] == '2026-10-01' &&
            call['toDate'] == '2026-10-17' &&
            call['breadCategoryId'] == 'category-2',
      ),
      isTrue,
    );

    Future<void> checkWastePeriod(String period, String from, String to) async {
      position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(find.text(period));
      await tester.pumpAndSettle();
      await showSection('Waste Comparison');
      expect(
        gateway.calls.any(
          (call) =>
              call['fromDate'] == from &&
              call['toDate'] == to &&
              call['breadCategoryId'] == 'category-2',
        ),
        isTrue,
      );
      expect(find.text('Selected period · So far'), findsOneWidget);
      expect(find.text('No change'), findsOneWidget);
    }

    await checkWastePeriod('Day', '2026-11-16', '2026-11-16');
    await checkWastePeriod('Week', '2026-11-09', '2026-11-10');
    await checkWastePeriod('Month', '2026-10-01', '2026-10-17');

    for (final (reason, label, index) in [
      ('DAMAGED', 'Damaged', 0),
      ('EXPIRED', 'Expired', 1),
    ]) {
      final button = find.text('View evidence').at(index);
      await tester.scrollUntilVisible(button, -90, scrollable: scrollable);
      await tester.pumpAndSettle();
      final offset = position.pixels;
      if (reason == 'EXPIRED') {
        gateway.pendingEvidence = Completer<List<DisposalEvidenceRecord>>();
      }
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final heading = find.text('$label disposal evidence');
      expect(heading, findsOneWidget);
      expect(
        tester.getBottomRight(heading).dy,
        lessThan(tester.getTopLeft(find.byType(NavigationBar)).dy),
      );
      final (filters, requestedReason) = gateway.evidenceCalls.last;
      expect(requestedReason, reason);
      expect(filters.fromDate, '2026-11-01');
      expect(filters.toDate, '2026-11-30');
      expect(filters.breadCategoryId, 'category-2');
      if (reason == 'EXPIRED') {
        expect(find.text('Loading disposal evidence…'), findsOneWidget);
        gateway.pendingEvidence!.completeError(StateError('Unavailable'));
        gateway.pendingEvidence = null;
        await tester.pumpAndSettle();
        expect(find.text('Couldn’t load disposal evidence.'), findsOneWidget);
        await tester.tap(find.text('Retry'));
      }
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          reason == 'DAMAGED' ? '3 units discarded' : '1 unit discarded',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Disposed: 18 Nov 2026'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(position.pixels, offset);
    }
    final expiredEvidence = find.text('View evidence').last;
    gateway.pendingEvidence = Completer<List<DisposalEvidenceRecord>>()..complete([]);
    await tester.tap(expiredEvidence);
    await tester.pumpAndSettle();
    expect(find.text('No matching disposal records.'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    gateway.pendingEvidence = null;

    final requestCount = gateway.calls.length;
    await selectType('Operational Report');
    expect(find.text('Waste Trend'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Month'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Month'))
          .selected,
      isTrue,
    );
    expect(find.text('Red Bean Bun'), findsWidgets);
    await showSection('Produced vs sold');
    expect(find.text('By bread category'), findsOneWidget);
    final chart = find.byType(ReportQuantityChart);
    expect(
      tester
          .widget<ReportQuantityChart>(chart)
          .report
          .rows
          .single
          .breadCategoryName,
      'Red Bean Bun',
    );
    await showSection('Most estimated lost sales');
    expect(find.text('Most surplus'), findsOneWidget);
    expect(find.text('Butter Sugar Bun'), findsNothing);
    expect(find.text('Insights Report'), findsNothing);
    expect(gateway.calls.length, requestCount);

    expect(find.text('Insights'), findsNothing);
    await showSection('View daily records');
    final reportOffset = position.pixels;
    await tester.tap(find.text('View daily records'));
    await tester.pumpAndSettle();
    expect(find.text('Daily category records'), findsOneWidget);
    expect(find.text('1 Nov 2026 – 30 Nov 2026'), findsOneWidget);
    expect(find.text('Red Bean Bun'), findsWidgets);
    expect(find.text('Butter Sugar Bun'), findsNothing);
    expect(
      tester.getTopLeft(find.text('17 Nov 2026')).dy,
      lessThan(tester.getTopLeft(find.text('16 Nov 2026')).dy),
    );
    expect(gateway.dailyRecordCalls.single.$2, 1);
    final recordFilters = gateway.dailyRecordCalls.single.$1;
    expect(recordFilters.fromDate, '2026-11-01');
    expect(recordFilters.toDate, '2026-11-30');
    expect(recordFilters.breadCategoryId, 'category-2');
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2'), findsOneWidget);
    expect(find.text('15 Nov 2026'), findsOneWidget);
    expect(find.text('17 Nov 2026'), findsNothing);
    expect(gateway.dailyRecordCalls.last, (recordFilters, 2));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(position.pixels, reportOffset);
    expect(gateway.calls.length, requestCount);
    expect(find.text('Daily category records'), findsNothing);
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export CSV'));
    await tester.pumpAndSettle();
    expect(gateway.exportFormat, 'CSV');
    expect(gateway.exportFilters, {
      'period': 'CUSTOM',
      'fromDate': '2026-11-01',
      'toDate': '2026-11-30',
      'breadCategoryId': 'category-2',
    });
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    final bar = find.byType(NavigationBar);
    expect(bar, findsOneWidget);
    expect(
      tester.getBottomRight(find.text('View daily records')).dy,
      lessThan(tester.getTopLeft(bar).dy),
    );

    position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Red Bean Bun').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All categories').last);
    await tester.pumpAndSettle();
    expect(gateway.calls.last.containsKey('breadCategoryId'), isFalse);
    await showSection('Produced vs sold');
    expect(tester.widget<ReportQuantityChart>(chart).report.rows.length, 2);
    await showSection('Most surplus');
    expect(find.text('Butter Sugar Bun'), findsWidgets);

    position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Day'));
    await tester.pumpAndSettle();
    await showSection('Produced vs sold');
    final refreshed = tester.widget<ReportQuantityChart>(chart).report;
    expect(refreshed.filters.fromDate, '2026-11-17');
    expect(refreshed.filters.toDate, '2026-11-17');
    await showSection('Most estimated lost sales');
    expect(find.text('Most surplus'), findsOneWidget);
    await showSection('View daily records');
    await tester.tap(find.text('View daily records'));
    await tester.pumpAndSettle();
    expect(gateway.dailyRecordCalls.last.$1.fromDate, '2026-11-17');
    expect(gateway.dailyRecordCalls.last.$1.breadCategoryId, isNull);
    expect(find.text('Butter Sugar Bun'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
