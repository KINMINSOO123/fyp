import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/core/network/api_client.dart';
import 'package:fyp/features/home/presentation/manager_overview.dart';

const _today = '2026-11-26';

class _TimedApi implements ApiClient {
  _TimedApi(this.clock);

  final DateTime Function() clock;
  final started = <String, DateTime>{};
  final finished = <String, DateTime>{};
  final responses = <String, (int, Object)>{
    '/api/predictions/2026-11-27': (100, []),
    '/api/inventory/ingredients': (60, []),
    '/api/inventory/categories': (60, []),
    '/api/inventory/batches?page=1': (60, []),
    '/api/inventory/batches?page=2': (60, []),
    '/api/inventory/batches?page=3': (60, []),
    '/api/simulations/$_today': (130, {'date': _today, 'items': []}),
    '/api/reports/today-actions': (
      90,
      {'date': _today, 'status': 'NO_COMPLETED_RESULTS', 'actions': []},
    ),
    '/api/predictions/$_today': (100, []),
    '/api/notifications?page=1&unreadOnly=true': (
      80,
      {'items': [], 'page': 1, 'total': 0},
    ),
    '/api/notifications?page=1&unreadOnly=false': (
      80,
      {'items': [], 'page': 1, 'total': 0},
    ),
    '/api/reports?period=CUSTOM': (350, []),
    '/api/reports/home-stock?date=$_today': (
      60,
      {'lowStock': 7, 'expiringBatches': 2},
    ),
    '/api/reports/home-history?date=$_today': (350, []),
  };

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (started.containsKey(path)) throw StateError('Duplicate request: $path');
    started[path] = clock();
    final (delay, response) = responses[path]!;
    await Future<void>.delayed(Duration(milliseconds: delay));
    finished[path] = clock();
    return {'data': response};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final (kind, summary) in [
    ('ALLOCATION', '6 units to allocate'),
    ('PRODUCTION', '3 categories to review'),
    ('FUTURE_ACTION', '3 items'),
  ]) {
    testWidgets('$kind has one card and three detail rows', (tester) async {
      final opened = <(String, String?)>[];
      final api = _TimedApi(tester.binding.clock.now);
      api.responses['/api/reports/today-actions'] = (
        10,
        {
          'date': _today,
          'status': 'MATCHES',
          'actions': [
            for (var i = 1; i <= 3; i++)
              {
                'kind': kind,
                'title': 'Action group',
                'evidence': 'Reason $i',
                'why': '',
                'actionLabel': 'Review',
                'details': [
                  if (kind == 'ALLOCATION')
                    {
                      'label': 'Source',
                      'value': 'Completed simulated operation',
                    },
                ],
                'breadCategoryName': 'Item $i',
                'affectedUnits': i,
              },
          ],
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ManagerOverview(
                apiClient: api,
                today: _today,
                open: (_) {},
                openPredictionForDate: (_) {},
                openTodayAction: (destination, category) async {
                  opened.add((destination, category));
                },
                onDateRollover: () async {},
                refreshToken: 0,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Action group'), findsOneWidget);
      expect(find.text(summary), findsOneWidget);
      await tester.ensureVisible(find.text(summary));
      await tester.tap(find.text(summary));
      await tester.pumpAndSettle();
      for (var i = 1; i <= 3; i++) {
        expect(find.text('Item $i'), findsOneWidget);
        expect(
          find.text(
            kind == 'ALLOCATION'
                ? '$i ${i == 1 ? 'unit' : 'units'}'
                : kind == 'PRODUCTION'
                ? '$i lost sales'
                : 'Reason $i',
          ),
          findsOneWidget,
        );
      }
      if (kind == 'ALLOCATION') {
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('6 units to allocate'),
          ),
          findsOneWidget,
        );
        expect(find.text('Simulated sales'), findsOneWidget);
        expect(find.text('Across 3 bread categories'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Item 3')).dy,
          lessThan(tester.getTopLeft(find.text('Item 1')).dy),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Manage leftovers'));
        await tester.pumpAndSettle();
        expect(opened, [('leftovers', null)]);
      }
    });
  }

  testWidgets(
    'Home publishes independently and avoids duplicate loads on rebuild',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // Replay the pre-change sequential request order with the same fake clock
      // and fixed delays. Three batch pages represent a multi-page inventory.
      final clock = tester.binding.clock.now;
      final before = _TimedApi(clock);
      final baselineStart = clock();
      final baseline = () async {
        for (final path in [
          '/api/predictions/2026-11-27',
          '/api/inventory/ingredients',
          '/api/inventory/categories',
          '/api/inventory/batches?page=1',
          '/api/inventory/batches?page=2',
          '/api/inventory/batches?page=3',
          '/api/simulations/$_today',
          '/api/reports/today-actions',
          '/api/predictions/$_today',
          '/api/notifications?page=1&unreadOnly=true',
          '/api/reports?period=CUSTOM',
        ]) {
          await before.getJson(path);
        }
      }();
      await tester.pump(const Duration(milliseconds: 1300));
      await baseline;

      final after = _TimedApi(clock);
      final datesOpened = <String>[];
      Widget render() => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ManagerOverview(
              apiClient: after,
              today: _today,
              open: (_) {},
              openPredictionForDate: datesOpened.add,
              openTodayAction: (_, _) async {},
              onDateRollover: () async {},
              refreshToken: 0,
            ),
          ),
        ),
      );
      final start = clock();
      await tester.pumpWidget(render());
      expect(after.started.length, 5);
      expect(after.started.values.toSet(), hasLength(1));
      await tester.pump(const Duration(milliseconds: 60));
      expect(
        find.text('7 ingredients low on stock', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.text('2 batches expiring soon', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Not generated yet'), findsNothing);
      expect(find.text('Loading POS status…'), findsOneWidget);
      await tester.pumpWidget(render());
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text('Not generated yet'), findsOneWidget);
      await tester.tap(find.text('Generate prediction'));
      expect(datesOpened, ['2026-11-27']);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(find.text('No production plan for today'), findsOneWidget);
      expect(find.text('No matched completed history.'), findsOneWidget);
      expect(find.text('Quick actions'), findsNothing);
      expect(
        find.text('Waiting for today\u2019s completed results'),
        findsNothing,
      );
      expect(
        after.started.keys.any((path) => path.contains('/notifications')),
        isFalse,
      );
      expect(after.started.length, 6);
      expect(after.finished.length, 6);
      expect(tester.takeException(), isNull);

      int elapsed(DateTime at, DateTime from) =>
          at.difference(from).inMilliseconds;
      final beforeCards = elapsed(
        before.finished['/api/notifications?page=1&unreadOnly=true']!,
        baselineStart,
      );
      final beforeHistory = elapsed(
        before.finished['/api/reports?period=CUSTOM']!,
        baselineStart,
      );
      final afterCards = elapsed(
        after.finished['/api/predictions/$_today']!,
        start,
      );
      final afterHistory = elapsed(
        after.finished['/api/reports/home-history?date=$_today']!,
        start,
      );
      debugPrint(
        'Fixed-delay Home benchmark: cards ${beforeCards}ms → ${afterCards}ms, '
        'history ${beforeHistory}ms → ${afterHistory}ms, '
        'requests ${before.started.length} → ${after.started.length}.',
      );
      expect(afterCards, lessThan(beforeCards));
      expect(afterHistory, lessThan(beforeHistory));
    },
  );
}
