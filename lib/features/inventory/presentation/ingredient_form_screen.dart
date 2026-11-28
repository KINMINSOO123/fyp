import 'package:flutter/material.dart';

class IngredientFormScreen extends StatefulWidget {
  const IngredientFormScreen({
    required this.save,
    required this.errorMessage,
    this.existing,
    this.deleteUnused,
    super.key,
  });

  final Map<String, dynamic>? existing;
  final Future<Map<String, dynamic>> Function(String id)? deleteUnused;
  final Future<void> Function(Map<String, dynamic> values, String? id) save;
  final String Function(Object error) errorMessage;

  @override
  State<IngredientFormScreen> createState() => _IngredientFormScreenState();
}

class _IngredientFormScreenState extends State<IngredientFormScreen> {
  late final TextEditingController _name;
  late final TextEditingController _cost;
  late final TextEditingController _threshold;
  late String _unit;
  late bool _active;
  bool _saving = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _name = TextEditingController(text: existing?['name'] as String? ?? '');
    _cost = TextEditingController(
      text: '${existing?['referenceUnitCost'] ?? 0}',
    );
    _threshold = TextEditingController(
      text: '${existing?['reorderThresholdGrams'] ?? 0}',
    );
    _unit = existing?['unit'] as String? ?? 'KG';
    _active = existing?['isActive'] as bool? ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _cost.dispose();
    _threshold.dispose();
    super.dispose();
  }

  Future<void> _submit({bool deactivate = false}) async {
    if (_saving || _completed) return;
    final referenceCost = double.tryParse(_cost.text.trim());
    final reorder = double.tryParse(_threshold.text.trim());
    if (_name.text.trim().isEmpty || referenceCost == null || reorder == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter valid ingredient fields.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.save({
        'name': _name.text.trim(),
        'unit': _unit,
        'referenceUnitCost': referenceCost,
        'reorderThresholdGrams': reorder,
        'isActive': !deactivate && _active,
      }, widget.existing?['id'] as String?);
      if (mounted) {
        setState(() => _completed = true);
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(widget.errorMessage(error))));
      }
    } finally {
      if (mounted && !_completed) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    if (_saving || _completed) return;
    final existing = widget.existing!;
    final name = existing['name'] as String;
    setState(() => _saving = true);
    try {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete $name?'),
          content: const Text(
            'This permanently deletes the ingredient if it has no related records.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete ingredient'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      final result = await widget.deleteUnused!(existing['id'] as String);
      if (!mounted) return;
      if (result['deleted'] == true) {
        setState(() => _completed = true);
        Navigator.of(context).pop(true);
        return;
      }
      final recipes = result['recipeCount'] as int;
      final retire = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('$name cannot be deleted'),
          content: Text(
            [
              if (recipes > 0)
                'Used in $recipes bread ${recipes == 1 ? 'recipe' : 'recipes'}.',
              if (result['batchHistory'] == true)
                'This ingredient has stock batch history.',
              if (result['otherHistory'] == true)
                'This ingredient has recorded stock or inventory activity.',
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            if (result['canDeactivate'] == true)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Deactivate ingredient'),
              ),
          ],
        ),
      );
      if (retire == true && mounted) {
        setState(() => _saving = false);
        await _submit(deactivate: true);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(widget.errorMessage(error))));
      }
    } finally {
      if (mounted && !_completed) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving || _completed,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existing == null ? 'Add ingredient' : 'Edit ingredient',
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'Ingredient details',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(
                      labelText: 'Ingredient name',
                    ),
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active'),
                    value: _active,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _active = value),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Stock settings',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: _unit,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'KG', child: Text('KG')),
                      DropdownMenuItem(value: 'G', child: Text('G')),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _unit = value ?? _unit),
                    decoration: const InputDecoration(
                      labelText: 'Reference unit',
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _cost,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Reference cost (RM/${_unit.toLowerCase()})',
                      suffixText: 'RM/${_unit.toLowerCase()}',
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _threshold,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Low-stock level',
                      suffixText: 'g',
                    ),
                  ),
                  const SizedBox(height: 12),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('About cost and stock'),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    children: [
                      const Text(
                        'Reference cost is for estimation. Production cost uses consumed batch prices.',
                      ),
                      const SizedBox(height: 8),
                      const Text('Adding an ingredient does not add stock.'),
                    ],
                  ),
                  if (widget.existing != null && widget.deleteUnused != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Theme.of(context).colorScheme.error,
                        ),
                        onPressed: _saving ? null : _delete,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete ingredient'),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.pop(context, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _submit,
                    child: Text(_saving ? 'Saving...' : 'Save changes'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
