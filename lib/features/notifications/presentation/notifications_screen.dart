import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/network/api_exception.dart';
import '../../pos_simulation/data/pos_simulation_service.dart';
import '../data/notification_service.dart';
import '../data/push_registration_manager.dart';
import '../domain/notification_models.dart';
import '../domain/notification_group.dart';
import '../../pos_simulation/presentation/pos_simulation_screen.dart';
import '../../leftovers/presentation/leftover_management_screen.dart';
import '../../profile/domain/user_profile.dart';
import '../../inventory/presentation/restock_admin_screen.dart';
import '../../inventory/presentation/stock_expiry_screen.dart';
import '../../inventory/data/inventory_admin_service.dart';

abstract interface class NotificationInboxGateway {
  Future<NotificationPage> list({int page = 1, bool unreadOnly = false});
  Future<void> markRead(String notificationId);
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
  void close() => _service.close();
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    required this.userId,
    this.gateway,
    this.bakeryTodayLoader,
    this.subscribeRealtime = true,
    this.initialNotification,
    this.initialNotificationId,
    this.initialGroup,
    this.manager = false,
    this.stockExpiryGateway,
    super.key,
  });
  final String userId;
  final NotificationInboxGateway? gateway;
  final Future<String> Function()? bakeryTodayLoader;
  final bool subscribeRealtime;
  final BakeryNotification? initialNotification;
  final String? initialNotificationId;
  final NotificationGroup? initialGroup;
  final bool manager;
  final StockExpiryGateway? stockExpiryGateway;
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late final NotificationInboxGateway _service;
  PosSimulationService? _dateService;
  RealtimeChannel? _channel;
  List<NotificationGroup>? _groups;
  String? _bakeryToday;
  bool _loading = true;
  bool _unreadOnly = false;
  int _loadVersion = 0;
  final Set<String> _markingIds = {};
  String? _error;

  UserRole get _role =>
      widget.manager ? UserRole.bakeryManager : UserRole.systemAdministrator;

  @override
  void initState() {
    super.initState();
    _service = widget.gateway ?? _NotificationApi();
    if (widget.bakeryTodayLoader == null) {
      _dateService = PosSimulationService();
    }
    final initialLoad = _load();
    final initial = widget.initialNotification;
    final initialGroup = widget.initialGroup;
    final initialId = widget.initialNotificationId ?? initial?.id;
    if (initialId != null || initialGroup != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final NotificationGroup? group;
        if (initialGroup != null) {
          group = initialGroup;
        } else {
          await initialLoad;
          if (!mounted) return;
          group =
              _groups
                  ?.where((group) => group.contains(initialId!))
                  .firstOrNull ??
              (initial == null ? null : NotificationGroup([initial]));
        }
        if (group != null) {
          await _openGroup(group);
        } else if (_groups != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('This alert is no longer available.')),
          );
        }
      });
    }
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
            if (mounted) _load();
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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await loadNotificationEntries(
        (page) => _service.list(page: page),
      );
      final groups = groupNotifications(entries);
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
          _groups = groups;
          _bakeryToday = bakeryToday;
        });
      }
    } catch (error) {
      if (mounted && version == _loadVersion) {
        setState(() {
          _error = _message(error);
          if (error is ApiException &&
              (error.statusCode == 401 || error.statusCode == 403)) {
            _groups = null;
          }
        });
      }
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _readGroup(NotificationGroup group) async {
    final pending = group.unread
        .where((item) => _markingIds.add(item.id))
        .toList();
    if (pending.isEmpty) return;
    try {
      await Future.wait(pending.map((item) => _service.markRead(item.id)));
      if (mounted) await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      _markingIds.removeAll(pending.map((item) => item.id));
    }
  }

  Future<void> _openGroup(NotificationGroup group) async {
    _readGroup(group);
    final showSales = group.salesDate != null;
    final open = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.75,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  children: [
                    Text(
                      group.title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (showSales)
                      Text(
                        'Sales date · ${notificationDateLabel(group.salesDate!)}',
                      ),
                    if (group.inventorySubtitle case final label?) Text(label),
                    for (final item in group.entries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(group.detail(item)),
                        subtitle: Text(
                          [
                            if (group.isInventoryAlert)
                              group.inventoryDetail(item),
                            _timestamp(item.createdAt),
                          ].where((line) => line.isNotEmpty).join('\n'),
                        ),
                        trailing: item.donation?['date'] is String
                            ? TextButton(
                                onPressed: () {
                                  Navigator.pop(sheetContext, false);
                                  _openDonationHistory(
                                    item.donation!['date'] as String,
                                  );
                                },
                                child: const Text('View donation'),
                              )
                            : null,
                      ),
                    if (group.latest.isRestockRequest)
                      _restockLink(sheetContext),
                    if (group.isInventoryAlert)
                      FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, true),
                        child: const Text('View stock & expiry'),
                      ),
                    if (showSales)
                      FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, true),
                        child: const Text('View sales results'),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('Close'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (open != true || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => group.isInventoryAlert
            ? StockExpiryScreen(
                role: _role,
                gateway: widget.stockExpiryGateway,
                expiringSoon: group.latest.notificationType == 'EXPIRING_BATCH',
              )
            : PosSimulationScreen(role: _role, initialDate: group.salesDate),
      ),
    );
  }

  Widget _restockLink(BuildContext sheetContext) => TextButton(
    onPressed: () {
      Navigator.pop(sheetContext);
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RestockAdminScreen(role: _role),
        ),
      );
    },
    child: const Text('View restock requests'),
  );

  Future<void> _openDonationHistory(String date) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => LeftoverManagementScreen(
        role: _role,
        initialDate: date,
        initialHistory: true,
      ),
    ),
  );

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

  @override
  Widget build(BuildContext context) {
    final all = _groups;
    final unreadCount = all?.where((group) => group.unread.isNotEmpty).length;
    final groups = (all ?? const <NotificationGroup>[]).where(
      (group) => !_unreadOnly || group.unread.isNotEmpty,
    );
    final rows = <Widget>[];
    String? previousHeading;
    for (final group in groups) {
      final item = group.latest;
      final heading = _group(item);
      if (heading != previousHeading) {
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 14, 2, 7),
            child: Text(heading, style: Theme.of(context).textTheme.titleSmall),
          ),
        );
        previousHeading = heading;
      }
      final unread = group.unread.isNotEmpty;
      rows.add(
        Card(
          child: ListTile(
            leading: Icon(_icon(item.notificationType)),
            title: Row(
              children: [
                if (unread) ...[
                  Icon(
                    Icons.circle,
                    size: 7,
                    color: Theme.of(context).colorScheme.primary,
                    semanticLabel: 'Unread',
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    group.title,
                    style: TextStyle(
                      fontWeight: unread ? FontWeight.bold : null,
                    ),
                  ),
                ),
              ],
            ),
            subtitle: Text(_timestamp(item.createdAt)),
            trailing: unread
                ? PopupMenuButton<String>(
                    tooltip: 'Unread notification actions',
                    onSelected: (_) => _readGroup(group),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'read', child: Text('Mark as read')),
                    ],
                  )
                : null,
            onTap: () => _openGroup(group),
          ),
        ),
      );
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
                    onSelected: (_) => setState(() => _unreadOnly = false),
                  ),
                  ChoiceChip(
                    label: const Text('Unread'),
                    selected: _unreadOnly,
                    onSelected: (_) => setState(() => _unreadOnly = true),
                  ),
                  Text(
                    unreadCount == null
                        ? 'Unread count unavailable'
                        : '$unreadCount unread',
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
              if (all != null && groups.isEmpty && !_loading && _error == null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _unreadOnly
                        ? 'No unread notifications.'
                        : 'Your inbox is empty.',
                    textAlign: TextAlign.center,
                  ),
                ),
              if (_bakeryToday == null && groups.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Bakery date unavailable; date groups cannot be verified.',
                  ),
                ),
              ...rows,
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
    extends State<NotificationPreferencesScreen>
    with WidgetsBindingObserver {
  final _service = NotificationService();
  List<NotificationPreference>? _preferences;
  String? _error;
  bool _saving = false;
  bool _waitingForSettings = false;
  PushRegistrationStatus? _pushStatus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.close();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final value = await _service.preferences();
      if (mounted) setState(() => _preferences = value);
      if (mounted && value.any((preference) => preference.pushEnabled)) {
        await _syncPush(value);
      }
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waitingForSettings) {
      _waitingForSettings = false;
      if (_preferences case final preferences?) _syncPush(preferences);
    }
  }

  Future<void> _syncPush(
    List<NotificationPreference> preferences, {
    bool requestPermission = false,
  }) async {
    PushRegistrationStatus status;
    try {
      status = await PushRegistrationManager.instance.updatePreferences(
        preferences,
        requestPermission: requestPermission,
      );
    } catch (_) {
      status = PushRegistrationStatus.unavailable;
    }
    if (mounted) setState(() => _pushStatus = status);
  }

  Future<void> _openNotificationSettings() async {
    _waitingForSettings = true;
    try {
      await const MethodChannel(
        'smart_bakery/donation_notifications',
      ).invokeMethod<void>('openNotificationSettings');
    } catch (_) {
      _waitingForSettings = false;
      if (mounted) {
        setState(
          () => _error =
              'Open Android Settings and allow notifications for Smart Bakery.',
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
      if (preferences != null && push != null) {
        await _syncPush(preferences, requestPermission: push);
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
          if (_pushStatus == PushRegistrationStatus.permissionRequired) ...[
            const Text(
              'Push is enabled in Smart Bakery. Allow notifications in your phone settings to receive alerts.',
            ),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              TextButton(
                onPressed: _openNotificationSettings,
                child: const Text('Open Android notification settings'),
              ),
          ],
          if (_pushStatus == PushRegistrationStatus.unavailable &&
              (_preferences?.any((preference) => preference.pushEnabled) ??
                  false)) ...[
            const Text(
              'Push preferences are saved. This device could not register for alerts.',
            ),
            TextButton(
              onPressed: _saving
                  ? null
                  : () => _syncPush(_preferences!, requestPermission: true),
              child: const Text('Retry push setup'),
            ),
          ],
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
