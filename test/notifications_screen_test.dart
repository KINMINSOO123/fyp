import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/notifications/domain/notification_models.dart';
import 'package:fyp/features/notifications/presentation/notifications_screen.dart';

class _Inbox implements NotificationInboxGateway {
  final marked = <String>[];
  bool? lastUnreadOnly;
  int deliveryCalls = 0;
  final items = <BakeryNotification>[
    const BakeryNotification(
      id: 'earlier',
      notificationType: 'DONATION_STATUS',
      severity: 'INFO',
      title: 'Donation completed',
      message: 'A manager confirmed the donation handover.',
      isRead: true,
      createdAt: '2026-11-16T07:00:00Z',
    ),
    const BakeryNotification(
      id: '801c0d88-3837-4c76-9751-55fb949a0d16',
      notificationType: 'LOST_SALES',
      severity: 'WARNING',
      title: 'Simulated lost sales',
      message: 'Butter Sugar Bun had simulated lost sales in the saved run.',
      isRead: false,
      createdAt: '2026-11-18T07:00:00Z',
    ),
    const BakeryNotification(
      id: 'yesterday',
      notificationType: 'LOW_STOCK',
      severity: 'WARNING',
      title: 'Bread Flour stock low',
      message: 'The recorded stock is below its reorder threshold.',
      isRead: false,
      createdAt: '2026-11-17T07:00:00Z',
    ),
  ];

  @override
  Future<NotificationPage> list({int page = 1, bool unreadOnly = false}) async {
    lastUnreadOnly = unreadOnly;
    return NotificationPage(
      items: unreadOnly ? items.where((item) => !item.isRead).toList() : items,
      page: page,
      // The unread total deliberately exceeds this loaded page's item count.
      total: unreadOnly ? 12 - marked.length : 3,
    );
  }

  @override
  Future<void> markRead(String notificationId) async {
    marked.add(notificationId);
    final index = items.indexWhere((item) => item.id == notificationId);
    final old = items[index];
    items[index] = BakeryNotification(
      id: old.id,
      notificationType: old.notificationType,
      severity: old.severity,
      title: old.title,
      message: old.message,
      isRead: true,
      createdAt: old.createdAt,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> deliveries(String notificationId) async {
    deliveryCalls++;
    return [
      {'attemptNumber': 1, 'status': 'SUBMITTED'},
    ];
  }

  @override
  void close() {}
}

void main() {
  testWidgets('uses global unread count, filters and bakery date groups', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final inbox = _Inbox();
    await tester.pumpWidget(
      MaterialApp(
        home: NotificationsScreen(
          userId: 'user-1',
          gateway: inbox,
          bakeryTodayLoader: () async => '2026-11-18',
          subscribeRealtime: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('12 unread'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Earlier'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Today')).dy,
      lessThan(tester.getTopLeft(find.text('Yesterday')).dy),
    );

    await tester.tap(find.widgetWithText(ChoiceChip, 'Unread'));
    await tester.pumpAndSettle();
    expect(inbox.lastUnreadOnly, isTrue);
    expect(find.text('Donation completed'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as read'));
    await tester.pumpAndSettle();
    expect(inbox.marked, ['801c0d88-3837-4c76-9751-55fb949a0d16']);
    expect(find.text('11 unread'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens full details without marking read at larger text size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final inbox = _Inbox();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: NotificationsScreen(
            userId: 'user-1',
            gateway: inbox,
            bakeryTodayLoader: () async => '2026-11-18',
            subscribeRealtime: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simulated lost sales').first);
    await tester.pumpAndSettle();
    expect(find.text('Technical details'), findsOneWidget);
    expect(find.text('18 Nov 2026, 15:00 MYT'), findsWidgets);
    expect(inbox.marked, isEmpty);
    await tester.tap(find.text('Technical details'));
    await tester.pumpAndSettle();
    final messageLeft = tester
        .getTopLeft(
          find
              .text(
                'Butter Sugar Bun had simulated lost sales in the saved run.',
              )
              .last,
        )
        .dx;
    final labelLeft = tester.getTopLeft(find.text('Event type')).dx;
    final valueLeft = tester.getTopLeft(find.text('LOST_SALES')).dx;
    expect(labelLeft, closeTo(messageLeft, 1));
    expect(valueLeft, closeTo(messageLeft, 1));
    await tester.ensureVisible(find.text('Recorded at'));
    expect(
      tester.getTopLeft(find.text('Notification ID')).dx,
      closeTo(messageLeft, 1),
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Delivery details'));
    await tester.tap(find.text('Delivery details'));
    await tester.pumpAndSettle();
    expect(find.text('Attempt 1: SUBMITTED'), findsOneWidget);
    expect(inbox.deliveryCalls, 1);
    expect(tester.takeException(), isNull);
  });
}
