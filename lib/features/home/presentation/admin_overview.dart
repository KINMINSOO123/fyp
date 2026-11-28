import 'package:flutter/material.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/bakery_theme.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../../inventory/data/inventory_admin_service.dart';
import '../../model_management/data/model_management_service.dart';
import '../../profile/domain/user_profile.dart';
import '../../user_administration/data/user_administration_service.dart';

class AdminOverview extends StatefulWidget {
  const AdminOverview({
    required this.open,
    required this.refreshToken,
    required this.reviewModels,
    this.apiClient,
    super.key,
  });

  final void Function(String destination) open;
  final int refreshToken;
  final void Function(Set<String>) reviewModels;
  final ApiClient? apiClient;

  @override
  State<AdminOverview> createState() => _AdminOverviewState();
}

class _AdminOverviewState extends State<AdminOverview> {
  late final _inventory = InventoryAdminService(apiClient: widget.apiClient);
  late final _users = UserAdministrationService(apiClient: widget.apiClient);
  late final _models = ModelManagementService(apiClient: widget.apiClient);
  final _errors = <String>{};
  bool _loading = true;
  int _sequence = 0;
  int? _categories;
  int? _ingredients;
  int? _activeUsers;
  int? _activeModelRecords;
  Set<String>? _missingModels;
  int? _missingRecipes;
  int? _collectingHistory;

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
    if (widget.apiClient == null) {
      _inventory.close();
      _users.close();
      _models.close();
    }
    super.dispose();
  }

  Future<int> _countActiveUsers() async {
    var count = 0;
    var loaded = 0;
    for (var page = 1; ; page++) {
      final result = await _users.listUsers(page: page, pageSize: 50);
      count += result.users
          .where((user) => user.accountStatus == AccountStatus.active)
          .length;
      loaded += result.users.length;
      if (loaded >= result.total) return count;
      if (result.users.isEmpty) throw StateError('Incomplete user list.');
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
      _collectingHistory = null;
    });
    bool current() => mounted && sequence == _sequence;
    Future<T?> load<T>(
      String key,
      Future<T> Function() request,
      void Function(T) publish,
    ) async {
      try {
        final value = await request();
        if (current()) setState(() => publish(value));
        return value;
      } catch (_) {
        if (current()) setState(() => _errors.add(key));
        return null;
      }
    }

    final categories = load(
      'categories',
      () async => (await _inventory.categories())
          .where((row) => row['isActive'] == true)
          .toList(),
      (active) => _categories = active.length,
    );
    final ingredients = load(
      'ingredients',
      _inventory.ingredients,
      (rows) =>
          _ingredients = rows.where((row) => row['isActive'] == true).length,
    );
    final users = load(
      'users',
      _countActiveUsers,
      (count) => _activeUsers = count,
    );
    final models = load(
      'models',
      _models.activeSummary,
      (summary) => _activeModelRecords = summary.count,
    );
    final recipeCheck = () async {
      final active = await categories;
      if (active == null || !current()) return;
      await load('recipes', () async {
        var missing = 0;
        const concurrency = 4;
        for (
          var start = 0;
          start < active.length && current();
          start += concurrency
        ) {
          final recipes = await Future.wait(
            active
                .skip(start)
                .take(concurrency)
                .map((category) => _inventory.recipe(category['id'] as String)),
          );
          missing += recipes.where((recipe) => recipe.isEmpty).length;
        }
        return missing;
      }, (missing) => _missingRecipes = missing);
    }();
    final modelCheck = () async {
      final (active, summary) = await (categories, models).wait;
      if (active == null || summary == null || !current()) return;
      setState(
        () => _missingModels = active
            .where((row) => !summary.categoryIds.contains(row['id']))
            .map((row) => row['id'] as String)
            .toSet(),
      );
      final missingIds = _missingModels!;
      if (missingIds.isNotEmpty) {
        await load('training readiness', _models.listCategories, (categories) {
          _collectingHistory = categories
              .where(
                (category) =>
                    missingIds.contains(category.id) &&
                    category.eligibleHistoryDays != null &&
                    category.eligibleHistoryDays! < 30,
              )
              .length;
        });
      }
    }();
    await Future.wait<void>([
      ingredients.then((_) {}),
      users.then((_) {}),
      recipeCheck,
      modelCheck,
    ]);
    if (!mounted || sequence != _sequence) return;
    setState(() => _loading = false);
  }

  Widget _metric(
    String label,
    String value,
    IconData icon,
    String destination,
  ) => InkWell(
    onTap: () => widget.open(destination),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: BakeryColors.primary),
          Text(
            value,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
          ),
          Text(label),
        ],
      ),
    ),
  );

  Widget _modelStatus(Set<String>? missing) {
    final unavailable =
        _errors.contains('models') || _errors.contains('categories');
    final count = _activeModelRecords;
    final headline = missing == null
        ? (unavailable
              ? 'Model coverage unavailable'
              : 'Checking model coverage…')
        : missing.isEmpty
        ? (_categories == 0
              ? 'No active bread categories'
              : 'All bread categories have an active model')
        : '${_categories! - missing.length} of $_categories bread categories have an active model';
    final text = Theme.of(context).textTheme;
    return SizedBox(
      width: double.infinity,
      child: Card(
        color: BakeryColors.primary,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Prediction models',
                style: text.labelLarge?.copyWith(color: Colors.white),
              ),
              const SizedBox(height: 4),
              Text(
                headline,
                style: text.headlineSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if ((_collectingHistory ?? 0) > 0) ...[
                const SizedBox(height: 4),
                Text(
                  _collectingHistory == 1
                      ? '1 category is still collecting sales history.'
                      : '$_collectingHistory categories are still collecting sales history.',
                  style: text.bodyMedium?.copyWith(color: Colors.white),
                ),
              ] else if (missing == null && count != null) ...[
                const SizedBox(height: 4),
                Text(
                  '$count active ${count == 1 ? 'model' : 'models'}',
                  style: text.bodyMedium?.copyWith(color: Colors.white),
                ),
              ],
              const SizedBox(height: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: BakeryColors.accent,
                  foregroundColor: BakeryColors.text,
                ),
                onPressed: () => widget.reviewModels(missing ?? const {}),
                child: Text('View model status'),
              ),
            ],
          ),
        ),
      ),
    );
  }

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
    String value(int? count, String key) =>
        count?.toString() ?? (_errors.contains(key) ? 'Unavailable' : '...');
    final metrics = [
      _metric(
        'Bread categories',
        value(_categories, 'categories'),
        Icons.bakery_dining_outlined,
        'catalogue',
      ),
      _metric(
        'Ingredients',
        value(_ingredients, 'ingredients'),
        Icons.inventory_2_outlined,
        'ingredients',
      ),
      _metric(
        'Users',
        value(_activeUsers, 'users'),
        Icons.people_outline,
        'users',
      ),
    ];
    final missing = _missingModels;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        _modelStatus(missing),
        const BakerySectionHeader('Overview'),
        if (_loading) const LinearProgressIndicator(),
        Card(
          color: BakeryColors.surface,
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth < 250 ||
                  MediaQuery.textScalerOf(context).scale(1) > 1.35) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, metric) in metrics.indexed) ...[
                      if (index > 0) const Divider(height: 1),
                      metric,
                    ],
                  ],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, metric) in metrics.indexed) ...[
                      if (index > 0) const VerticalDivider(width: 1),
                      Expanded(child: metric),
                    ],
                  ],
                ),
              );
            },
          ),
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
      ],
    );
  }
}
