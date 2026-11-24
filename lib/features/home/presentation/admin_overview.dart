import 'package:flutter/material.dart';

import '../../../core/theme/bakery_widgets.dart';
import '../../inventory/data/inventory_admin_service.dart';
import '../../model_management/data/model_management_service.dart';
import '../../profile/domain/user_profile.dart';
import '../../user_administration/data/user_administration_service.dart';

class AdminOverview extends StatefulWidget {
  const AdminOverview({
    required this.open,
    required this.refreshToken,
    super.key,
  });

  final void Function(String destination) open;
  final int refreshToken;

  @override
  State<AdminOverview> createState() => _AdminOverviewState();
}

class _AdminOverviewState extends State<AdminOverview> {
  final _inventory = InventoryAdminService();
  final _users = UserAdministrationService();
  final _models = ModelManagementService();
  final _errors = <String>{};
  bool _loading = true;
  int _sequence = 0;
  int? _categories;
  int? _ingredients;
  int? _activeUsers;
  int? _activeModelRecords;
  int? _missingModels;
  int? _missingRecipes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant AdminOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) _load();
  }

  @override
  void dispose() {
    _inventory.close();
    _users.close();
    _models.close();
    super.dispose();
  }

  Future<T?> _try<T>(String key, Future<T> Function() request) async {
    try {
      return await request();
    } catch (_) {
      _errors.add(key);
      return null;
    }
  }

  Future<void> _load() async {
    final sequence = ++_sequence;
    setState(() {
      _loading = true;
      _errors.clear();
      _categories = null;
      _ingredients = null;
      _activeUsers = null;
      _activeModelRecords = null;
      _missingModels = null;
      _missingRecipes = null;
    });
    final categories = await _try('categories', _inventory.categories);
    final ingredients = await _try('ingredients', _inventory.ingredients);
    final active = categories?.where((row) => row['isActive'] == true).toList();
    int? activeUsers;
    final firstUsers = await _try('users', () => _users.listUsers());
    if (firstUsers != null) {
      final all = [...firstUsers.users];
      for (var page = 2; all.length < firstUsers.total; page++) {
        final next = await _try('users', () => _users.listUsers(page: page));
        if (next == null || next.users.isEmpty) break;
        all.addAll(next.users);
      }
      if (!_errors.contains('users')) {
        activeUsers = all
            .where((user) => user.accountStatus == AccountStatus.active)
            .length;
      }
    }
    final modelSummary = await _try('models', _models.activeSummary);
    final activeModelRecords = modelSummary?.count;
    final missingModels = active == null || modelSummary == null
        ? null
        : active
              .where((row) => !modelSummary.categoryIds.contains(row['id']))
              .length;
    int? missingRecipes;
    if (active != null) {
      var missing = 0;
      for (final category in active) {
        final recipe = await _try(
          'recipes',
          () => _inventory.recipe(category['id'] as String),
        );
        if (recipe != null && recipe.isEmpty) missing++;
      }
      if (!_errors.contains('recipes')) missingRecipes = missing;
    }
    if (!mounted || sequence != _sequence) return;
    setState(() {
      _categories = active?.length;
      _ingredients = ingredients
          ?.where((row) => row['isActive'] == true)
          .length;
      _activeUsers = activeUsers;
      _activeModelRecords = activeModelRecords;
      _missingModels = missingModels;
      _missingRecipes = missingRecipes;
      _loading = false;
    });
  }

  Widget _card(
    String label,
    String value,
    String detail,
    IconData icon,
    String destination,
  ) => Card(
    color: Colors.white,
    child: InkWell(
      onTap: () => widget.open(destination),
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(44),
              child: Row(
                children: [
                  Expanded(child: Text(label, maxLines: 2)),
                  Icon(icon, size: 19),
                ],
              ),
            ),
            Text(value, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(detail, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    ),
  );

  Widget _attention(String title, String destination) => Card(
    color: Colors.white,
    child: ListTile(
      dense: true,
      leading: const Icon(Icons.info_outline),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => widget.open(destination),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final modelValue = _loading
        ? 'Loading…'
        : _activeModelRecords?.toString() ?? 'Unavailable';
    final cards = [
      _card(
        'Active bread categories',
        '${_categories ?? '—'}',
        'Categories',
        Icons.bakery_dining_outlined,
        'catalogue',
      ),
      _card(
        'Active ingredients',
        '${_ingredients ?? '—'}',
        'Ingredients',
        Icons.inventory_2_outlined,
        'ingredients',
      ),
      _card(
        'Active users',
        '${_activeUsers ?? '—'}',
        'Accounts',
        Icons.people_outline,
        'users',
      ),
      _card(
        'Active models',
        modelValue,
        _loading
            ? 'Checking models'
            : _activeModelRecords == null
            ? 'Check failed'
            : 'Usable Random Forest models',
        Icons.model_training_outlined,
        'models',
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const BakerySectionHeader('Overview'),
        if (_loading) const LinearProgressIndicator(),
        LayoutBuilder(
          builder: (context, box) {
            final stack =
                box.maxWidth < 310 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.35;
            if (stack) return Column(children: cards);
            return Column(
              children: [
                IntrinsicHeight(
                  child: Row(
                    children: [
                      Expanded(child: cards[0]),
                      Expanded(child: cards[1]),
                    ],
                  ),
                ),
                IntrinsicHeight(
                  child: Row(
                    children: [
                      Expanded(child: cards[2]),
                      Expanded(child: cards[3]),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        const BakerySectionHeader('Needs attention'),
        if (_missingModels != null && _missingModels! > 0)
          _attention(
            '$_missingModels categories have no active RF model',
            'models',
          ),
        if (_missingRecipes != null && _missingRecipes! > 0)
          _attention(
            '$_missingRecipes active categories need a recipe',
            'catalogue',
          ),
        if (!_loading && _errors.isNotEmpty) ...[
          const BakeryNotice(
            'Some overview checks could not load.',
            kind: BakeryNoticeKind.warning,
          ),
          TextButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry checks'),
          ),
        ],
        if (!_loading &&
            _errors.isEmpty &&
            _missingModels == 0 &&
            _missingRecipes == 0)
          const BakeryNotice('No pending actions'),
      ],
    );
  }
}
