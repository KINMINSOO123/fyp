import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../data/ai_suggestions_service.dart';

String _requestId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class _RecipeRow {
  _RecipeRow(AiRecipeIngredient draft)
    : name = TextEditingController(text: draft.name),
      grams = TextEditingController(text: '${draft.gramsPerBread}'),
      cost = TextEditingController(text: '0'),
      threshold = TextEditingController(text: '0');
  final TextEditingController name;
  final TextEditingController grams;
  final TextEditingController cost;
  final TextEditingController threshold;
  String? ingredientId;
  bool useExisting = false;
  bool confirmed = false;
  bool expanded = true;
  bool invalid = false;
  final key = GlobalKey();
  String unit = 'G';
  void dispose() {
    name.dispose();
    grams.dispose();
    cost.dispose();
    threshold.dispose();
  }
}

class AiReviewScreen extends StatefulWidget {
  const AiReviewScreen({
    required this.draft,
    this.photo,
    this.reviewService,
    super.key,
  });
  final AiBreadSuggestion draft;
  final Uint8List? photo;
  final AiReviewGateway? reviewService;
  @override
  State<AiReviewScreen> createState() => _AiReviewScreenState();
}

class _AiReviewScreenState extends State<AiReviewScreen> {
  late final AiReviewGateway _service;
  late final String _id;
  late final TextEditingController _name;
  late final TextEditingController _description;
  final _order = TextEditingController();
  final _shelfLife = TextEditingController(text: '24');
  final _price = TextEditingController(text: '0');
  late final List<_RecipeRow> _rows;
  late final List<_RecipeRow> _ownedRows;
  List<Map<String, dynamic>> _ingredients = [];
  List<Map<String, dynamic>> _categories = [];
  bool _loading = true;
  bool _saving = false;
  bool _confirming = false;
  bool _completed = false;
  String? _error;
  String? _saveError;
  final _breadDetails = ExpansibleController();
  final _orderField = GlobalKey();

  @override
  void initState() {
    super.initState();
    _service = widget.reviewService ?? AiReviewService();
    _id = _requestId();
    _name = TextEditingController(text: widget.draft.name);
    _description = TextEditingController(text: widget.draft.description);
    _rows = widget.draft.recipe.map(_RecipeRow.new).toList();
    _ownedRows = [..._rows];
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await _service.catalogue();
      final ingredients = (data['ingredients'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final categories = (data['categories'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      for (final row in _rows) {
        for (final item in ingredients) {
          if (item['isActive'] == true &&
              (item['name'] as String).trim().toLowerCase() ==
                  row.name.text.trim().toLowerCase()) {
            row.useExisting = true;
            row.ingredientId = item['id'] as String;
            row.expanded = false;
            break;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _ingredients = ingredients;
        _categories = categories;
        final maxOrder = categories.fold<int>(
          0,
          (max, category) => max > (category['displayOrder'] as int)
              ? max
              : category['displayOrder'] as int,
        );
        _order.text = '${maxOrder + 1}';
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error is ApiException
              ? error.message
              : 'Unable to load the catalogue for review.';
        });
      }
    }
  }

  Future<void> _chooseIngredient(
    _RecipeRow row,
    List<Map<String, dynamic>> active,
  ) async {
    final selected = await showSearch<String?>(
      context: context,
      delegate: _IngredientSearch(active),
    );
    if (selected != null && mounted) {
      setState(() => row.ingredientId = selected);
    }
  }

  void _removeRow(_RecipeRow row) {
    final index = _rows.indexOf(row);
    if (index < 0) return;
    setState(() => _rows.removeAt(index));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '${row.name.text.trim().isEmpty ? 'Ingredient' : row.name.text} removed',
          ),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              if (mounted && !_rows.contains(row)) {
                setState(() => _rows.insert(index.clamp(0, _rows.length), row));
              }
            },
          ),
        ),
      );
  }

  void _addRow() {
    final row = _RecipeRow(
      const AiRecipeIngredient(
        name: '',
        gramsPerBread: 0,
        availability: 'NOT_IN_INVENTORY',
        availableGrams: 0,
      ),
    );
    _ownedRows.add(row);
    setState(() => _rows.add(row));
  }

  Widget _ingredientCard(_RecipeRow row, List<Map<String, dynamic>> active) {
    final matched = active.where((item) => item['id'] == row.ingredientId);
    final title = row.useExisting && matched.isNotEmpty
        ? matched.first['name'] as String
        : row.name.text.trim().isEmpty
        ? 'New ingredient'
        : row.name.text.trim();
    return Card(
      key: ObjectKey(row),
      child: Padding(
        key: row.key,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove $title',
                  onPressed: _saving ? null : () => _removeRow(row),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            if (!row.expanded) ...[
              Text(
                '${row.grams.text} g per bread · ${row.useExisting ? 'Registered' : 'New'}',
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => setState(() => row.expanded = true),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                ),
              ),
            ] else ...[
              if (row.invalid)
                Text(
                  'Check ingredient selection, grams and confirmations.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Use existing'),
                    selected: row.useExisting,
                    onSelected: _saving
                        ? null
                        : (_) => setState(() => row.useExisting = true),
                  ),
                  ChoiceChip(
                    label: const Text('Create new'),
                    selected: !row.useExisting,
                    onSelected: _saving
                        ? null
                        : (_) => setState(() => row.useExisting = false),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (row.useExisting)
                OutlinedButton.icon(
                  onPressed: _saving
                      ? null
                      : () => _chooseIngredient(row, active),
                  icon: const Icon(Icons.search),
                  label: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      matched.isEmpty
                          ? 'Search registered ingredient'
                          : matched.first['name'] as String,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
              else ...[
                TextField(
                  controller: row.name,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'New ingredient name',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: row.unit,
                  decoration: const InputDecoration(
                    labelText: 'Reference unit',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'G', child: Text('G')),
                    DropdownMenuItem(value: 'KG', child: Text('KG')),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => row.unit = value ?? 'G'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: row.cost,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Reference unit cost (MYR)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: row.threshold,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Reorder threshold (g)',
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('I confirm this new ingredient'),
                  value: row.confirmed,
                  onChanged: _saving
                      ? null
                      : (value) =>
                            setState(() => row.confirmed = value ?? false),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: row.grams,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Grams per bread'),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() => row.expanded = false),
                  child: const Text('Done'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _breadDetails.dispose();
    _name.dispose();
    _description.dispose();
    _order.dispose();
    _shelfLife.dispose();
    _price.dispose();
    for (final row in _ownedRows) {
      row.dispose();
    }
    if (widget.reviewService == null) (_service as AiReviewService).close();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _confirming || _completed || _loading) return;
    final order = int.tryParse(_order.text.trim());
    final shelfLife = int.tryParse(_shelfLife.text.trim());
    final price = double.tryParse(_price.text.trim());
    if (_name.text.trim().isEmpty ||
        order == null ||
        shelfLife == null ||
        price == null ||
        _rows.isEmpty) {
      setState(() => _error = 'Complete the category and recipe fields.');
      if (order == null || shelfLife == null) {
        _breadDetails.expand();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = _orderField.currentContext;
          if (target != null) {
            Scrollable.ensureVisible(
              target,
              duration: const Duration(milliseconds: 250),
            );
          }
        });
      }
      return;
    }
    final recipe = <Map<String, dynamic>>[];
    for (final row in _rows) {
      final grams = double.tryParse(row.grams.text.trim());
      if (grams == null ||
          grams <= 0 ||
          (row.useExisting && row.ingredientId == null) ||
          (!row.useExisting &&
              (!row.confirmed ||
                  row.name.text.trim().isEmpty ||
                  double.tryParse(row.cost.text.trim()) == null ||
                  double.tryParse(row.threshold.text.trim()) == null))) {
        setState(() {
          _error = 'Check ingredient selection, grams and confirmations.';
          row.expanded = true;
          row.invalid = true;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = row.key.currentContext;
          if (target != null) {
            Scrollable.ensureVisible(
              target,
              duration: const Duration(milliseconds: 250),
            );
          }
        });
        return;
      }
      row.invalid = false;
      recipe.add({
        'ingredientId': row.useExisting ? row.ingredientId : null,
        'newIngredient': row.useExisting
            ? null
            : {
                'name': row.name.text.trim(),
                'unit': row.unit,
                'referenceUnitCost': double.parse(row.cost.text.trim()),
                'reorderThresholdGrams': double.parse(
                  row.threshold.text.trim(),
                ),
                'confirmed': row.confirmed,
              },
        'gramsPerUnit': grams,
      });
    }
    setState(() => _confirming = true);
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add reviewed bread?'),
        content: const Text(
          'Create this category, its recipe and any confirmed '
          'new ingredients? New ingredients start with zero stock.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm and add'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (approved != true) return;
    setState(() {
      _saving = true;
      _error = null;
      _saveError = null;
    });
    try {
      final body = <String, dynamic>{
        'category': {
          'name': _name.text.trim(),
          'description': _description.text.trim().isEmpty
              ? null
              : _description.text.trim(),
          'displayOrder': order,
          'shelfLifeHours': shelfLife,
          'sellingPrice': price,
        },
        'recipe': recipe,
        if (widget.photo case final photo?) 'photoJpeg': base64Encode(photo),
      };
      await _service.create({'requestId': _id, ...body});
      if (mounted) {
        _completed = true;
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _saveError = error is ApiException
              ? error.message
              : 'Unable to save the reviewed bread. Please retry.',
        );
      }
    } finally {
      if (mounted && !_completed) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _ingredients
        .where((item) => item['isActive'] == true)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Review & Add Bread')),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_saveError case final error?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              FilledButton(
                onPressed:
                    _saving ||
                        _confirming ||
                        _completed ||
                        _loading ||
                        _error != null && _ingredients.isEmpty
                    ? null
                    : _save,
                child: Text(
                  _saving
                      ? 'Saving...'
                      : _confirming
                      ? 'Reviewing...'
                      : _saveError != null
                      ? 'Try saving again'
                      : 'Save bread',
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const BakeryNotice(
              'AI recipe draft. Review and trial bake before use.',
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) ...[
              const SizedBox(height: 12),
              BakeryNotice(_error!, kind: BakeryNoticeKind.error),
            ],
            const BakerySectionHeader('Bread category'),
            if (widget.photo case final photo?)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        photo,
                        width: 80,
                        height: 80,
                        fit: BoxFit.cover,
                        semanticLabel: 'Bread category photo',
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _name,
                        decoration: const InputDecoration(labelText: 'Name'),
                      ),
                    ),
                  ],
                ),
              )
            else
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Selling price (MYR)',
              ),
            ),
            const SizedBox(height: 10),
            ExpansionTile(
              controller: _breadDetails,
              tilePadding: EdgeInsets.zero,
              title: const Text('Bread details'),
              children: [
                const SizedBox(height: 12),
                TextField(
                  controller: _description,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: _orderField,
                  controller: _order,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Display order'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _shelfLife,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Shelf life (hours)',
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Recipe amounts are grams per one bread. No stock is created.',
            ),
            if (_categories.any(
              (item) =>
                  (item['name'] as String).trim().toLowerCase() ==
                  _name.text.trim().toLowerCase(),
            ))
              const BakeryNotice(
                'This category name already exists.',
                kind: BakeryNoticeKind.warning,
              ),
            const BakerySectionHeader('Recipe - grams per bread'),
            Text(
              '${_rows.where((row) => row.useExisting).length} registered, '
              '${_rows.where((row) => !row.useExisting).length} new ingredients',
            ),
            const SizedBox(height: 8),
            for (final row in _rows) _ingredientCard(row, active),
            TextButton.icon(
              onPressed: _saving || _rows.length >= 15 ? null : _addRow,
              icon: const Icon(Icons.add),
              label: const Text('Add ingredient'),
            ),
            const SizedBox(height: 80),
          ],
        ),
      ),
    );
  }
}

class _IngredientSearch extends SearchDelegate<String?> {
  _IngredientSearch(this.ingredients);
  final List<Map<String, dynamic>> ingredients;

  @override
  String get searchFieldLabel => 'Search registered ingredient';

  @override
  List<Widget> buildActions(BuildContext context) => [
    IconButton(
      tooltip: 'Clear search',
      icon: const Icon(Icons.clear),
      onPressed: () => query = '',
    ),
  ];

  @override
  Widget buildLeading(BuildContext context) => IconButton(
    tooltip: 'Back',
    icon: const Icon(Icons.arrow_back),
    onPressed: () => close(context, null),
  );

  @override
  Widget buildResults(BuildContext context) => buildSuggestions(context);

  @override
  Widget buildSuggestions(BuildContext context) {
    final matches = ingredients.where(
      (item) => (item['name'] as String).toLowerCase().contains(
        query.trim().toLowerCase(),
      ),
    );
    return ListView(
      children: [
        for (final item in matches)
          ListTile(
            title: Text(item['name'] as String),
            onTap: () => close(context, item['id'] as String),
          ),
      ],
    );
  }
}
