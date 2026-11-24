import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/bakery_theme.dart';
import '../../../core/theme/bakery_widgets.dart';

import '../../auth/application/session_controller.dart';
import '../../profile/domain/user_profile.dart';
import '../../profile/presentation/profile_screen.dart';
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
  final PosSimulationService _dateService = PosSimulationService();
  String? _bakeryToday;
  bool _dateLoading = true;
  bool _dateError = false;
  int _overviewRefresh = 0;
  int _dateLoadVersion = 0;

  Future<void> _loadBakeryDate() async {
    final version = ++_dateLoadVersion;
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
      if (mounted && version == _dateLoadVersion) {
        setState(() => _dateError = true);
      }
    } finally {
      if (mounted && version == _dateLoadVersion) {
        setState(() => _dateLoading = false);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadBakeryDate();
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    return parts.take(2).map((part) => part[0].toUpperCase()).join();
  }

  Future<void> _openPage(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _signOut() async {
    final channel = _notificationChannel;
    if (channel != null) {
      await Supabase.instance.client.removeChannel(channel);
      _notificationChannel = null;
    }
    await PushRegistrationManager.instance.stop();
    await widget.sessionController.signOut();
  }

  void _openNavigation(int index) {
    if (index == 0) return;
    final manager = widget.profile.role == UserRole.bakeryManager;
    final page = manager
        ? switch (index) {
            1 => const PredictionScreen(role: UserRole.bakeryManager),
            2 => const ProductionPlanningScreen(),
            3 => const PosSimulationScreen(role: UserRole.bakeryManager),
            _ => ManagerMoreScreen(
              userId: widget.profile.userId,
              sessionController: widget.sessionController,
            ),
          }
        : switch (index) {
            1 => const InventoryAdminScreen(role: UserRole.systemAdministrator),
            2 => const ModelListScreen(),
            3 => const ReportsScreen(),
            _ => const SettingsScreen(),
          };
    _openPage(page);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadBakeryDate();
    PushRegistrationManager.instance.start(widget.profile.userId);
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
          callback: (_) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('New notification'),
                action: SnackBarAction(
                  label: 'View',
                  onPressed: () => _openNotifications(),
                ),
              ),
            );
          },
        )
        .subscribe();
  }

  Future<void> _openNotifications() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => NotificationsScreen(userId: widget.profile.userId),
    ),
  );

  Future<void> _openManagerDestination(String destination) async {
    switch (destination) {
      case 'prediction':
        await _openPage(const PredictionScreen(role: UserRole.bakeryManager));
      case 'plan':
        await _openPage(const ProductionPlanningScreen());
      case 'pos':
        await _openPage(
          const PosSimulationScreen(role: UserRole.bakeryManager),
        );
      case 'inventory':
        await _openPage(
          const InventoryAdminScreen(role: UserRole.bakeryManager),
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
    if (mounted) setState(() => _overviewRefresh++);
  }

  Future<void> _openManagerPredictionForDate(String targetDate) async {
    await _openPage(
      PredictionScreen(role: UserRole.bakeryManager, initialDate: targetDate),
    );
    if (mounted) setState(() => _overviewRefresh++);
  }

  Future<void> _openManagerTodayAction(
      String destination, String? categoryName) async {
    final today = _bakeryToday;
    if (today == null) return;
    final tomorrow = DateTime.parse(today).add(const Duration(days: 1))
        .toIso8601String().substring(0, 10);
    final page = switch (destination) {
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
    if (mounted) await _loadBakeryDate();
  }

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
            icon: CircleAvatar(
              radius: 15,
              backgroundColor: BakeryColors.accent,
              child: Text(
                _initials(profile.fullName),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: BakeryColors.primary,
                ),
              ),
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
                style: Theme.of(context).textTheme.headlineSmall,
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
                  refreshToken: _overviewRefresh,
                ),
                const BakerySectionHeader('Quick actions'),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final actions = <(IconData, String, Widget)>[
                      (
                        Icons.bakery_dining_outlined,
                        'Bread & Recipes',
                        const InventoryAdminScreen(),
                      ),
                      (
                        Icons.inventory_2_outlined,
                        'Ingredients',
                        const InventoryAdminScreen(initialTab: 1),
                      ),
                      (
                        Icons.model_training_outlined,
                        'Model Management',
                        const ModelListScreen(),
                      ),
                      (Icons.people_outline, 'Users', const UserListScreen()),
                      (
                        Icons.auto_awesome_outlined,
                        'AI Suggestions',
                        const AiSuggestionsScreen(),
                      ),
                      (
                        Icons.settings_outlined,
                        'Bakery Settings',
                        const SettingsScreen(),
                      ),
                    ];
                    final width = (constraints.maxWidth - 8) / 2;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final action in actions)
                          SizedBox(
                            width: width,
                            child: BakeryQuickAction(
                              icon: action.$1,
                              label: action.$2,
                              onTap: () => _openAdminPage(action.$3),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
              const SizedBox(height: 12),
              ExpansionTile(
                title: const Text('All features and account'),
                leading: const Icon(Icons.apps_outlined),
                children: [
                  const BakerySectionHeader('Your account'),
                  BakeryActionCard(
                    icon: Icons.notifications_outlined,
                    title: 'Notifications',
                    subtitle: 'Review your alerts and delivery preferences.',
                    onTap: _openNotifications,
                  ),
                  const SizedBox(height: 16),
                  BakeryActionCard(
                    icon: Icons.person_outline,
                    title: 'Profile',
                    subtitle: '${profile.fullName} · $roleLabel',
                    onTap: () => _openPage(
                      ProfileScreen(sessionController: sessionController),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (profile.role == UserRole.systemAdministrator)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.manage_accounts_outlined),
                        title: const Text('Users and Roles'),
                        subtitle: const Text(
                          'Manage user accounts, assigned roles and account status.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const UserListScreen(),
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 16),
                  if (profile.role == UserRole.systemAdministrator) ...[
                    const BakerySectionHeader('Administration'),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.settings_outlined),
                        title: const Text('Bakery and Prediction Settings'),
                        subtitle: const Text(
                          'Edit validated bakery details and prediction factors.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SettingsScreen(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.event_outlined),
                        title: const Text('KL Public Holidays'),
                        subtitle: const Text(
                          'View KL holidays and refresh published calendar data.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const CalendarScreen(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    BakeryActionCard(
                      icon: Icons.auto_awesome_outlined,
                      title: 'AI Bread Suggestions',
                      subtitle: 'Review draft bread categories and recipes.',
                      onTap: () => _openPage(const AiSuggestionsScreen()),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.history_outlined),
                        title: const Text('Audit History'),
                        subtitle: const Text(
                          'Review recorded user and system actions.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const AuditScreen(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.inventory_outlined),
                        title: const Text('Inventory Administration'),
                        subtitle: const Text(
                          'Manage catalogue and ingredients; view batches.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const InventoryAdminScreen(),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.local_shipping_outlined),
                        title: const Text('Restock Requests'),
                        subtitle: const Text(
                          'View historical manager restock requests.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const RestockAdminScreen(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.model_training),
                        title: const Text('Model Management'),
                        subtitle: const Text(
                          'Train, evaluate and manage model versions.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const ModelListScreen(),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  const BakerySectionHeader('Bakery operations'),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.auto_graph),
                      title: const Text('Demand Prediction'),
                      subtitle: Text(
                        profile.role == UserRole.bakeryManager
                            ? 'Generate and review next-day predictions.'
                            : 'Review saved next-day predictions.',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                PredictionScreen(role: profile.role),
                          ),
                        );
                      },
                    ),
                  ),
                  if (profile.role == UserRole.bakeryManager) ...[
                    const SizedBox(height: 16),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.inventory_2_outlined),
                        title: const Text('Production Planning'),
                        subtitle: const Text(
                          'Review shared stock and confirm next-day production.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const ProductionPlanningScreen(),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.point_of_sale_outlined),
                      title: const Text('POS Simulation'),
                      subtitle: Text(
                        profile.role == UserRole.bakeryManager
                            ? 'Run confirmed production and review simulated sales.'
                            : 'Review completed simulated sales.',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                PosSimulationScreen(role: profile.role),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.volunteer_activism_outlined),
                      title: const Text('Leftovers and Donations'),
                      subtitle: Text(
                        profile.role == UserRole.bakeryManager
                            ? 'Allocate simulated leftovers and update donation progress.'
                            : 'Review completed leftover allocations.',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                LeftoverManagementScreen(role: profile.role),
                          ),
                        );
                      },
                    ),
                  ),
                  if (profile.role == UserRole.systemAdministrator) ...[
                    const SizedBox(height: 16),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.handshake_outlined),
                        title: const Text('Charity Partners'),
                        subtitle: const Text(
                          'Add, update and deactivate donation partners.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const CharityPartnersScreen(),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.assessment_outlined),
                      title: const Text('Dashboard and Reports'),
                      subtitle: const Text(
                        'Review simulated results and save filtered CSV or PDF reports.',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ReportsScreen(),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              if (isSigningOut) ...[
                const SizedBox(height: 24),
                const Center(child: CircularProgressIndicator()),
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: 0,
        onDestinationSelected: _openNavigation,
        destinations: profile.role == UserRole.bakeryManager
            ? const [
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
                NavigationDestination(
                  icon: Icon(Icons.event_note_outlined),
                  label: 'Plan',
                ),
                NavigationDestination(
                  icon: Icon(Icons.play_circle_outline),
                  label: 'POS',
                ),
                NavigationDestination(
                  icon: Icon(Icons.more_horiz),
                  label: 'More',
                ),
              ]
            : const [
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
                NavigationDestination(
                  icon: Icon(Icons.bar_chart_outlined),
                  label: 'Reports',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  label: 'Settings',
                ),
              ],
      ),
    );
  }
}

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
