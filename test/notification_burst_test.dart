import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/notifications/domain/push_notification_link.dart';
import 'package:fyp/features/notifications/presentation/notification_burst.dart';

void main() {
  testWidgets('Realtime and foreground push share the same alert identity', (
    tester,
  ) async {
    const id = '801c0d88-3837-4c76-9751-55fb949a0d16';
    final push = {'recipientUserId': 'manager', 'notificationId': id};
    final shown = <List<Map<String, dynamic>>>[];
    final burst = NotificationBurst(shown.add);
    expect(pushNotificationId(push, 'admin'), isNull);
    burst.add({'id': pushNotificationId(push, 'manager')});
    burst.add({'id': id, 'event_key': 'stock-low'});
    await tester.pump(const Duration(seconds: 1));
    expect(shown.single.single['id'], id);
    burst.suppress('tapped-id');
    burst.add({'id': 'tapped-id'});
    await tester.pump(const Duration(seconds: 1));
    expect(shown, hasLength(1));
    burst.dispose();
  });
  testWidgets(
    'groups distinct events, ignores repeated ids and cancels on logout',
    (tester) async {
      final banners = <List<Map<String, dynamic>>>[];
      final burst = NotificationBurst(banners.add);
      for (final id in ['a', 'a', 'b', 'c']) {
        burst.add({'id': id});
      }
      await tester.pump(const Duration(seconds: 1));
      expect(banners.single.map((r) => r['id']), ['a', 'b', 'c']);
      burst.add({'id': 'a'});
      await tester.pump(const Duration(seconds: 1));
      expect(banners.length, 1);
      burst.add({'id': 'd'});
      burst.dispose();
      await tester.pump(const Duration(seconds: 1));
      expect(banners.length, 1);
    },
  );
}
