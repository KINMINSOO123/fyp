import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/administration/data/administration_service.dart';
import 'package:fyp/features/administration/presentation/audit_screen.dart';

class _AuditGateway implements AdministrationGateway {
  final queries = <Map<String, String>>[];

  @override
  Future<Map<String, dynamic>> audit(Map<String, String> filters) async {
    queries.add(filters);
    if (filters.containsKey('activityType')) return {'items': [], 'total': 0};
    return {
      'total': 51,
      'pageSize': 50,
      'items': [
        {
          'eventType': 'CHARITY_PARTNER_CREATED',
          'createdAt': '2026-11-26T14:41:00Z',
          'actorName': 'Admin',
          'itemName': 'Senior Charity',
          'outcome': 'SUCCESS',
        },
        {
          'eventType': 'LEFTOVER_AUTO_DISPOSED',
          'createdAt': '2026-11-25T16:01:00Z',
          'automated': true,
          'outcome': 'SUCCESS',
        },
        {
          'eventType': 'MODEL_CANDIDATE_ACTIVATED',
          'createdAt': '2026-11-25T15:59:00Z',
          'actorUserId': 'hidden-id',
          'outcome': 'FAILURE',
        },
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('groups midnight activity in MYT and filters by display name', (
    tester,
  ) async {
    final gateway = _AuditGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(
          gateway: gateway,
          now: () => DateTime.utc(2026, 11, 26, 15),
          loadPeople: () async => {'admin-id': 'Admin'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Today · 26 Nov'), findsOneWidget);
    expect(find.text('25 Nov'), findsOneWidget);
    expect(find.text('12:01 AM'), findsOneWidget);
    expect(find.text('10:41 PM'), findsOneWidget);
    expect(find.text('Senior Charity · by Admin'), findsOneWidget);
    expect(find.text('by System'), findsOneWidget);
    expect(find.text('by Unknown user'), findsOneWidget);
    expect(find.text('hidden-id'), findsNothing);
    expect(find.widgetWithText(Chip, 'Failed'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(gateway.queries.last['page'], '2');
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(InputDecorator, 'Activity type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Charity partners').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(InputDecorator, 'Changed by'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Admin').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply filters'));
    await tester.pumpAndSettle();
    expect(gateway.queries.last, {
      'page': '1',
      'activityType': 'charities',
      'actorUserId': 'admin-id',
    });
    expect(find.text('No activity matches these filters'), findsOneWidget);
  });
}
