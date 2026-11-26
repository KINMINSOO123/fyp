import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/reports/domain/report_models.dart';
import 'package:fyp/features/reports/presentation/waste_trend_chart.dart';

Map<String, dynamic> _row(
  String date,
  int produced,
  int sold,
  int donated,
  int discarded,
  int toAllocate, {
  int nonCompleted = 0,
}) {
  final surplus = produced - sold;
  return {
    'date': date,
    'breadCategoryName': 'Butter Sugar Bun',
    'dataOrigin': 'SIMULATION_GENERATED',
    'simulationMethod': 'INDEPENDENT_CURRENT_WEATHER_V3',
    'forecastHorizon': 'NEXT_DAY',
    'predictedUnitsSold': sold,
    'produced': produced,
    'unitsSold': sold,
    'leftover': surplus,
    'donated': donated + nonCompleted,
    'wasted': discarded,
    'completedDonated': donated,
    'trendToAllocate': toAllocate,
    'unfinishedDonationUnits': nonCompleted,
    'salesPredictionError': 0,
    'revenue': 0,
    'ingredientCost': 0,
    'grossProfit': 0,
    'evaluationDataOrigin': null,
    'evaluationUnitsSold': null,
    'evaluationPredictionError': null,
  };
}

BakeryReport _report(String from, String to, List<Map<String, dynamic>> rows) =>
    BakeryReport.fromJson({
      'sourceLabel': 'SIMULATED_OPERATIONAL_RESULTS',
      'generatedAt': '2026-11-23T00:00:00Z',
      'suggestedActions': {'status': 'NO_MATCH', 'actions': []},
      'filters': {
        'period': 'CUSTOM',
        'fromDate': from,
        'toDate': to,
        'breadCategoryId': null,
      },
      'totals': {
        'resultCount': rows.length,
        'predictedUnitsSold': 0,
        'produced': 0,
        'unitsSold': 0,
        'lostSales': 0,
        'estimatedDemand': 0,
        'leftover': 0,
        'donated': 0,
        'wasted': 0,
        'remainingUnallocated': 0,
        'salesPredictionError': 0,
        'revenue': 0,
        'ingredientCost': 0,
        'grossProfit': 0,
        'leftoverRatePct': null,
        'discardedWasteRatePct': null,
        'salesFulfilmentPct': null,
        'grossProfitMarginPct': null,
      },
      'rows': rows,
    });

void main() {
  test(
    'daily trend retains surplus and gaps for dates without completed results',
    () {
      final report = _report('2026-11-16', '2026-11-22', [
        _row('2026-11-16', 100, 80, 15, 5, 0),
        _row('2026-11-18', 10, 6, 1, 1, 2),
      ]);
      final trend = buildWasteTrend(report, weekly: false);
      expect(trend.surplus, 24);
      expect(trend.donated, 16);
      expect(trend.discarded, 6);
      expect(trend.toAllocate, 2);
      expect(trend.points.length, 7);
      expect(trend.points[0].surplus, 20);
      expect(trend.points[1].hasCompleted, isFalse);
      expect(trend.points[2].surplus, 4);
    },
  );

  test(
    'monthly trend groups by weeks and keeps partial weeks within range',
    () {
      final report = _report('2026-11-01', '2026-11-30', [
        _row('2026-11-01', 100, 80, 15, 5, 0),
        _row('2026-11-02', 10, 6, 1, 1, 2),
      ]);
      final trend = buildWasteTrend(report, weekly: true);
      expect(trend.points.first.start, '2026-11-01');
      expect(trend.points.first.end, '2026-11-01');
      expect(trend.points[1].start, '2026-11-02');
      expect(trend.points[1].end, '2026-11-08');
      expect(trend.points.length, 6);
    },
  );

  testWidgets(
    'compact chart shows quantities on a narrow phone at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final report = _report('2026-11-16', '2026-11-16', [
        _row('2026-11-16', 100, 80, 15, 5, 0),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
                child: WasteTrendChart(report: report, weekly: false),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Waste Trend'), findsOneWidget);
      expect(find.text('20'), findsOneWidget);
      await tester.ensureVisible(find.textContaining('Donated: 15 units'));
      expect(find.textContaining('Donated: 15 units'), findsOneWidget);
      expect(find.textContaining('Discarded: 5 units'), findsOneWidget);
      expect(
        find.textContaining('Pending allocation: 0 units'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'empty state does not present incomplete operations as zero surplus',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WasteTrendChart(
              report: _report('2026-11-16', '2026-11-16', []),
              weekly: false,
            ),
          ),
        ),
      );
      expect(
        find.text('No completed operations in this range.'),
        findsOneWidget,
      );
      expect(find.text('No surplus in these completed results.'), findsNothing);
      expect(find.text('0'), findsNothing);
    },
  );
}
