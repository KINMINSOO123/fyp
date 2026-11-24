import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/network/api_exception.dart';
import '../../pos_simulation/data/pos_simulation_service.dart';
import '../data/notification_service.dart';
import '../data/push_registration_manager.dart';
import '../domain/notification_models.dart';

abstract interface class NotificationInboxGateway {
  Future<NotificationPage> list({int page = 1, bool unreadOnly = false});
  Future<void> markRead(String notificationId);
  Future<List<Map<String, dynamic>>> deliveries(String notificationId);
  void close();
}

class _NotificationApi implements NotificationInboxGateway {
  final _service = NotificationService();

  @override
  Future<NotificationPage> list({int page = 1, bool unreadOnly = false}) =>
      _service.list(page: page, unreadOnly: unreadOnly);

  @override
  Future<void> markRead(String notificationId) =>
      _service.markRead(notificationId);

  @override
  Future<List<Map<String, dynamic>>> deliveries(String notificationId) =>
      _service.deliveries(notificationId);

  @override
  void close() => _service.close();
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    required this.userId,
    this.gateway,
    this.bakeryTodayLoader,
    this.subscribeRealtime = true,
    super.key,
  });
  final String userId;
  final NotificationInboxGateway? gateway;
  final Future<String> Function()? bakeryTodayLoader;
  final bool subscribeRealtime;
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late final NotificationInboxGateway _service;
  PosSimulationService? _dateService;
  RealtimeChannel? _channel;
  NotificationPage? _page;
  int? _unreadCount;
  String? _bakeryToday;
  bool _loading = true;
  bool _unreadOnly = false;
  int _pageNumber = 1;
  int _loadVersion = 0;
  final Set<String> _markingIds = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _service = widget.gateway ?? _NotificationApi();
    if (widget.bakeryTodayLoader == null) {
      _dateService = PosSimulationService();
    }
    _load();
    if (!widget.subscribeRealtime) return;
    // Realtime is a recipient-only refresh signal. All reads and mark-read
    // writes still go through the authenticated Node API.
    _channel = Supabase.instance.client
        .channel('notifications:${widget.userId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_user_id',
            value: widget.userId,
          ),
          callback: (_) {
            if (mounted) {
              _pageNumber = 1;
              _load();
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_user_id',
            value: widget.userId,
          ),
          callback: (_) {
            if (mounted) _load();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _loadVersion++;
    final channel = _channel;
    if (channel != null) {
      Supabase.instance.client.removeChannel(channel);
    }
    if (widget.gateway == null) _service.close();
    _dateService?.close();
    super.dispose();
  }

  String _message(Object error) => error is ApiException
      ? error.message
      : error is FormatException
      ? error.message
      : 'Unable to load notifications.';

  Future<void> _load() async {
    final version = ++_loadVersion;
    final requestedPage = _pageNumber;
    final unreadOnly = _unreadOnly;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _service.list(
        page: requestedPage,
        unreadOnly: unreadOnly,
      );
      int? unreadCount = unreadOnly ? page.total : null;
      if (!unreadOnly) {
        try {
          unreadCount = (await _service.list(page: 1, unreadOnly: true)).total;
        } catch (_) {
          // A failed count must not be replaced with the loaded page length.
        }
      }
      String? bakeryToday;
      try {
        bakeryToday =
            await (widget.bakeryTodayLoader?.call() ??
                _dateService!.getBakeryToday());
      } catch (_) {
        // Keep the inbox usable without guessing the bakery-local date.
      }
      if (mounted && version == _loadVersion) {
        setState(() {
          _page = page;
          _unreadCount = unreadCount;
          _bakeryToday = bakeryToday;
        });
      }
    } catch (error) {
      if (mounted && version == _loadVersion) {
        setState(() {
          _error = _message(error);
          if (error is ApiException &&
              (error.statusCode == 401 || error.statusCode == 403)) {
            _page = null;
          }
        });
      }
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _markRead(BakeryNotification item) async {
    if (item.isRead || !_markingIds.add(item.id)) return;
    setState(() {});
    try {
      await _service.markRead(item.id);
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      _markingIds.remove(item.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _showDeliveries(BakeryNotification item) async {
    try {
      final rows = await _service.deliveries(item.id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Delivery details'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: rows.isEmpty
                  ? [const Text('No push attempts recorded.')]
                  : rows
                        .map(
                          (row) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              'Attempt ${row['attemptNumber']}: ${row['status']}'
                              '${row['failureReason'] == null ? '' : '\n${row['failureReason']}'}'
                              '${row['skipReason'] == null ? '' : '\n${row['skipReason']}'}',
                            ),
                          ),
                        )
                        .toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    }
  }

  static const _months = [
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

  // This bakery currently operates in Asia/Kuala_Lumpur (MYT, UTC+08:00).
  // The backend's bakery-local today is used for group boundaries.
  DateTime? _bakeryTime(String value) =>
      DateTime.tryParse(value)?.toUtc().add(const Duration(hours: 8));

  String _two(int value) => value.toString().padLeft(2, '0');

  String _dateKey(DateTime value) =>
      '${value.year}-${_two(value.month)}-${_two(value.day)}';

  String _timestamp(String value) {
    final date = _bakeryTime(value);
    if (date == null) return 'Time unavailable';
    return '${date.day} ${_months[date.month - 1]} ${date.year}, '
        '${_two(date.hour)}:${_two(date.minute)} MYT';
  }

  String _group(BakeryNotification item) {
    final date = _bakeryTime(item.createdAt);
    final today = _bakeryToday == null
        ? null
        : DateTime.tryParse(_bakeryToday!);
    if (date == null || today == null) return 'Notifications';
    if (_dateKey(date) == _dateKey(today)) return 'Today';
    if (_dateKey(date) == _dateKey(today.subtract(const Duration(days: 1)))) {
      return 'Yesterday';
    }
    return 'Earlier';
  }

  IconData _icon(String type) => switch (type) {
    'LOW_STOCK' => Icons.inventory_2_outlined,
    'EXPIRING_BATCH' => Icons.schedule_outlined,
    'EXPIRED_BATCH' => Icons.event_busy_outlined,
    'LOW_CONFIDENCE' => Icons.insights_outlined,
    'LOST_SALES' => Icons.trending_down_outlined,
    'EXCESSIVE_LEFTOVER' => Icons.recycling_outlined,
    'DONATION_STATUS' => Icons.volunteer_activism_outlined,
    'MODEL_OPERATION_FAILURE' ||
    'EXTERNAL_SERVICE_FAILURE' ||
    'SYSTEM_FAILURE' => Icons.error_outline,
    'ADMINISTRATIVE_EVENT' => Icons.admin_panel_settings_outlined,
    _ => Icons.notifications_none,
  };

  bool _simulated(BakeryNotification item) =>
      item.title.toLowerCase().contains('simulat') ||
      item.message.toLowerCase().contains('simulat');

  Future<void> _showDetails(BakeryNotification item) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.82,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(_timestamp(item.createdAt)),
                  if (_simulated(item)) ...[
                    const SizedBox(height: 8),
                    const Chip(label: Text('Simulated event')),
                  ],
                  const SizedBox(height: 16),
                  Text(item.message),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      shape: const Border(),
                      collapsedShape: const Border(),
                      title: const Text('Technical details'),
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _detailLine('Event type', item.notificationType),
                              _detailLine('Severity', item.severity),
                              _detailLine('Notification ID', item.id),
                              _detailLine('Recorded at', item.createdAt),
                              TextButton.icon(
                                onPressed: () => _showDeliveries(item),
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  alignment: Alignment.centerLeft,
                                ),
                                icon: const Icon(Icons.local_shipping_outlined),
                                label: const Text('Delivery details'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _detailLine(String label, String value) => SizedBox(
    width: double.infinity,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
          SelectableText(value),
        ],
      ),
    ),
  );

  Widget _notificationCard(BakeryNotification item) => Card(
    color: Colors.white,
    margin: const EdgeInsets.only(bottom: 8),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _showDetails(item),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 10),
              child: Icon(_icon(item.notificationType), size: 23),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!item.isRead) ...[
                        Semantics(
                          label: 'Unread',
                          child: Container(
                            width: 7,
                            height: 7,
                            margin: const EdgeInsets.only(top: 7, right: 7),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                      Expanded(
                        child: Text(
                          item.title,
                          style: item.isRead
                              ? null
                              : const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _timestamp(item.createdAt),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (_simulated(item) &&
                      !item.title.toLowerCase().contains('simulat'))
                    Text(
                      'Simulated event',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                ],
              ),
            ),
            if (!item.isRead)
              _markingIds.contains(item.id)
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : PopupMenuButton<String>(
                      tooltip: 'Notification actions',
                      onSelected: (_) => _markRead(item),
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'read',
                          child: Text('Mark as read'),
                        ),
                      ],
                    ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final items = [...?page?.items]
      ..sort((a, b) {
        final aTime = DateTime.tryParse(a.createdAt)?.toUtc();
        final bTime = DateTime.tryParse(b.createdAt)?.toUtc();
        final order = (bTime ?? DateTime(0)).compareTo(aTime ?? DateTime(0));
        return order != 0 ? order : b.id.compareTo(a.id);
      });
    final rows = <Widget>[];
    String? previousGroup;
    for (final item in items) {
      final group = _group(item);
      if (group != previousGroup) {
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 14, 2, 7),
            child: Text(group, style: Theme.of(context).textTheme.titleSmall),
          ),
        );
        previousGroup = group;
      }
      rows.add(_notificationCard(item));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          IconButton(
            tooltip: 'Notification preferences',
            icon: const Icon(Icons.tune),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const NotificationPreferencesScreen(),
                ),
              );
              if (mounted) await _load();
            },
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    label: const Text('All'),
                    selected: !_unreadOnly,
                    onSelected: (_) {
                      if (_unreadOnly) {
                        setState(() {
                          _unreadOnly = false;
                          _pageNumber = 1;
                          _page = null;
                        });
                        _load();
                      }
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Unread'),
                    selected: _unreadOnly,
                    onSelected: (_) {
                      if (!_unreadOnly) {
                        setState(() {
                          _unreadOnly = true;
                          _pageNumber = 1;
                          _page = null;
                        });
                        _load();
                      }
                    },
                  ),
                  Text(
                    _unreadCount == null
                        ? 'Unread count unavailable'
                        : '$_unreadCount unread',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                      TextButton(onPressed: _load, child: const Text('Retry')),
                    ],
                  ),
                ),
              if (page != null && page.items.isEmpty && !_loading)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _unreadOnly
                        ? 'No unread notifications.'
                        : 'Your inbox is empty.',
                    textAlign: TextAlign.center,
                  ),
                ),
              if (_bakeryToday == null && page != null && items.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Bakery date unavailable; date groups cannot be verified.',
                  ),
                ),
              ...rows,
              if (page != null && page.total > 50)
                Row(
                  children: [
                    TextButton(
                      onPressed: _pageNumber > 1
                          ? () {
                              setState(() {
                                _pageNumber--;
                                _page = null;
                              });
                              _load();
                            }
                          : null,
                      child: const Text('Previous'),
                    ),
                    Expanded(
                      child: Text(
                        'Page $_pageNumber',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    TextButton(
                      onPressed: _pageNumber * 50 < page.total
                          ? () {
                              setState(() {
                                _pageNumber++;
                                _page = null;
                              });
                              _load();
                            }
                          : null,
                      child: const Text('Next'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class NotificationPreferencesScreen extends StatefulWidget {
  const NotificationPreferencesScreen({super.key});
  @override
  State<NotificationPreferencesScreen> createState() =>
      _NotificationPreferencesScreenState();
}

class _NotificationPreferencesScreenState
    extends State<NotificationPreferencesScreen> {
  final _service = NotificationService();
  List<NotificationPreference>? _preferences;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _service.close();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final value = await _service.preferences();
      if (mounted) setState(() => _preferences = value);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Unable to load preferences.',
        );
      }
    }
  }

  Future<void> _change(
    NotificationPreference old, {
    bool? inApp,
    bool? push,
  }) async {
    if (_saving) return;
    final updated = NotificationPreference(
      notificationType: old.notificationType,
      inAppEnabled: inApp ?? old.inAppEnabled,
      pushEnabled: push ?? old.pushEnabled,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _service.savePreference(updated);
      final preferences = _preferences
          ?.map(
            (item) => item.notificationType == updated.notificationType
                ? updated
                : item,
          )
          .toList();
      if (mounted && preferences != null) {
        setState(() => _preferences = preferences);
      }
      if (preferences != null) {
        await PushRegistrationManager.instance.updatePreferences(preferences);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Unable to save preference or register push.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notification Preferences')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'In-app alerts use your account. Push alerts require '
            'Firebase setup and Android notification permission.',
          ),
          if (_saving || _preferences == null) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          for (final pref in _preferences ?? <NotificationPreference>[])
            Card(
              child: Column(
                children: [
                  ListTile(
                    title: Text(pref.notificationType.replaceAll('_', ' ')),
                  ),
                  SwitchListTile(
                    title: const Text('In-app'),
                    value: pref.inAppEnabled,
                    onChanged: _saving
                        ? null
                        : (value) => _change(pref, inApp: value),
                  ),
                  SwitchListTile(
                    title: const Text('Background push'),
                    value: pref.pushEnabled,
                    onChanged: _saving
                        ? null
                        : (value) => _change(pref, push: value),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
