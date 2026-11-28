import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/core/network/api_client.dart';
import 'package:fyp/features/prediction/presentation/seven_day_preview_screen.dart';

Map<String, dynamic> fixture({bool partial = false}) => {
  'startDate': '2026-11-26',
  'endDate': '2026-12-02',
  'updatedAtBakery': '25 Nov 2026, 10:00',
  'previousStartDate': '2026-11-18',
  'previousEndDate': '2026-11-24',
  'categories': [
    for (final name in ['Butter Sugar Bun', 'Red Bean Bun'])
      {
        'breadCategoryId': name,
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

class _PreviewApi implements ApiClient {
  bool completed = false;
  int requests = 0;
  bool omitRedInThirtyDays = false;

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    requests++;
    final data = fixture();
    if (path.endsWith('/thirty-days')) {
      final categories = data['categories'] as List;
      final red = categories.removeLast();
      if (!omitRedInThirtyDays) categories.insert(0, red);
      data.addAll({
        'horizon': 30,
        'startDate': '2026-12-30',
        'endDate': '2027-01-28',
        'previousStartDate': completed ? '2026-11-30' : '2026-11-29',
        'previousEndDate': completed ? '2026-12-29' : '2026-12-28',
        'recordedWindow': [
          for (var i = 0; i < 30; i++)
            {
              'date': DateTime.utc(
                2026,
                11,
                (completed ? 30 : 29) + i,
              ).toIso8601String().substring(0, 10),
              'posCompleted': completed && i == 29,
            },
        ],
      });
      for (final category in data['categories'] as List) {
        category['days'] = [
          for (var index = 0; index < 30; index++)
            {
              'targetDate': DateTime.utc(
                2026,
                12,
                30 + index,
              ).toIso8601String().substring(0, 10),
              'predictedUnitsSold': index == 29 ? 25 : 20,
              if (index >= 28) ...{
                'projectedLeftovers': index == 28 ? 2 : 3,
                'productionSource': 'RECENT_PRODUCTION',
              },
            },
        ];
        category['previousWeek']['daily'] = [
          if (completed) {'date': '2026-12-29', 'units': 10},
        ];
      }
      return {'data': data};
    }
    if (completed) {
      data['previousStartDate'] = '2026-11-22';
      data['previousEndDate'] = '2026-11-28';
      data['recordedWindow'] = [
        for (var day = 22; day <= 28; day++)
          {'date': '2026-11-$day', 'posCompleted': day == 24 || day == 28},
      ];
      for (final category in data['categories'] as List) {
        (category['previousWeek']['daily'] as List).add({
          'date': '2026-11-28',
          'units': 20,
        });
      }
    }
    return {'data': data};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'category uses its ID across periods and explains missing forecasts',
    (tester) async {
      final api = _PreviewApi();
      await tester.pumpWidget(
        MaterialApp(home: SevenDayPreviewScreen(api: api)),
      );
      await tester.pumpAndSettle();
      final picker = find.byKey(const Key('preview-category-picker'));
      Future<void> choose(String name) async {
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(MenuItemButton, name));
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: picker, matching: find.text(name)),
          findsOneWidget,
        );
      }

      await choose('Butter Sugar Bun');
      expect(find.text('140 units'), findsWidgets);
      expect(api.requests, 1);
      await tester.tap(find.text('30 days'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: picker, matching: find.text('Butter Sugar Bun')),
        findsOneWidget,
      );
      expect(find.text('605 units'), findsWidgets);
      await choose('Red Bean Bun');
      await tester.tap(find.text('7 days'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: picker, matching: find.text('Red Bean Bun')),
        findsOneWidget,
      );
      api.omitRedInThirtyDays = true;
      await tester.tap(find.text('30 days'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: picker,
          matching: find.text('All bread categories'),
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'No forecast for Red Bean Bun in this period. Showing all bread categories.',
        ),
        findsOneWidget,
      );
      await choose('Butter Sugar Bun');
      await choose('All bread categories');
      expect(api.requests, 4);
    },
  );

  testWidgets('30-day switch shows the two-day group and refreshes after POS', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _PreviewApi();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: SevenDayPreviewScreen(api: api),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Daily demand'), findsOneWidget);
    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    expect(find.text('Weekly forecast totals'), findsOneWidget);
    expect(find.text('1,210 units'), findsWidgets);
    final page = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    final finalGroup = find.text('27 Jan 2027 – 28 Jan 2027');
    await tester.scrollUntilVisible(finalGroup, 250, scrollable: page);
    await tester.pumpAndSettle();
    expect(find.text('90 units'), findsOneWidget);
    await tester.tap(finalGroup);
    await tester.pumpAndSettle();
    expect(find.text('28 Jan 2027 · 50 units'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('No sales recorded yet'),
      250,
      scrollable: page,
    );
    expect(find.text('0 of 30 days recorded'), findsOneWidget);
    navigator.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('POS'))),
    );
    await tester.pumpAndSettle();
    api.completed = true;
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(api.requests, 3);
    expect(find.text('1 of 30 days recorded'), findsOneWidget);
    expect(find.text('20.0 → 40.3 units/day'), findsOneWidget);
    expect(find.text('+20.3 units/day'), findsOneWidget);
    expect(find.text('Predicted demand is highest on 28 Jan.'), findsOneWidget);
    final picker = find.byKey(const Key('preview-category-picker'));
    await tester.ensureVisible(picker);
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Butter Sugar Bun'));
    await tester.pumpAndSettle();
    expect(find.text('605 units'), findsWidgets);
    expect(find.text('10.0 → 20.2 units/day'), findsOneWidget);
    expect(find.text('45 units'), findsOneWidget);
    final leftoversGroup = find.text('Leftovers · 27 Jan 2027 – 28 Jan 2027');
    await tester.ensureVisible(leftoversGroup);
    await tester.pumpAndSettle();
    expect(find.text('5 units'), findsWidgets);
    await tester.tap(leftoversGroup);
    await tester.pumpAndSettle();
    expect(find.text('Based on recent production'), findsNWidgets(2));
    final details = find.text('Details');
    await tester.ensureVisible(details);
    await tester.pumpAndSettle();
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('30 Nov · POS simulation not completed'), findsOneWidget);
    expect(find.text('29 Dec · 10 units'), findsOneWidget);
  });

  testWidgets('returning to preview includes newly completed POS results', (
    tester,
  ) async {
    final api = _PreviewApi();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: SevenDayPreviewScreen(api: api),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.requests, 1);
    navigator.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('POS'))),
    );
    await tester.pumpAndSettle();
    api.completed = true;
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(api.requests, 2);
    await tester.drag(find.byType(ListView), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(find.text('2 of 7 days recorded'), findsOneWidget);
    expect(find.text('30.0 → 40.0 units/day'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 450));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview-category-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Butter Sugar Bun'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(find.text('15.0 → 20.0 units/day'), findsOneWidget);
    final pageScroll = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Details'),
      150,
      scrollable: pageScroll,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('28 Nov · 20 units'),
      150,
      scrollable: pageScroll,
    );
    expect(find.text('22 Nov · POS simulation not completed'), findsOneWidget);
  });
  testWidgets('daily leftovers keep surplus, known zero and missing distinct', (
    tester,
  ) async {
    final data = fixture();
    final categories = data['categories'] as List;
    for (var i = 0; i < categories.length; i++) {
      final days = categories[i]['days'] as List;
      days[0].addAll({
        'predictedUnitsSold': 70,
        'productionUnits': i == 0 ? 75 : 40,
        'productionSource': 'CONFIRMED_PLAN',
        'projectedLeftovers': i == 0 ? 5 : 0,
      });
      days[1].addAll({
        'productionSource': 'RECENT_PRODUCTION',
        'projectedLeftovers': 0,
      });
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SevenDayPreviewContent(data: data),
          ),
        ),
      ),
    );
    final card = find.ancestor(
      of: find.text('Projected leftovers'),
      matching: find.byType(Card),
    );
    Finder inside(String label) =>
        find.descendant(of: card, matching: find.text(label));
    expect(inside('5 units'), findsNWidgets(2)); // total and first day
    expect(inside('0 units'), findsOneWidget);
    expect(inside('No production estimate'), findsNWidgets(5));
    expect(
      inside('Partial total · Some estimates are missing'),
      findsOneWidget,
    );
    expect(inside('Confirmed plan'), findsOneWidget);
    expect(inside('Based on recent production'), findsOneWidget);
  });

  test('comparison handles zero, increases and decreases', () {
    expect(previewComparison(0, 10), '↑ 10 units');
    expect(previewComparison(0, 0), '0 units');
    expect(previewComparison(100, 80), '↓ 20.0%');
    expect(previewComparison(4000, 4435), '↑ 10.9%');
    expect(
      previewComparison(620, 4435, recordedDays: 1),
      'Daily demand up 2.2%',
    );
    expect(
      previewComparison(401, 465, recordedDays: 6),
      'Daily demand down 0.6%',
    );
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
    expect(find.text('1 of 7 days recorded'), findsOneWidget);
    expect(find.text('Daily demand up 100.0%'), findsOneWidget);
    expect(find.text('20.0 → 40.0 units/day'), findsOneWidget);
    expect(find.text('Recorded'), findsOneWidget);
    expect(find.text('Predicted'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('20 units')).dy,
      tester.getTopLeft(find.text('280 units').last).dy,
    );
    expect(find.text('Forecast insight'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview-category-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Butter Sugar Bun'));
    await tester.pumpAndSettle();
    expect(find.text('140 units'), findsWidgets);
    expect(find.text('10.0 → 20.0 units/day'), findsOneWidget);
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
