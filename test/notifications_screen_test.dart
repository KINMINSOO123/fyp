import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/inventory/data/inventory_admin_service.dart';
import 'package:fyp/features/inventory/presentation/stock_expiry_screen.dart';
import 'package:fyp/features/profile/domain/user_profile.dart';
import 'package:fyp/features/notifications/domain/notification_models.dart';
import 'package:fyp/features/notifications/domain/notification_group.dart';
import 'package:fyp/features/notifications/presentation/notifications_screen.dart';

class _Inbox implements NotificationInboxGateway {
  final marked = <String>[];
  bool? lastUnreadOnly;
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
      total: items.length,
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
      eventKey: old.eventKey,
      relatedEntityId: old.relatedEntityId,
    );
  }

  @override
  void close() {}
}

void main() {
  testWidgets('a push tap opens the matching stored alert', (tester) async {
    final inbox = _Inbox();
    final notification = inbox.items[1];
    await tester.pumpWidget(
      MaterialApp(
        home: NotificationsScreen(
          userId: 'manager',
          manager: true,
          gateway: inbox,
          subscribeRealtime: false,
          bakeryTodayLoader: () async => '2026-11-18',
          initialNotificationId: notification.id,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text(notification.message), findsOneWidget);
    expect(inbox.marked, [notification.id]);
  });
  test('same-time handovers remain distinct and repeats share their event', () {
    BakeryNotification donation(String id, String key, {bool read = false}) =>
        BakeryNotification(
          id: id,
          notificationType: 'DONATION_STATUS',
          severity: 'INFO',
          title: 'Donation completed',
          message: 'Handover confirmed.',
          createdAt: '2026-11-26T10:48:00Z',
          isRead: read,
          eventKey: key,
        );
    final first = donation('a', 'handover-a', read: true);
    final second = donation('b', 'handover-b');
    final group = groupNotifications([
      first,
      second,
      second,
      donation('b-copy', 'handover-b'),
    ]).single;
    expect(group.title, '2 donations completed');
    expect(group.entries, hasLength(2));
    expect(
      group.unread.map((item) => item.id),
      unorderedEquals(['b', 'b-copy']),
    );
    expect(groupNotifications([first]).single.unread, isEmpty);
  });

  testWidgets(
    'manager opens one group and marks its records and duplicates read',
    (tester) async {
      BakeryNotification sale(String id, String bread, int units, String key) =>
          BakeryNotification(
            id: id,
            notificationType: 'LOST_SALES',
            severity: 'WARNING',
            title: 'Simulated lost sales',
            isRead: false,
            createdAt: '2026-11-25T09:00:00Z',
            eventKey: key,
            message: '$bread: $units simulated lost sales on 2026-11-25.',
          );
      final inbox = _Inbox();
      inbox.items
        ..clear()
        ..addAll([
          sale('a', 'Cheese Bun', 6, 'cheese'),
          sale('b', 'Chicken Floss Bun', 3, 'floss'),
          sale('duplicate', 'Cheese Bun', 6, 'cheese'),
        ]);
      await tester.pumpWidget(
        MaterialApp(
          home: NotificationsScreen(
            userId: 'manager',
            manager: true,
            gateway: inbox,
            bakeryTodayLoader: () async => '2026-11-25',
            subscribeRealtime: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 unread'), findsOneWidget);
      await tester.tap(
        find.text('9 simulated lost sales · 2 bread categories'),
      );
      await tester.pumpAndSettle();
      expect(inbox.marked, unorderedEquals(['a', 'b', 'duplicate']));
      expect(find.text('Cheese Bun · 6 units'), findsOneWidget);
      expect(find.text('Chicken Floss Bun · 3 units'), findsOneWidget);
      expect(find.text('Technical details'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('0 unread'), findsOneWidget);
    },
  );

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
    expect(find.text('2 unread'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Earlier'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Today')).dy,
      lessThan(tester.getTopLeft(find.text('Yesterday')).dy),
    );

    await tester.tap(find.widgetWithText(ChoiceChip, 'Unread'));
    await tester.pumpAndSettle();
    expect(inbox.lastUnreadOnly, isFalse);
    expect(find.text('Donation completed'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as read'));
    await tester.pumpAndSettle();
    expect(inbox.marked, ['801c0d88-3837-4c76-9751-55fb949a0d16']);
    expect(find.text('1 unread'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'admin sees two stock groups and opens read-only Stock & Expiry',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      BakeryNotification stock(
        String id,
        String entity,
        String name, {
        String? expiry,
        String? event,
      }) => BakeryNotification(
        id: id,
        notificationType: expiry == null ? 'LOW_STOCK' : 'EXPIRING_BATCH',
        severity: 'WARNING',
        title: 'Stock alert',
        message: expiry == null
            ? '$name is at or below its reorder threshold.'
            : '$name batch expires on $expiry.',
        relatedEntityId: entity,
        eventKey: event,
        isRead: false,
        createdAt: '2026-11-26T13:34:00Z',
      );
      final egg = stock(
        'egg',
        '11111111-egg',
        'Liquid Whole Egg',
        expiry: '2026-11-26',
        event: 'egg-event',
      );
      final inbox = _Inbox();
      inbox.items
        ..clear()
        ..addAll([
          egg,
          stock(
            'egg-copy',
            '11111111-egg',
            'Liquid Whole Egg',
            expiry: '2026-11-26',
            event: 'egg-event',
          ),
          stock(
            'sausage',
            '22222222-sausage',
            'Chicken Sausage',
            expiry: '2026-11-28',
          ),
          stock(
            'sausage-other',
            '33333333-sausage',
            'Chicken Sausage',
            expiry: '2026-11-28',
          ),
          stock('peanut', 'peanut-id', 'Peanut Butter'),
          stock('mango', 'mango-id', 'Mango Paste'),
        ]);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.4)),
            child: child!,
          ),
          home: NotificationsScreen(
            userId: 'admin',
            gateway: inbox,
            stockExpiryGateway: _Stock(),
            bakeryTodayLoader: () async => '2026-11-26',
            subscribeRealtime: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 unread'), findsOneWidget);
      await tester.tap(find.text('2 ingredients low on stock'));
      await tester.pumpAndSettle();
      expect(find.text('Peanut Butter'), findsOneWidget);
      expect(find.text('Mango Paste'), findsOneWidget);
      expect(find.text('Technical details'), findsNothing);
      expect(inbox.marked, unorderedEquals(['peanut', 'mango']));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('1 unread'), findsOneWidget);

      await tester.tap(find.text('3 batches expiring soon'));
      await tester.pumpAndSettle();
      expect(find.text('Chicken Sausage'), findsNWidgets(2));
      expect(find.textContaining('Batch #22222222'), findsOneWidget);
      expect(find.textContaining('Batch #33333333'), findsOneWidget);
      expect(find.textContaining('Expires 28 Nov 2026'), findsNWidgets(2));
      expect(
        inbox.marked,
        unorderedEquals([
          'peanut',
          'mango',
          'egg-copy',
          'sausage',
          'sausage-other',
          'egg',
        ]),
      );
      final sheetScroll = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('Liquid Whole Egg'),
        60,
        scrollable: sheetScroll,
      );
      final action = find.text('View stock & expiry');
      await tester.scrollUntilVisible(action, 60, scrollable: sheetScroll);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final stockScreen = tester.widget<StockExpiryScreen>(
        find.byType(StockExpiryScreen),
      );
      expect(stockScreen.role, UserRole.systemAdministrator);
      expect(stockScreen.expiringSoon, isTrue);
      expect(find.text('Restock'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('0 unread'), findsOneWidget);
      inbox.items.add(
        stock(
          'new-batch',
          '44444444-custard',
          'Custard Filling',
          expiry: '2026-11-28',
        ),
      );
      await tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pumpAndSettle();
      expect(find.text('4 batches expiring soon'), findsOneWidget);
      expect(find.text('1 unread'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _Stock implements StockExpiryGateway {
  @override
  Future<Map<String, dynamic>> stockExpiry({
    String? ingredientId,
    int page = 1,
  }) async => {'today': '2026-11-26', 'items': <Map<String, dynamic>>[]};

  @override
  Future<List<Map<String, dynamic>>> ingredientHistory(
    String ingredientId,
    int page,
  ) async => [];

  @override
  Future<List<String>> recipesUsingIngredient(String ingredientId) async => [];
}
