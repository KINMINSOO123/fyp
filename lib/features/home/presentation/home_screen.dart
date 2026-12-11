import '../../notifications/presentation/notification_burst.dart';
import '../../notifications/domain/push_notification_link.dart';
import 'dart:async';
import 'dart:developer' as developer;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/bakery_widgets.dart';

import '../../auth/application/session_controller.dart';
import '../../profile/domain/user_profile.dart';
import '../../profile/presentation/profile_screen.dart';
import '../../profile/presentation/profile_avatar.dart';
import '../../prediction/presentation/prediction_screen.dart';
import '../../model_management/presentation/model_list_screen.dart';
import '../../inventory/presentation/production_planning_screen.dart';
import '../../inventory/presentation/inventory_admin_screen.dart';
import '../../inventory/presentation/stock_expiry_screen.dart';
import '../../inventory/presentation/restock_admin_screen.dart';
import '../../user_administration/presentation/user_list_screen.dart';
import '../../pos_simulation/presentation/pos_simulation_screen.dart';
import '../../pos_simulation/data/pos_simulation_service.dart';
import '../../leftovers/presentation/leftover_management_screen.dart';
import '../../leftovers/presentation/charity_partners_screen.dart';
import '../../reports/presentation/reports_screen.dart';
import '../../notifications/presentation/notifications_screen.dart';
import '../../notifications/data/push_registration_manager.dart';
import '../../administration/presentation/settings_screen.dart';
import '../../administration/presentation/audit_screen.dart';
import '../../administration/presentation/calendar_screen.dart';
import '../../administration/presentation/ai_suggestions_screen.dart';
import 'manager_overview.dart';
import 'manager_more_screen.dart';
import 'admin_overview.dart';
import 'role_navigation_controller.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    required this.profile,
    required this.sessionController,
    super.key,
  });

  final UserProfile profile;
  final SessionController sessionController;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  RealtimeChannel? _notificationChannel;
  late final _notificationBurst = NotificationBurst(_showNotificationBanner);
  StreamSubscription<RemoteMessage>? _foregroundPush;
  StreamSubscription<RemoteMessage>? _openedPush;
  final _openedNotificationIds = <String>{};
  final _shownForegroundPushIds = <String>{};
  static const _notificationBridge = MethodChannel(
    'smart_bakery/donation_notifications',
  );
  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _signedIn =>
      mounted && widget.sessionController.status == SessionStatus.authenticated;

  void _openPush(RemoteMessage message) => _openPushData(message.data);

  void _openPushData(Map<String, dynamic> data) {
    final id = pushNotificationId(data, widget.profile.userId);
    if (!_signedIn || id == null || !_openedNotificationIds.add(id)) return;
    _notificationBurst.suppress(id);
    unawaited(_openNotifications(notificationId: id));
  }

  Future<void> _openLocalNotification() async {
    try {
      final data = await _notificationBridge.invokeMapMethod<String, dynamic>(
        'takeOpened',
      );
      if (data != null) _openPushData(data);
    } catch (_) {
      // The existing inbox remains accessible.
    }
  }

  Future<void> _showForegroundPush(RemoteMessage message, String id) async {
    final notification = message.notification;
    if (!_android || notification == null || !_shownForegroundPushIds.add(id)) {
      return;
    }
    try {
      await _notificationBridge.invokeMethod<void>('show', {
        'notificationId': id,
        'recipientUserId': widget.profile.userId,
        'notificationType': message.data['notificationType'],
        'title': notification.title,
        'body': notification.body,
      });
    } catch (_) {
      // Realtime and the foreground banner still work.
    }
  }

  Future<void> _openInitialPush() async {
    try {
      final message = await FirebaseMessaging.instance.getInitialMessage();
      if (message != null) _openPush(message);
    } catch (_) {
      // The authenticated inbox is still available.
    }
  }

  bool _notificationBannerOpen = false;

  void _showNotificationBanner(List<Map<String, dynamic>> records) {
    if (_notificationBannerOpen ||
        !mounted ||
        widget.sessionController.status != SessionStatus.authenticated) {
      return;
    }
    final accessible = MediaQuery.accessibleNavigationOf(context);
    _notificationBannerOpen = true;
    ScaffoldMessenger.of(context)
        .showSnackBar(
          SnackBar(
            content: Text(
              records.length == 1
                  ? 'New notification'
                  : '${records.length} new notifications',
            ),
            duration: const Duration(seconds: 2),
            persist: accessible,
            showCloseIcon: accessible,
            action: SnackBarAction(
              label: 'View',
              onPressed: () {
                if (!mounted ||
                    widget.sessionController.status !=
                        SessionStatus.authenticated) {
                  return;
                }
                _openNotifications(
                  notificationId: records.singleOrNull?['id'] as String?,
                );
              },
            ),
          ),
        )
        .closed
        .then((_) => _notificationBannerOpen = false);
  }

  final PosSimulationService _dateService = PosSimulationService();
  String? _bakeryToday;
  bool _dateLoading = true;
  bool _dateError = false;
  int _overviewRefresh = 0;
  int _dateLoadVersion = 0;
  int _navigationVersion = 0;
  Route<void>? _primaryTabRoute;
  bool _managerRefreshPending = false;
  Future<void>? _dateRequest;

  Future<void> _loadBakeryDate() => _dateRequest ??= _fetchBakeryDate()
      .whenComplete(() => _dateRequest = null);

  Future<void> _fetchBakeryDate() async {
    final version = ++_dateLoadVersion;
    final watch = Stopwatch()..start();
    var outcome = 'ok';
    if (mounted) {
      setState(() {
        _dateLoading = true;
        _dateError = false;
      });
    }
    try {
      final date = await _dateService.getBakeryToday();
      formatBakeryDate(date);
      if (mounted && version == _dateLoadVersion) {
        setState(() {
          _bakeryToday = date;
          _overviewRefresh++;
        });
      }
    } catch (_) {
      outcome = 'failed';
      if (mounted && version == _dateLoadVersion) {
        setState(() => _dateError = true);
      }
    } finally {
      if (!kReleaseMode && widget.profile.role == UserRole.bakeryManager) {
        developer.log(
          'bakery date: ${watch.elapsedMilliseconds} ms ($outcome)',
          name: 'bakery.manager_home',
        );
      }
      if (mounted && version == _dateLoadVersion) {
        setState(() => _dateLoading = false);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _signedIn) {
      _loadBakeryDate();
      unawaited(PushRegistrationManager.instance.start(widget.profile.userId));
    }
  }

  Future<void> _pushPage(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _openPage(Widget page) async {
    final version = _navigationVersion;
    final current =
        RoleNavigationController.instance.state.value?.selectedIndex ?? 0;
    final target = _navigationIndex(page);
    RoleNavigationController.instance.select(target);
    await _pushPage(page);
    if (!mounted) return;
    if (version == _navigationVersion) {
      RoleNavigationController.instance.select(current);
    }
    _managerPageClosed(page);
  }

  int _navigationIndex(Widget page) {
    if (widget.profile.role == UserRole.bakeryManager) {
      if (page is PredictionScreen) return 1;
      if (page is ProductionPlanningScreen) return 2;
      if (page is PosSimulationScreen) return 3;
      return page is HomeScreen ? 0 : 4;
    }
    if (page is InventoryAdminScreen) return 1;
    if (page is ModelListScreen) return 2;
    if (page is ReportsScreen) return 3;
    if (page is SettingsScreen ||
        page is CalendarScreen ||
        page is AuditScreen ||
        page is UserListScreen ||
        page is AiSuggestionsScreen ||
        page is CharityPartnersScreen ||
        page is RestockAdminScreen ||
        page is NotificationsScreen ||
        page is ProfileScreen ||
        page is PredictionScreen ||
        page is PosSimulationScreen ||
        page is LeftoverManagementScreen) {
      return 4;
    }
    return 0;
  }

  Future<void> _openRolePage(Widget page, int index) async {
    final version = _navigationVersion;
    RoleNavigationController.instance.select(index);
    final route = MaterialPageRoute<void>(builder: (_) => page);
    _primaryTabRoute = route;
    await Navigator.of(context).push(route);
    if (identical(_primaryTabRoute, route)) _primaryTabRoute = null;
    if (!mounted) return;
    if (version == _navigationVersion) {
      RoleNavigationController.instance.select(0);
    }
    _managerPageClosed(page);
  }

  void _managerPageClosed(Widget page) {
    if (widget.profile.role != UserRole.bakeryManager) return;
    if (page is PredictionScreen ||
        page is ProductionPlanningScreen ||
        page is PosSimulationScreen ||
        page is InventoryAdminScreen ||
        page is LeftoverManagementScreen ||
        page is NotificationsScreen) {
      _managerRefreshPending = true;
    }
    _refreshManagerHomeIfVisible();
  }

  void _refreshManagerHomeIfVisible() {
    if (_managerRefreshPending &&
        RoleNavigationController.instance.state.value?.selectedIndex == 0) {
      setState(() {
        _managerRefreshPending = false;
        _overviewRefresh++;
      });
    }
  }

  Future<void> _signOut() => widget.sessionController.signOut();

  void _openNavigation(int index) {
    if (RoleNavigationController.instance.state.value?.selectedIndex == index &&
        (ModalRoute.of(context)?.isCurrent == true ||
            _primaryTabRoute?.isCurrent == true)) {
      return;
    }
    final version = ++_navigationVersion;
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route.isFirst);
    RoleNavigationController.instance.select(index);
    if (index == 0) {
      _refreshManagerHomeIfVisible();
      return;
    }
    final manager = widget.profile.role == UserRole.bakeryManager;
    final page = manager
        ? switch (index) {
            1 => const PredictionScreen(role: UserRole.bakeryManager),
            2 => const ProductionPlanningScreen(),
            3 => const PosSimulationScreen(role: UserRole.bakeryManager),
            _ => ManagerMoreScreen(
              userId: widget.profile.userId,
              sessionController: widget.sessionController,
              onSummaryChanged: () => _managerRefreshPending = true,
            ),
          }
        : switch (index) {
            1 => const InventoryAdminScreen(role: UserRole.systemAdministrator),
            2 => const ModelListScreen(),
            3 => ReportsScreen(
              showPredictionAccuracy: false,
              openBakeryOperations: _openBakeryOperations,
            ),
            _ => const SettingsScreen(),
          };
    Future<void>.delayed(Duration.zero, () {
      if (mounted && version == _navigationVersion) {
        return _openRolePage(page, index);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadBakeryDate();
    PushRegistrationManager.instance.start(widget.profile.userId);
    if (PushRegistrationManager.instance.available) {
      _foregroundPush = FirebaseMessaging.onMessage.listen((message) {
        final id = pushNotificationId(message.data, widget.profile.userId);
        if (_signedIn && id != null) {
          _notificationBurst.add({'id': id});
          unawaited(_showForegroundPush(message, id));
        }
      });
      _openedPush = FirebaseMessaging.onMessageOpenedApp.listen(_openPush);
      if (_android) {
        _notificationBridge.setMethodCallHandler((call) async {
          if (call.method == 'notificationOpened') {
            await _openLocalNotification();
          }
        });
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_signedIn) {
          unawaited(_openInitialPush());
          if (_android) unawaited(_openLocalNotification());
        }
      });
    }
    _notificationChannel = Supabase.instance.client
        .channel('home-notifications:${widget.profile.userId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_user_id',
            value: widget.profile.userId,
          ),
          callback: (event) => _notificationBurst.add(event.newRecord),
        )
        .subscribe();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.sessionController.status != SessionStatus.authenticated) {
        return;
      }
      RoleNavigationController.instance.configure(
        destinations: widget.profile.role == UserRole.bakeryManager
            ? _managerDestinations
            : _adminDestinations,
        onSelected: _openNavigation,
      );
    });
  }

  Future<void> _openNotifications({String? notificationId}) => _openPage(
    NotificationsScreen(
      userId: widget.profile.userId,
      initialNotificationId: notificationId,
      manager: widget.profile.role == UserRole.bakeryManager,
    ),
  );

  Future<void> _openManagerDestination(String destination) async {
    switch (destination) {
      case 'prediction':
        await _openPage(const PredictionScreen(role: UserRole.bakeryManager));
      case 'plan':
        await _openPage(const ProductionPlanningScreen());
      case 'today-plan':
        await _openPage(ProductionPlanningScreen(initialDate: _bakeryToday));
      case 'pos':
        await _openPage(
          const PosSimulationScreen(role: UserRole.bakeryManager),
        );
      case 'inventory':
        await _openPage(
          const InventoryAdminScreen(role: UserRole.bakeryManager),
        );
      case 'low-stock':
        await _openPage(
          const InventoryAdminScreen(
            role: UserRole.bakeryManager,
            initialTab: 1,
            initialLowStockOnly: true,
          ),
        );
      case 'expiring-batches':
        await _openPage(const StockExpiryScreen(expiringSoon: true));
      case 'leftovers':
        await _openPage(
          const LeftoverManagementScreen(role: UserRole.bakeryManager),
        );
      case 'notifications':
        await _openNotifications();
      case 'reports':
        await _openPage(const ReportsScreen());
    }
  }

  Future<void> _openManagerPredictionForDate(String targetDate) async {
    await _openPage(
      PredictionScreen(role: UserRole.bakeryManager, initialDate: targetDate),
    );
  }

  Future<void> _openManagerTodayAction(
    String destination,
    String? categoryName,
  ) async {
    final today = _bakeryToday;
    if (today == null) return;
    final tomorrow = DateTime.parse(
      today,
    ).add(const Duration(days: 1)).toIso8601String().substring(0, 10);
    final page = switch (destination) {
      'inventory' => const InventoryAdminScreen(
        role: UserRole.bakeryManager,
        initialTab: 1,
      ),
      'leftovers' => LeftoverManagementScreen(
        role: UserRole.bakeryManager,
        initialDate: today,
        initialCategoryName: categoryName,
      ),
      'plan' => ProductionPlanningScreen(
        initialDate: tomorrow,
        initialCategoryName: categoryName,
      ),
      _ => PredictionScreen(
        role: UserRole.bakeryManager,
        initialDate: tomorrow,
      ),
    };
    await _openPage(page);
  }

  Future<void> _openBakeryOperations() => _pushPage(
    Scaffold(
      appBar: AppBar(title: const Text('Bakery operations')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final (title, page) in <(String, Widget)>[
            (
              'Demand Prediction',
              const PredictionScreen(role: UserRole.systemAdministrator),
            ),
            (
              'POS Simulation',
              const PosSimulationScreen(role: UserRole.systemAdministrator),
            ),
            (
              'Leftovers and Donations',
              const LeftoverManagementScreen(
                role: UserRole.systemAdministrator,
              ),
            ),
          ])
            ListTile(
              title: Text(title),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pushPage(page),
            ),
        ],
      ),
    ),
  );

  Future<void> _openAdminDestination(String destination) async {
    final page = switch (destination) {
      'catalogue' => const InventoryAdminScreen(),
      'ingredients' => const InventoryAdminScreen(initialTab: 1),
      'users' => const UserListScreen(),
      'models' => const ModelListScreen(),
      _ => const SettingsScreen(),
    };
    await _openPage(page);
    if (mounted) setState(() => _overviewRefresh++);
  }

  Future<void> _openAdminPage(Widget page) async {
    await _openPage(page);
    if (mounted) setState(() => _overviewRefresh++);
  }

  @override
  void dispose() {
    _notificationBurst.dispose();
    if (_android && _openedPush != null) {
      _notificationBridge.setMethodCallHandler(null);
    }
    unawaited(_foregroundPush?.cancel());
    unawaited(_openedPush?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    _dateService.close();
    final channel = _notificationChannel;
    if (channel != null) Supabase.instance.client.removeChannel(channel);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final sessionController = widget.sessionController;
    final roleLabel = switch (profile.role) {
      UserRole.bakeryManager => 'Bakery Manager',
      UserRole.systemAdministrator => 'System Administrator',
    };

    final isSigningOut = sessionController.status == SessionStatus.signingOut;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Icon(Icons.bakery_dining, size: 22),
            const SizedBox(width: 9),
            Text(
              profile.role == UserRole.bakeryManager
                  ? 'Smart Bakery'
                  : 'Smart Bakery Admin',
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Notifications',
            onPressed: _openNotifications,
            icon: const Icon(Icons.notifications_outlined),
          ),
          IconButton(
            tooltip: 'Profile',
            onPressed: () =>
                _openPage(ProfileScreen(sessionController: sessionController)),
            icon: ProfileAvatar(
              name: profile.fullName,
              photoUrl: profile.photoUrl,
              radius: 15,
            ),
          ),
          IconButton(
            tooltip: 'Log out',
            onPressed: isSigningOut ? null : _signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadBakeryDate,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              if (_dateLoading && _bakeryToday == null)
                const Text('Loading bakery date...')
              else if (_bakeryToday == null)
                TextButton.icon(
                  onPressed: _loadBakeryDate,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Bakery date unavailable - Retry'),
                ),
              if (_dateError && _bakeryToday != null)
                TextButton(
                  onPressed: _loadBakeryDate,
                  child: const Text('Could not refresh bakery date - Retry'),
                ),
              const SizedBox(height: 8),
              Text(
                'Welcome, ${profile.fullName}',
                style: profile.role == UserRole.systemAdministrator
                    ? Theme.of(context).textTheme.titleLarge
                    : Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              Text(
                _bakeryToday != null
                    ? '$roleLabel | ${formatBakeryDate(_bakeryToday!)}'
                    : roleLabel,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (profile.role == UserRole.bakeryManager &&
                  _bakeryToday != null)
                ManagerOverview(
                  today: _bakeryToday!,
                  open: _openManagerDestination,
                  openPredictionForDate: _openManagerPredictionForDate,
                  openTodayAction: _openManagerTodayAction,
                  onDateRollover: _loadBakeryDate,
                  refreshToken: _overviewRefresh,
                ),
              if (profile.role == UserRole.systemAdministrator) ...[
                AdminOverview(
                  open: _openAdminDestination,
                  reviewModels: (ids) =>
                      _openAdminPage(ModelListScreen(reviewCategoryIds: ids)),
                  refreshToken: _overviewRefresh,
                ),
                const BakerySectionHeader('Quick actions'),
                BakeryActionCard(
                  icon: Icons.people_outline,
                  title: 'Users and Roles',
                  onTap: () => _openAdminPage(const UserListScreen()),
                ),
                BakeryActionCard(
                  icon: Icons.auto_awesome_outlined,
                  title: 'AI Bread Suggestions',
                  onTap: () => _openAdminPage(const AiSuggestionsScreen()),
                ),
              ],
              const SizedBox(height: 12),
              if (isSigningOut) ...[
                const SizedBox(height: 24),
                const Center(child: CircularProgressIndicator()),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

const _managerDestinations = [
  NavigationDestination(
    icon: Icon(Icons.home_outlined),
    selectedIcon: Icon(Icons.home),
    label: 'Home',
  ),
  NavigationDestination(
    icon: Icon(Icons.auto_graph_outlined),
    selectedIcon: Icon(Icons.auto_graph),
    label: 'Prediction',
  ),
  NavigationDestination(icon: Icon(Icons.event_note_outlined), label: 'Plan'),
  NavigationDestination(icon: Icon(Icons.play_circle_outline), label: 'POS'),
  NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
];
const _adminDestinations = [
  NavigationDestination(
    icon: Icon(Icons.home_outlined),
    selectedIcon: Icon(Icons.home),
    label: 'Home',
  ),
  NavigationDestination(
    icon: Icon(Icons.inventory_2_outlined),
    label: 'Inventory',
  ),
  NavigationDestination(
    icon: Icon(Icons.model_training_outlined),
    label: 'Models',
  ),
  NavigationDestination(icon: Icon(Icons.bar_chart_outlined), label: 'Reports'),
  NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
];

String formatBakeryDate(String isoDate) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(isoDate)) {
    throw const FormatException('Invalid bakery date.');
  }
  final date = DateTime.parse(isoDate);
  if (date.toIso8601String().substring(0, 10) != isoDate) {
    throw const FormatException('Invalid bakery date.');
  }
  const weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${weekdays[date.weekday - 1]}, ${date.day} '
      '${months[date.month - 1]} ${date.year}';
}
