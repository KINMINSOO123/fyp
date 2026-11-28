import 'notification_models.dart';

Future<List<BakeryNotification>> loadNotificationEntries(
  Future<NotificationPage> Function(int page) fetch,
) async {
  final entries = <BakeryNotification>[];
  for (var page = 1; ; page++) {
    final result = await fetch(page);
    entries.addAll(result.items);
    if (result.items.isEmpty || page * 50 >= result.total) return entries;
  }
}

final _lostSales = RegExp(
  r'^(.+): (\d+) simulated lost sales on (\d{4}-\d{2}-\d{2})\.$',
);
final _batchExpiry = RegExp(
  r'^(.+) batch (?:expires|expired) on (\d{4}-\d{2}-\d{2})\.$',
);
const _lowStockSuffix = ' is at or below its reorder threshold.';

String notificationDateLabel(String value) {
  final date = DateTime.tryParse(value);
  if (date == null) return 'Date unavailable';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

class NotificationGroup {
  NotificationGroup(this.entries);
  final List<BakeryNotification> entries;
  BakeryNotification get latest => entries.first;
  final _aliases = <BakeryNotification>[];
  Iterable<BakeryNotification> get unread =>
      [...entries, ..._aliases].where((item) => !item.isRead);
  bool contains(String id) =>
      [...entries, ..._aliases].any((item) => item.id == id);

  bool get isDonation =>
      latest.notificationType == 'DONATION_STATUS' &&
      latest.title.toLowerCase() == 'donation completed';
  RegExpMatch? _sale(BakeryNotification item) =>
      item.notificationType == 'LOST_SALES'
      ? _lostSales.firstMatch(item.message)
      : null;
  String? get salesDate => _sale(latest)?.group(3);
  bool get isInventoryAlert => const {
    'LOW_STOCK',
    'EXPIRING_BATCH',
    'EXPIRED_BATCH',
  }.contains(latest.notificationType);
  String? get inventorySubtitle => switch (latest.notificationType) {
    'LOW_STOCK' => 'Low stock',
    'EXPIRING_BATCH' => 'Expiring soon',
    'EXPIRED_BATCH' => 'Expired',
    _ => null,
  };

  String? inventoryName(BakeryNotification item) =>
      item.notificationType == 'LOW_STOCK'
      ? (item.message.endsWith(_lowStockSuffix)
            ? item.message.substring(
                0,
                item.message.length - _lowStockSuffix.length,
              )
            : null)
      : _batchExpiry.firstMatch(item.message)?.group(1);

  String inventoryDetail(BakeryNotification item) {
    final date = _batchExpiry.firstMatch(item.message)?.group(2);
    if (date == null) return inventorySubtitle ?? '';
    final id = item.relatedEntityId;
    return [
      if (id != null)
        'Batch #${id.substring(0, id.length < 8 ? id.length : 8)}',
      '${item.notificationType == 'EXPIRED_BATCH' ? 'Expired' : 'Expires'} ${notificationDateLabel(date)}',
    ].join(' · ');
  }

  String detail(BakeryNotification item) {
    if (isInventoryAlert) return inventoryName(item) ?? item.message;
    final sale = _sale(item);
    final donation = item.donation;
    if (donation != null) {
      final quantity = donation['quantity'];
      return [
        if (donation['breadName'] != null) donation['breadName'],
        '$quantity ${quantity == 1 ? 'unit' : 'units'}',
        if (donation['charity'] != null) donation['charity'],
      ].join(' · ');
    }
    return sale == null
        ? item.message
        : '${sale.group(1)} · ${sale.group(2)} units';
  }

  String get title {
    final count = entries.length;
    switch (latest.notificationType) {
      case 'LOW_STOCK':
        return '$count ${count == 1 ? 'ingredient' : 'ingredients'} low on stock';
      case 'EXPIRING_BATCH':
        return '$count ${count == 1 ? 'batch' : 'batches'} expiring soon';
      case 'EXPIRED_BATCH':
        return '$count expired ${count == 1 ? 'batch' : 'batches'}';
    }
    if (salesDate != null) {
      final units = entries.fold(
        0,
        (sum, item) => sum + int.parse(_sale(item)!.group(2)!),
      );
      final categories = entries
          .map((item) => _sale(item)!.group(1))
          .toSet()
          .length;
      return '$units simulated lost sales · $categories bread ${categories == 1 ? 'category' : 'categories'}';
    }
    if (isDonation && entries.length > 1) {
      return '${entries.length} donations completed';
    }
    return latest.title;
  }
}

List<NotificationGroup> groupNotifications(Iterable<BakeryNotification> items) {
  final sorted = items.toList()
    ..sort((a, b) {
      final first = DateTime.tryParse(a.createdAt);
      final second = DateTime.tryParse(b.createdAt);
      final order = (second ?? DateTime.utc(1970)).compareTo(
        first ?? DateTime.utc(1970),
      );
      return order == 0 ? b.id.compareTo(a.id) : order;
    });
  final ids = <String>{};
  final events = <String, NotificationGroup>{};
  final groups = <String, NotificationGroup>{};
  final inventoryEntities = <(String, String)>{};
  for (final item in sorted) {
    if (!ids.add(item.id)) continue;
    final single = NotificationGroup([item]);
    final event =
        item.eventKey ??
        (item.relatedEntityId == null
            ? null
            : switch (item.notificationType) {
                'LOST_SALES' => 'lost-sales:${item.relatedEntityId}',
                'DONATION_STATUS' when single.isDonation =>
                  'donation-status:${item.relatedEntityId}:COMPLETED',
                _ => null,
              });
    final existing = events[event];
    if (existing != null) {
      existing._aliases.add(item);
      continue;
    }
    final local = DateTime.tryParse(
      item.createdAt,
    )?.toUtc().add(const Duration(hours: 8));
    final key = switch (single.salesDate) {
      final date? => 'sales:$date',
      _ when single.isDonation && local != null =>
        'donations:${local.year}-${local.month}-${local.day}',
      _ when single.isInventoryAlert && local != null =>
        '${item.notificationType}:${local.year}-${local.month}-${local.day}',
      _ => item.id,
    };
    final entity = item.relatedEntityId;
    final repeatedEntity =
        single.isInventoryAlert &&
        entity != null &&
        !inventoryEntities.add((key, entity));
    final group = groups[key];
    if (group == null) {
      groups[key] = single;
    } else if (repeatedEntity) {
      group._aliases.add(item);
    } else {
      group.entries.add(item);
    }
    if (event != null) events[event] = groups[key]!;
  }
  return groups.values.toList();
}
