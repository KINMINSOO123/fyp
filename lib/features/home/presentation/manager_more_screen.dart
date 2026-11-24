import 'package:flutter/material.dart';

import '../../auth/application/session_controller.dart';
import '../../inventory/presentation/inventory_admin_screen.dart';
import '../../inventory/presentation/stock_expiry_screen.dart';
import '../../inventory/presentation/manager_restock_screen.dart';
import '../../leftovers/presentation/leftover_management_screen.dart';
import '../../notifications/presentation/notifications_screen.dart';
import '../../profile/domain/user_profile.dart';
import '../../profile/presentation/profile_screen.dart';
import '../../reports/presentation/reports_screen.dart';

class ManagerMoreScreen extends StatelessWidget {
  const ManagerMoreScreen({
    required this.userId,
    required this.sessionController,
    super.key,
  });

  final String userId;
  final SessionController sessionController;

  void _open(BuildContext context, Widget screen) {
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
                  title: const Text('Inventory and Batches'),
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
                  onTap: () =>
                      _open(context, NotificationsScreen(userId: userId)),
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
