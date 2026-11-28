import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../data/inventory_admin_service.dart';
import '../domain/expiring_batches.dart';
import '../../profile/domain/user_profile.dart';
import 'manager_restock_screen.dart';
import 'recipe_editor_screen.dart';
import 'category_form_screen.dart';
import 'category_thumbnail.dart';
import 'ingredient_form_screen.dart';
import '../../administration/presentation/ai_suggestions_screen.dart';
import '../../pos_simulation/data/pos_simulation_service.dart';
import 'batch_stock_removal_dialog.dart';
import 'restock_admin_screen.dart';
import 'stock_expiry_screen.dart';

enum _CategoryFilter { all, active, inactive }

enum _IngredientFilter { all, active, inactive }

enum _BatchFilter { all, usable, expiringSoon, expired, depleted }

const _monthNames = [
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

String _shortDate(String value) {
  final date = DateTime.tryParse(value);
  if (date == null) return value;
  return '${date.day} ${_monthNames[date.month - 1]} ${date.year}';
}

String _moneyPerKg(num value) => 'RM${value.toStringAsFixed(2)}/kg';

@visibleForTesting
bool receivedDateWithinRange(String receivedDate, DateTimeRange? range) {
  if (range == null) return true;
  final date = DateTime.tryParse(receivedDate);
  return date != null &&
      !date.isBefore(range.start) &&
      !date.isAfter(range.end);
}

String _formatGrams(num value) {
  final raw = value.toString().replaceFirst(RegExp(r'\.0+$'), '');
  final parts = raw.split('.');
  final whole = parts.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  if (parts.length == 1) return whole;
  final decimal = parts[1].replaceFirst(RegExp(r'0+$'), '');
  return decimal.isEmpty ? whole : '$whole.$decimal';
}

class InventoryAdminScreen extends StatefulWidget {
  const InventoryAdminScreen({
    this.gateway,
    this.bakeryToday,
    this.role = UserRole.systemAdministrator,
    this.initialTab = 0,
    this.initialLowStockOnly = false,
    this.expiringSoon = false,
    this.batchManagement = false,
    super.key,
  });
  final InventoryAdminGateway? gateway;
  final Future<String> Function()? bakeryToday;
  final UserRole role;
  final int initialTab;
  final bool initialLowStockOnly;
  final bool expiringSoon;
  final bool batchManagement;

  @override
  State<InventoryAdminScreen> createState() => _InventoryAdminScreenState();
}

class _InventoryAdminScreenState extends State<InventoryAdminScreen> {
  bool get _manager => widget.role == UserRole.bakeryManager;
  late final InventoryAdminGateway _gateway;
  PosSimulationService? _dateService;
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _ingredients = [];
  List<Map<String, dynamic>> _batches = [];
  String? _bakeryToday;
  final _batchSearch = TextEditingController();
  late _BatchFilter _batchFilter;
  DateTimeRange? _receivedRange;
  bool _loading = true;
  String? _error;
  final _categorySearch = TextEditingController();
  final _ingredientSearch = TextEditingController();
  _CategoryFilter _categoryFilter = _CategoryFilter.all;
  _IngredientFilter _ingredientFilter = _IngredientFilter.all;
  late bool _lowStockOnly = widget.initialLowStockOnly;

  Map<String, dynamic>? _batchIngredient(Map<String, dynamic> batch) {
    for (final item in _ingredients) {
      if (item['id'] == batch['ingredientId']) return item;
    }
    return null;
  }

  bool _batchExpired(Map<String, dynamic> batch) =>
      _bakeryToday != null &&
      (batch['remainingQuantityGrams'] as num) > 0 &&
      (batch['expiryDate'] as String).compareTo(_bakeryToday!) < 0;

  String _batchStatus(Map<String, dynamic> batch) {
    if ((batch['remainingQuantityGrams'] as num) <= 0) return 'Depleted';
    if (_batchExpired(batch)) return 'Expired';
    if (_batchUsable(batch)) return 'Usable';
    if (batch['status'] == 'INACTIVE') return 'Inactive';
    return 'Unavailable';
  }

  bool _batchUsable(Map<String, dynamic> batch) =>
      _bakeryToday != null &&
      batch['status'] == 'ACTIVE' &&
      _batchIngredient(batch)?['isActive'] == true &&
      (batch['receivedDate'] as String).compareTo(_bakeryToday!) <= 0 &&
      (batch['expiryDate'] as String).compareTo(_bakeryToday!) >= 0 &&
      (batch['remainingQuantityGrams'] as num) > 0;

  List<Map<String, dynamic>> get _visibleBatches {
    final query = _batchSearch.text.trim().toLowerCase();
    return _batches.where((batch) {
      final ingredientName = _batchIngredient(batch)?['name'] as String? ?? '';
      final id = batch['id'] as String;
      final source = batch['source'] as String? ?? '';
      if (!ingredientName.toLowerCase().contains(query) &&
          !id.toLowerCase().contains(query) &&
          !source.toLowerCase().contains(query)) {
        return false;
      }
      final range = _receivedRange;
      if (!receivedDateWithinRange(batch['receivedDate'] as String, range)) {
        return false;
      }
      return switch (_batchFilter) {
        _BatchFilter.all => true,
        _BatchFilter.usable => _batchUsable(batch),
        _BatchFilter.expiringSoon => _expiryDays(batch) != null,
        _BatchFilter.expired => _batchExpired(batch),
        _BatchFilter.depleted => (batch['remainingQuantityGrams'] as num) <= 0,
      };
    }).toList();
  }

  bool _isLowStock(Map<String, dynamic> ingredient) =>
      ingredient['isActive'] == true &&
      (ingredient['snapshotQuantityGrams'] as num) <=
          (ingredient['reorderThresholdGrams'] as num);

  List<Map<String, dynamic>> get _visibleIngredients {
    final query = _ingredientSearch.text.trim().toLowerCase();
    return _ingredients.where((ingredient) {
      if (!(ingredient['name'] as String).toLowerCase().contains(query)) {
        return false;
      }
      if (_lowStockOnly && !_isLowStock(ingredient)) return false;
      return switch (_ingredientFilter) {
        _IngredientFilter.all => true,
        _IngredientFilter.active => ingredient['isActive'] == true,
        _IngredientFilter.inactive => ingredient['isActive'] != true,
      };
    }).toList();
  }

  List<Map<String, dynamic>> get _visibleCategories {
    final query = _categorySearch.text.trim().toLowerCase();
    return _categories.where((category) {
      if (!(category['name'] as String).toLowerCase().contains(query)) {
        return false;
      }
      return switch (_categoryFilter) {
        _CategoryFilter.all => true,
        _CategoryFilter.active => category['isActive'] == true,
        _CategoryFilter.inactive => category['isActive'] != true,
      };
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    _batchFilter = widget.expiringSoon
        ? _BatchFilter.expiringSoon
        : _BatchFilter.all;
    _gateway = widget.gateway ?? InventoryAdminService();
    if (widget.bakeryToday == null && widget.batchManagement) {
      _dateService = PosSimulationService();
    }
    _load();
  }

  int? _expiryDays(Map<String, dynamic> batch) => _bakeryToday == null
      ? null
      : expiryDaysRemaining(
          batch,
          _bakeryToday!,
          _batchIngredient(batch)?['isActive'] == true,
        );

  Future<void> _viewRecipes(Map<String, dynamic> batch) async {
    final ingredientId = batch['ingredientId'];
    try {
      final matches = <String>[];
      for (final category in _categories.where((c) => c['isActive'] == true)) {
        final recipe = await _gateway.recipe(category['id'] as String);
        if (recipe.any((row) => row['ingredientId'] == ingredientId)) {
          matches.add(category['name'] as String);
        }
      }
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Recipes using ${_batchIngredient(batch)?['name'] ?? 'ingredient'}',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  if (matches.isEmpty)
                    const Text('No active bread recipes use this ingredient.'),
                  for (final name in matches)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Text(name),
                    ),
                  const SizedBox(height: 12),
                  const Text('Check demand before planning production.'),
                ],
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_message(error))));
      }
    }
  }

  @override
  void dispose() {
    _categorySearch.dispose();
    _ingredientSearch.dispose();
    _batchSearch.dispose();
    _dateService?.close();
    if (widget.gateway == null) (_gateway as InventoryAdminService).close();
    super.dispose();
  }

  String _message(Object error) => error is ApiException
      ? error.message
      : error is FormatException
      ? error.message
      : 'Unable to save or load inventory. Please try again.';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final categories = await _gateway.categories();
      final ingredients = await _gateway.ingredients();
      String? today;
      final batches = <Map<String, dynamic>>[];
      if (widget.batchManagement) {
        today =
            await (widget.bakeryToday?.call() ??
                _dateService!.getBakeryToday());
        DateTime.parse(today);
        for (var page = 1; ; page++) {
          final items = await _gateway.batches(page);
          batches.addAll(items);
          if (items.length < 50) break;
        }
      }
      batches.sort((a, b) {
        final expiry = (a['expiryDate'] as String).compareTo(
          b['expiryDate'] as String,
        );
        if (expiry != 0) return expiry;
        final received = (a['receivedDate'] as String).compareTo(
          b['receivedDate'] as String,
        );
        if (received != 0) return received;
        return (a['id'] as String).compareTo(b['id'] as String);
      });
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _ingredients = ingredients;
        _batches = batches;
        _bakeryToday = today;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
      if (!mounted) return;
      Navigator.of(context).pop();
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_message(error))));
      }
    }
  }

  Future<void> _scanAlerts() async {
    try {
      final count = await _gateway.scanAlerts();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$count stock or expiry alert conditions detected. '
            'Duplicate recipient events are ignored.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_message(error))));
      }
    }
  }

  Future<void> _openCategoryForm([Map<String, dynamic>? existing]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CategoryFormScreen(
          existing: existing,
          initialOrder: _categories.length + 1,
          save: (values, id) => _gateway.saveCategory(values, id: id),
          errorMessage: _message,
        ),
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _categoryLifecycle(Map<String, dynamic> category) async {
    final categoryId = category['id'] as String;
    Map<String, dynamic> status;
    try {
      status = await _gateway.categoryLifecycleStatus(categoryId);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_message(error))));
      }
      return;
    }
    if (!mounted) return;
    const labels = {
      'recipes': 'Recipes',
      'models': 'Models',
      'predictions': 'Predictions',
      'decisions': 'Production decisions',
      'production': 'Production',
      'results': 'Results',
      'sales': 'Sales history',
      'simulationBaselines': 'Configured simulation baseline',
      'replayReferences': 'Historical replay records',
      'settingsReferences': 'Prediction settings',
    };
    final dependencies = labels.entries
        .where((entry) => (status[entry.key] as int? ?? 0) > 0)
        .toList();
    final pendingDecisions = status['pendingDecisions'] as int? ?? 0;
    final pendingPredictions = status['pendingPredictions'] as int? ?? 0;
    final active = category['isActive'] == true;
    final blocked = active && (pendingDecisions > 0 || pendingPredictions > 0);
    final name = category['name'] as String;
    if (dependencies.isEmpty &&
        pendingDecisions == 0 &&
        pendingPredictions == 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete $name?'),
          content: const Text('This permanently removes the bread category.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete category'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await _save(() => _gateway.deleteUnusedCategory(categoryId));
      }
      return;
    }
    final reason = switch (dependencies.map((entry) => entry.key).toSet()) {
      final keys when keys.contains('results') =>
        '$name has saved sales simulations.',
      final keys
          when keys.contains('decisions') || keys.contains('production') =>
        '$name has saved production records.',
      final keys when keys.contains('predictions') =>
        '$name has saved predictions.',
      final keys when keys.contains('sales') =>
        '$name has saved sales history.',
      final keys when keys.contains('recipes') => '$name has saved recipes.',
      final keys when keys.contains('models') =>
        '$name has saved model versions.',
      final keys when keys.contains('replayReferences') =>
        '$name appears in historical replay records.',
      final keys when keys.contains('simulationBaselines') =>
        '$name has a configured simulation baseline.',
      _ => '$name is used in saved settings.',
    };
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          blocked
              ? '$name needs to stay active for now'
              : active
              ? 'Deactivate $name?'
              : '$name cannot be deleted',
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (blocked && pendingDecisions > 0)
                Text(
                  pendingDecisions == 1
                      ? 'A confirmed production plan is still pending.'
                      : '$pendingDecisions confirmed production plans are still pending.',
                ),
              if (blocked && pendingPredictions > 0)
                Padding(
                  padding: EdgeInsets.only(top: pendingDecisions > 0 ? 8 : 0),
                  child: Text(
                    pendingPredictions == 1
                        ? 'A saved prediction is still waiting for sales processing.'
                        : '$pendingPredictions saved predictions are still waiting for sales processing.',
                  ),
                ),
              if (active && !blocked)
                const Text(
                  'This bread will be hidden from new planning. Saved history remains available.',
                ),
              if (dependencies.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    active && !blocked
                        ? '$reason Deactivate it to keep its history.'
                        : reason,
                  ),
                ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  title: const Text('View related activity'),
                  children: [
                    for (final entry in dependencies)
                      Text('${entry.value}: ${status[entry.key]}'),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          if (active && !blocked)
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'deactivate'),
              child: const Text('Deactivate'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'deactivate') {
      await _save(
        () => _gateway.saveCategory({
          'name': category['name'],
          'description': category['description'],
          'displayOrder': category['displayOrder'],
          'shelfLifeHours': category['shelfLifeHours'],
          'sellingPrice': category['sellingPrice'],
          'isActive': false,
        }, id: categoryId),
      );
    }
  }

  Future<void> _ingredientDialog([Map<String, dynamic>? existing]) async {
    final gateway = _gateway;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => IngredientFormScreen(
          existing: existing,
          save: (values, id) => gateway.saveIngredient(values, id: id),
          deleteUnused: gateway is IngredientDeletionGateway
              ? (gateway as IngredientDeletionGateway).deleteUnusedIngredient
              : null,
          errorMessage: _message,
        ),
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _recipeDialog(Map<String, dynamic> category) async {
    try {
      final current = await _gateway.recipe(category['id'] as String);
      if (!mounted) return;
      final result = await Navigator.of(context)
          .push<List<Map<String, dynamic>>>(
            MaterialPageRoute(
              builder: (_) => RecipeEditorScreen(
                categoryName: category['name'] as String,
                ingredients: _ingredients,
                current: current,
              ),
            ),
          );
      if (result == null) return;
      await _gateway.replaceRecipe(category['id'] as String, result);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_message(error))));
      }
    }
  }

  Future<void> _removeDialog(Map<String, dynamic> batch) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => BatchStockRemovalDialog(
        batch: batch,
        save: _gateway.removeBatchStock,
        errorMessage: _message,
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Widget _categoryList() {
    final visible = _visibleCategories;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        24 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Bread categories',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const Tooltip(
              message: 'Create inactive, add a recipe, then activate.',
              child: Icon(Icons.info_outline, size: 20),
            ),
          ],
        ),
        if (!_manager) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => _openCategoryForm(),
                icon: const Icon(Icons.add),
                label: const Text('Add category'),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AiSuggestionsScreen(),
                  ),
                ),
                icon: const Icon(Icons.auto_awesome_outlined),
                label: const Text('AI Bread Suggestions'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _categorySearch,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Search bread category',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _categorySearch.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _categorySearch.clear();
                      setState(() {});
                    },
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final (filter, label) in [
              (_CategoryFilter.all, 'All'),
              (_CategoryFilter.active, 'Active'),
              (_CategoryFilter.inactive, 'Inactive'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _categoryFilter == filter,
                onSelected: (_) => setState(() => _categoryFilter = filter),
              ),
          ],
        ),
        Text('${visible.length} of ${_categories.length} categories'),
        if (visible.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No matching bread categories.'),
          ),
        for (final category in visible)
          Card(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CategoryThumbnail(url: category['photoUrl'] as String?),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          category['name'] as String,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'RM ${(category['sellingPrice'] as num).toStringAsFixed(2)}',
                            ),
                            Chip(
                              label: Text(
                                category['isActive'] == true
                                    ? 'Active'
                                    : 'Inactive',
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                        if (!_manager)
                          TextButton.icon(
                            onPressed: () => _recipeDialog(category),
                            icon: const Icon(Icons.receipt_long_outlined),
                            label: const Text('View recipe'),
                          ),
                      ],
                    ),
                  ),
                  if (!_manager)
                    PopupMenuButton<String>(
                      tooltip: 'Category actions',
                      onSelected: (value) => value == 'edit'
                          ? _openCategoryForm(category)
                          : _categoryLifecycle(category),
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'edit',
                          child: Text('Edit category'),
                        ),
                        PopupMenuItem(
                          value: 'lifecycle',
                          child: Text('Manage category'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _ingredientList() {
    final visible = _visibleIngredients;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        24 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      children: [
        Text(
          'Ingredients and stock',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (!_manager) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () => _ingredientDialog(),
              icon: const Icon(Icons.add),
              label: const Text('Add ingredient'),
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _ingredientSearch,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Search ingredients',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _ingredientSearch.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear ingredient search',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _ingredientSearch.clear();
                      setState(() {});
                    },
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (filter, label) in [
              (_IngredientFilter.all, 'All'),
              (_IngredientFilter.active, 'Active'),
              (_IngredientFilter.inactive, 'Inactive'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _ingredientFilter == filter,
                onSelected: (_) => setState(() => _ingredientFilter = filter),
              ),
            FilterChip(
              label: const Text('Low stock'),
              selected: _lowStockOnly,
              onSelected: (value) => setState(() => _lowStockOnly = value),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text('${visible.length} of ${_ingredients.length} ingredients'),
        if (visible.isEmpty) ...[
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('No matching ingredients.'),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() {
                _ingredientSearch.clear();
                _ingredientFilter = _IngredientFilter.all;
                _lowStockOnly = false;
              }),
              child: const Text('Clear filters'),
            ),
          ),
        ],
        for (final ingredient in visible)
          Card(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ingredient['name'] as String,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Recorded stock: ${_formatGrams(ingredient['snapshotQuantityGrams'] as num)} g',
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Chip(
                              label: Text(
                                ingredient['isActive'] == true
                                    ? 'Active'
                                    : 'Inactive',
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            if (_isLowStock(ingredient))
                              const Chip(
                                label: Text('Low stock'),
                                visualDensity: VisualDensity.compact,
                              ),
                          ],
                        ),
                        if (!_manager)
                          TextButton.icon(
                            onPressed: () =>
                                _openBatchLookup(ingredient: ingredient),
                            icon: const Icon(Icons.history),
                            label: const Text('View batch history'),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_manager)
                    IconButton(
                      tooltip: 'Restock ingredient',
                      icon: const Icon(Icons.add_box_outlined),
                      onPressed: ingredient['isActive'] == true
                          ? () async {
                              final saved = await Navigator.of(context)
                                  .push<bool>(
                                    MaterialPageRoute(
                                      builder: (_) => ManagerRestockScreen(
                                        ingredientId:
                                            ingredient['id'] as String,
                                        gateway: _gateway,
                                      ),
                                    ),
                                  );
                              if (saved == true && mounted) await _load();
                            }
                          : null,
                    )
                  else
                    TextButton.icon(
                      onPressed: () => _ingredientDialog(ingredient),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _batchDetail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 96, child: Text(label)),
        const SizedBox(width: 8),
        Expanded(child: Text(value, textAlign: TextAlign.right)),
      ],
    ),
  );

  void _clearBatchFilters() => setState(() {
    _batchSearch.clear();
    _batchFilter = _BatchFilter.all;
    _receivedRange = null;
  });

  Future<void> _selectReceivedRange() async {
    final today = DateTime.parse(_bakeryToday!);
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      currentDate: today,
      initialDateRange: _receivedRange,
      helpText: 'Select received date range',
    );
    if (selected != null && mounted) setState(() => _receivedRange = selected);
  }

  Widget _batchList() {
    final visible = _visibleBatches;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        24 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Ingredient batches',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const Tooltip(
              message:
                  'Production uses valid batches by earliest expiry first (FEFO).',
              child: Icon(Icons.info_outline, size: 20),
            ),
          ],
        ),
        if (_manager) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              icon: const Icon(Icons.add_box_outlined),
              label: const Text('Restock'),
              onPressed: () async {
                final saved = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => ManagerRestockScreen(gateway: _gateway),
                  ),
                );
                if (saved == true && mounted) await _load();
              },
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text('Bakery date: ${_shortDate(_bakeryToday!)}'),
        const SizedBox(height: 12),
        TextField(
          controller: _batchSearch,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Search batches',
            hintText: 'Ingredient or batch reference',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _batchSearch.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear batch search',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _batchSearch.clear();
                      setState(() {});
                    },
                  ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _selectReceivedRange,
            child: Row(
              children: [
                const Icon(Icons.date_range_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _receivedRange == null
                        ? 'Received date: All dates'
                        : 'Received: ${_shortDate(_receivedRange!.start.toIso8601String())} - '
                              '${_shortDate(_receivedRange!.end.toIso8601String())}',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (filter, label) in [
              (_BatchFilter.all, 'All'),
              (_BatchFilter.usable, 'Usable'),
              (_BatchFilter.expiringSoon, 'Expiring soon'),
              (_BatchFilter.expired, 'Expired'),
              (_BatchFilter.depleted, 'Depleted'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _batchFilter == filter,
                onSelected: (_) => setState(() => _batchFilter = filter),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text('${visible.length} of ${_batches.length} batches'),
            TextButton(
              onPressed:
                  _batchSearch.text.isEmpty &&
                      _batchFilter == _BatchFilter.all &&
                      _receivedRange == null
                  ? null
                  : _clearBatchFilters,
              child: const Text('Clear all'),
            ),
          ],
        ),
        if (visible.isEmpty) ...[
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('No matching batches.'),
          ),
        ],
        for (final batch in visible) _batchCard(batch),
      ],
    );
  }

  Widget _batchCard(Map<String, dynamic> batch) => Card(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _batchIngredient(batch)?['name'] as String? ?? 'Ingredient',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Chip(
              avatar: Icon(
                _expiryDays(batch) != null || _batchStatus(batch) == 'Expired'
                    ? Icons.warning_amber_outlined
                    : _batchUsable(batch)
                    ? Icons.check_circle_outline
                    : Icons.inventory_2_outlined,
                size: 16,
              ),
              label: Text(
                _expiryDays(batch) == null
                    ? _batchStatus(batch)
                    : expiryUrgency(_expiryDays(batch)!),
              ),
              backgroundColor: _expiryDays(batch) == null
                  ? null
                  : const Color(0xFFFFEDCF),
              visualDensity: VisualDensity.compact,
            ),
          ),
          Text(
            'Batch ${(batch['id'] as String).length <= 8 ? batch['id'] : (batch['id'] as String).substring(0, 8)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Text(
            '${_formatGrams(batch['remainingQuantityGrams'] as num)} g remaining',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          _batchDetail('Expires', _shortDate(batch['expiryDate'] as String)),
          _batchDetail('Received', _shortDate(batch['receivedDate'] as String)),
          _batchDetail(
            'Batch cost',
            _moneyPerKg(batch['unitCostSnapshot'] as num),
          ),
          if (_expiryDays(batch) != null)
            TextButton.icon(
              onPressed: () => _viewRecipes(batch),
              icon: const Icon(Icons.menu_book_outlined),
              label: const Text('View recipes'),
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            title: const Text('Source details'),
            children: [
              _batchDetail('Stored status', batch['status'] as String),
              _batchDetail('Full reference', batch['id'] as String),
              if ((batch['source'] as String? ?? '').isNotEmpty)
                _batchDetail('Source', batch['source'] as String),
            ],
          ),
          if (_manager &&
              batch['status'] == 'ACTIVE' &&
              (batch['remainingQuantityGrams'] as num) > 0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _removeDialog(batch),
                icon: const Icon(Icons.remove_circle_outline),
                label: const Text('Remove stock'),
              ),
            ),
        ],
      ),
    ),
  );

  Future<void> _openBatchLookup({Map<String, dynamic>? ingredient}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _AdminBatchLookup(
            ingredient: ingredient,
            fetch:
                ({
                  String? ingredientId,
                  String? batchReference,
                  required int page,
                }) async {
                  final lookup = _gateway;
                  if (lookup is! InventoryBatchLookup) {
                    throw const FormatException('Batch lookup unavailable.');
                  }
                  final dateFuture =
                      widget.bakeryToday?.call() ??
                      (_dateService ??= PosSimulationService())
                          .getBakeryToday();
                  final (today, batches) = await (
                    dateFuture,
                    (lookup as InventoryBatchLookup).lookupBatches(
                      ingredientId: ingredientId,
                      batchReference: batchReference,
                      page: page,
                    ),
                  ).wait;
                  _bakeryToday = today;
                  return batches;
                },
            row: _batchCard,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: widget.batchManagement ? 1 : 2,
    initialIndex: widget.batchManagement
        ? 0
        : (widget.initialTab == 2 ? 1 : widget.initialTab),
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          widget.batchManagement
              ? 'Manage batches'
              : (_manager ? 'Inventory' : 'Inventory Administration'),
        ),
        bottom: widget.batchManagement
            ? null
            : TabBar(
                labelColor: Colors.white,
                unselectedLabelColor: Color(0xFFEADFD9),
                indicatorColor: Colors.white,
                tabs: [
                  const Tab(text: 'Categories'),
                  const Tab(text: 'Ingredients'),
                ],
              ),
        actions: [
          if (!_manager)
            PopupMenuButton<Widget>(
              tooltip: 'Inventory shortcuts',
              onSelected: (page) => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => page)),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: StockExpiryScreen(
                    role: UserRole.systemAdministrator,
                    gateway: _gateway is StockExpiryGateway
                        ? _gateway as StockExpiryGateway
                        : null,
                    onFindBatch: _openBatchLookup,
                  ),
                  child: const Text('Stock & Expiry'),
                ),
                const PopupMenuItem(
                  value: RestockAdminScreen(),
                  child: Text('Restock Requests'),
                ),
              ],
            ),
          if (!_manager)
            IconButton(
              onPressed: _scanAlerts,
              icon: const Icon(Icons.notification_add_outlined),
              tooltip: 'Check stock and expiry alerts',
            ),
          IconButton(
            onPressed: _load,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    TextButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : widget.batchManagement
          ? _batchList()
          : TabBarView(children: [_categoryList(), _ingredientList()]),
    ),
  );
}

class _AdminBatchLookup extends StatefulWidget {
  const _AdminBatchLookup({
    this.ingredient,
    required this.fetch,
    required this.row,
  });

  final Map<String, dynamic>? ingredient;
  final Future<List<Map<String, dynamic>>> Function({
    String? ingredientId,
    String? batchReference,
    required int page,
  })
  fetch;
  final Widget Function(Map<String, dynamic>) row;

  @override
  State<_AdminBatchLookup> createState() => _AdminBatchLookupState();
}

class _AdminBatchLookupState extends State<_AdminBatchLookup> {
  final _input = TextEditingController();
  final _rows = <Map<String, dynamic>>[];
  String? _reference, _error;
  int _page = 1;
  bool _loading = false, _more = true;

  @override
  void initState() {
    super.initState();
    if (widget.ingredient != null) _load();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _load({bool restart = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      if (restart) {
        _reference = _input.text.trim();
        _page = 1;
        _rows.clear();
      }
    });
    try {
      final rows = await widget.fetch(
        ingredientId: widget.ingredient?['id'] as String?,
        batchReference: _reference,
        page: _page,
      );
      if (!mounted) return;
      setState(() {
        _rows.addAll(rows);
        _page++;
        _more = rows.length == 50;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Could not load batches.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ingredient = widget.ingredient;
    return Scaffold(
      appBar: AppBar(
        title: Text(ingredient == null ? 'Find batch' : 'Batch history'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (ingredient == null) ...[
            TextField(
              controller: _input,
              decoration: const InputDecoration(
                labelText: 'Batch reference or full ID',
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(restart: true),
            ),
            TextButton(
              onPressed: _loading ? null : () => _load(restart: true),
              child: const Text('Search'),
            ),
          ] else
            Text(ingredient['name'] as String),
          for (final row in _rows) widget.row(row),
          if (_loading)
            const LinearProgressIndicator()
          else if (_error != null) ...[
            Text(_error!),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ] else if (_page > 1)
            if (_rows.isEmpty)
              const Text('No matching batches.')
            else if (_more)
              TextButton(
                onPressed: _load,
                child: const Text('Load more batches'),
              ),
        ],
      ),
    );
  }
}
