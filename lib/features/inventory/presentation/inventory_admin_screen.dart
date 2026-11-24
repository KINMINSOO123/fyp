import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../data/inventory_admin_service.dart';
import '../domain/expiring_batches.dart';
import '../../profile/domain/user_profile.dart';
import 'restock_admin_screen.dart';
import 'manager_restock_screen.dart';
import 'recipe_editor_screen.dart';
import 'category_form_dialog.dart';
import 'ingredient_form_dialog.dart';
import '../../administration/presentation/ai_suggestions_screen.dart';
import '../../pos_simulation/data/pos_simulation_service.dart';
import 'batch_stock_removal_dialog.dart';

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
    this.expiringSoon = false,
    super.key,
  });
  final InventoryAdminGateway? gateway;
  final Future<String> Function()? bakeryToday;
  final UserRole role;
  final int initialTab;
  final bool expiringSoon;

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
  bool _lowStockOnly = false;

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
    _batchFilter = widget.expiringSoon ? _BatchFilter.expiringSoon : _BatchFilter.all;
    _gateway = widget.gateway ?? InventoryAdminService();
    if (widget.bakeryToday == null) _dateService = PosSimulationService();
    _load();
  }

  int? _expiryDays(Map<String, dynamic> batch) => _bakeryToday == null
      ? null : expiryDaysRemaining(batch, _bakeryToday!,
          _batchIngredient(batch)?['isActive'] == true);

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
        builder: (sheetContext) => SafeArea(child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Recipes using ${_batchIngredient(batch)?['name'] ?? 'ingredient'}',
                  style: Theme.of(sheetContext).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (matches.isEmpty) const Text('No active bread recipes use this ingredient.'),
              for (final name in matches) Padding(
                padding: const EdgeInsets.symmetric(vertical: 5), child: Text(name)),
              const SizedBox(height: 12),
              const Text('Check demand before planning production.'),
            ],
          )),
        )),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_message(error))));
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
      final today =
          await (widget.bakeryToday?.call() ?? _dateService!.getBakeryToday());
      DateTime.parse(today);
      final batches = <Map<String, dynamic>>[];
      for (var page = 1; ; page++) {
        final items = await _gateway.batches(page);
        batches.addAll(items);
        if (items.length < 50) break;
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

  Future<void> _categoryDialog([Map<String, dynamic>? existing]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => CategoryFormDialog(
        existing: existing,
        initialOrder: _categories.length + 1,
        save: (values, id) => _gateway.saveCategory(values, id: id),
        errorMessage: _message,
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
      'simulationBaselines': 'Simulation baseline',
      'settingsReferences': 'Prediction settings',
    };
    final dependencies = labels.entries
        .where((entry) => (status[entry.key] as int? ?? 0) > 0)
        .toList();
    final pendingDecisions = status['pendingDecisions'] as int? ?? 0;
    final pendingPredictions = status['pendingPredictions'] as int? ?? 0;
    final canDeactivate = pendingDecisions == 0 && pendingPredictions == 0;
    final name = category['name'] as String;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Manage $name'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (dependencies.isNotEmpty) ...[
                const Text(
                  'Used categories cannot be permanently deleted. Deactivation preserves history.',
                ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('View linked records'),
                  children: [
                    for (final entry in dependencies)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text('${entry.value}: ${status[entry.key]}'),
                      ),
                  ],
                ),
              ] else
                const Text(
                  'No dependent records. Permanent deletion is available.',
                ),
              if (pendingDecisions > 0)
                Text(
                  '$pendingDecisions unprocessed confirmed decision(s) must be completed before deactivation.',
                ),
              if (pendingPredictions > 0)
                Text(
                  '$pendingPredictions saved prediction(s) for today or later are awaiting POS. Keep this category active.',
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          if (category['isActive'] == true)
            TextButton(
              onPressed: canDeactivate
                  ? () async {
                      final confirmed = await showDialog<bool>(
                        context: dialogContext,
                        builder: (context) => AlertDialog(
                          title: const Text('Deactivate category?'),
                          content: Text(
                            '$name will be hidden from new planning. Saved history remains available.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('Confirm deactivation'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true || !dialogContext.mounted) return;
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
                  : null,
              child: const Text('Deactivate'),
            ),
          if (dependencies.isEmpty)
            TextButton(
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: dialogContext,
                  builder: (context) => AlertDialog(
                    title: const Text('Delete category permanently?'),
                    content: Text(
                      '$name will be removed. This cannot be undone.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
                );
                if (confirmed == true && dialogContext.mounted) {
                  await _save(() => _gateway.deleteUnusedCategory(categoryId));
                }
              },
              child: const Text('Delete permanently'),
            ),
        ],
      ),
    );
  }

  Future<void> _ingredientDialog([Map<String, dynamic>? existing]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => IngredientFormDialog(
        existing: existing,
        save: (values, id) => _gateway.saveIngredient(values, id: id),
        errorMessage: _message,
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
                onPressed: () => _categoryDialog(),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          category['name'] as String,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (!_manager)
                        PopupMenuButton<String>(
                          tooltip: 'Category actions',
                          onSelected: (value) => value == 'edit'
                              ? _categoryDialog(category)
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
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'RM ${(category['sellingPrice'] as num).toStringAsFixed(2)}',
                      ),
                      Chip(
                        label: Text(
                          category['isActive'] == true ? 'Active' : 'Inactive',
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  Text(
                    'Display order ${category['displayOrder']}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (!_manager)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => _recipeDialog(category),
                        icon: const Icon(Icons.receipt_long_outlined),
                        label: const Text('Recipe'),
                      ),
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
                Expanded(child: Text(
                  _receivedRange == null
                      ? 'Received date: All dates'
                      : 'Received: ${_shortDate(_receivedRange!.start.toIso8601String())} - '
                            '${_shortDate(_receivedRange!.end.toIso8601String())}',
                )),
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
        for (final batch in visible)
          Card(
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
                      label: Text(_expiryDays(batch) == null
                          ? _batchStatus(batch) : expiryUrgency(_expiryDays(batch)!)),
                      backgroundColor: _expiryDays(batch) == null
                          ? null : const Color(0xFFFFEDCF),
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
                  _batchDetail(
                    'Expires',
                    _shortDate(batch['expiryDate'] as String),
                  ),
                  _batchDetail(
                    'Received',
                    _shortDate(batch['receivedDate'] as String),
                  ),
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
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    initialIndex: widget.initialTab,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          _manager ? 'Inventory & Batches' : 'Inventory Administration',
        ),
        bottom: const TabBar(
          labelColor: Colors.white,
          unselectedLabelColor: Color(0xFFEADFD9),
          indicatorColor: Colors.white,
          tabs: [
            Tab(text: 'Categories'),
            Tab(text: 'Ingredients'),
            Tab(text: 'Batches'),
          ],
        ),
        actions: [
          if (_manager)
            IconButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RestockAdminScreen(role: UserRole.bakeryManager),
                ),
              ),
              icon: const Icon(Icons.local_shipping_outlined),
              tooltip: 'Restock requests',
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
          : TabBarView(
              children: [_categoryList(), _ingredientList(), _batchList()],
            ),
    ),
  );
}
