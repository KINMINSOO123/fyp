import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/administration/data/calendar_service.dart';
import 'package:fyp/features/administration/presentation/calendar_screen.dart';

class FakeCalendarGateway implements CalendarGateway {
  int reads = 0;
  int refreshes = 0;
  int? selectedYear;
  Completer<Map<String, dynamic>>? pendingRefresh;
  @override
  Future<Map<String, dynamic>> year(int year) async {
    reads += 1;
    selectedYear = year;
    return _data(year, ready: false);
  }

  @override
  Future<Map<String, dynamic>> refresh(int year) async {
    refreshes += 1;
    if (pendingRefresh case final pending?) return pending.future;
    return _data(year, ready: true);
  }

  Map<String, dynamic> _data(int year, {required bool ready}) => {
    'year': year,
    'stateCode': 'KUL',
    'status': ready ? 'READY' : 'NOT_SYNCED',
    'coverage': ready
        ? {
            'lastSuccessfulAt': '2026-11-12T00:00:00Z',
            'refreshAfter': '2026-11-19T00:00:00Z',
            'eventCount': 2,
          }
        : null,
    'events': ready
        ? [
            {
              'eventDate': '$year-11-13',
              'eventName': 'KL Public Holiday',
              'sourceReference': 'https://example.org/source',
            },
            {
              'eventDate': '$year-11-13',
              'eventName': 'Second holiday on the same day',
              'sourceReference': 'https://example.org/source',
            },
          ]
        : [],
  };
}

void main() {
  testWidgets('T-DP-KL-UI-01: calendar list is read-only and refreshable', (
    tester,
  ) async {
    final gateway = FakeCalendarGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: CalendarScreen(
          gateway: gateway,
          now: () => DateTime.utc(2025, 12, 31, 18),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(gateway.reads, 1);
    expect(gateway.selectedYear, 2026);
    expect(find.text('Calendar hasn’t been loaded yet'), findsOneWidget);
    expect(find.text('Record event'), findsNothing);
    await tester.tap(find.text('Refresh holidays'));
    await tester.pumpAndSettle();
    expect(gateway.refreshes, 1);
    expect(find.text('Calendar ready'), findsOneWidget);
    expect(find.text('KL Public Holiday'), findsOneWidget);
    expect(find.text('Second holiday on the same day'), findsOneWidget);
    expect(find.text('2 holidays'), findsOneWidget);
    expect(find.text('View official calendar'), findsOneWidget);
    expect(find.text('Last updated 12 Nov 2026 at 8:00 AM'), findsOneWidget);

    gateway.pendingRefresh = Completer();
    await tester.tap(find.text('Refresh holidays'));
    await tester.pump();
    expect(find.text('Updating holidays…'), findsOneWidget);
    expect(find.text('KL Public Holiday'), findsOneWidget);
    gateway.pendingRefresh!.completeError(StateError('Offline'));
    await tester.pumpAndSettle();
    expect(
      find.text('Couldn’t update holidays. Showing the last saved calendar.'),
      findsOneWidget,
    );
    expect(find.text('KL Public Holiday'), findsOneWidget);

    await tester.tap(find.text('Year: 2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2025'));
    await tester.pumpAndSettle();
    expect(gateway.selectedYear, 2025);
    expect(find.text('2025 · Kuala Lumpur'), findsOneWidget);
    expect(find.text('KL Public Holiday'), findsNothing);
  });
}
