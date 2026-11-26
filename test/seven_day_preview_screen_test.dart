import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/prediction/presentation/seven_day_preview_screen.dart';

Map<String, dynamic> fixture({bool partial = false}) => {
  'startDate': '2026-11-26',
  'endDate': '2026-12-02',
  'updatedAtBakery': '25 Nov 2026, 10:00',
  'previousStartDate': '2026-11-18',
  'previousEndDate': '2026-11-24',
  'categories': [
    for (final name in ['Coconut Bun', 'Coffee Bun'])
      {
        'breadCategoryName': name,
        'previousWeek': {
          'daily': [
            {'date': '2026-11-24', 'units': 10},
          ],
        },
        'days': [
          for (var i = 0; i < 7; i++)
            {
              'targetDate': DateTime(
                2026,
                11,
                26 + i,
              ).toIso8601String().substring(0, 10),
              'predictedUnitsSold': 20,
            },
        ],
      },
  ],
  'unavailable': [
    if (partial) {'breadCategoryName': 'Missing Bun'},
  ],
};

void main() {
  test('comparison handles zero, increases and decreases', () {
    expect(previewComparison(0, 10), '↑ 10 units');
    expect(previewComparison(0, 0), '0 units');
    expect(previewComparison(100, 80), '↓ 20.0%');
    expect(previewComparison(4000, 4435), '↑ 10.9%');
    expect(previewComparison(620, 4435, recordedDays: 1), '↑ 2.2%');
  });
  testWidgets('all categories aggregate; selection changes scope', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SevenDayPreviewContent(data: fixture()),
          ),
        ),
      ),
    );
    expect(find.text('280 units'), findsWidgets);
    expect(find.text('1 day recorded'), findsOneWidget);
    expect(find.text('Daily average comparison'), findsOneWidget);
    expect(find.text('Recorded'), findsOneWidget);
    expect(find.text('Predicted'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('20 units')).dy,
      tester.getTopLeft(find.text('280 units').last).dy,
    );
    expect(find.text('Forecast insight'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coconut Bun').last);
    await tester.pumpAndSettle();
    expect(find.text('140 units'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
  testWidgets('narrow large text keeps partial coverage explicit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SevenDayPreviewContent(data: fixture(partial: true)),
          ),
        ),
      ),
    );
    expect(find.textContaining('This total is incomplete'), findsOneWidget);
    expect(find.textContaining('Change unavailable'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
