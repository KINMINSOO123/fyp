import 'package:flutter/material.dart';

import '../../auth/application/session_controller.dart';
import '../../inventory/presentation/inventory_admin_screen.dart';
import '../../inventory/presentation/stock_expiry_screen.dart';
import '../../inventory/presentation/manager_restock_screen.dart';
import '../../inventory/presentation/restock_admin_screen.dart';
import '../../leftovers/presentation/leftover_management_screen.dart';
import '../../notifications/presentation/notifications_screen.dart';
import '../../profile/domain/user_profile.dart';
import '../../profile/presentation/profile_screen.dart';
import '../../reports/presentation/reports_screen.dart';

class ManagerMoreScreen extends StatelessWidget {
  const ManagerMoreScreen({
    required this.userId,
    required this.sessionController,
    this.onSummaryChanged,
    super.key,
  });

  final String userId;
  final SessionController sessionController;
  final VoidCallback? onSummaryChanged;

  void _open(BuildContext context, Widget screen) {
    // Mark before pushing so a bottom-tab jump that pops both routes still
    // refreshes Home once after a potentially mutating screen.
    if (screen is LeftoverManagementScreen ||
        screen is InventoryAdminScreen ||
        screen is ManagerRestockScreen ||
        screen is NotificationsScreen) {
      onSummaryChanged?.call();
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('More')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Bakery operations',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.recycling_outlined),
                  title: const Text('Leftovers and Donations'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    const LeftoverManagementScreen(
                      role: UserRole.bakeryManager,
                    ),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.bar_chart_outlined),
                  title: const Text('Reports'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(context, const ReportsScreen()),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('Stock', style: Theme.of(context).textTheme.titleMedium),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: const Text('Inventory'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    const InventoryAdminScreen(role: UserRole.bakeryManager),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.event_busy_outlined),
                  title: const Text('Stock & Expiry'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(context, const StockExpiryScreen()),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.add_box_outlined),
                  title: const Text('Restock Ingredient'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(context, const ManagerRestockScreen()),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.assignment_outlined),
                  title: const Text('Restock requests'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    const RestockAdminScreen(role: UserRole.bakeryManager),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('Account', style: Theme.of(context).textTheme.titleMedium),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.notifications_outlined),
                  title: const Text('Notifications'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    NotificationsScreen(userId: userId, manager: true),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: const Text('Profile'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    ProfileScreen(sessionController: sessionController),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
