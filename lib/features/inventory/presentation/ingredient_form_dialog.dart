import 'package:flutter/material.dart';

class IngredientFormDialog extends StatefulWidget {
  const IngredientFormDialog({
    required this.save,
    required this.errorMessage,
    this.existing,
    super.key,
  });

  final Map<String, dynamic>? existing;
  final Future<void> Function(Map<String, dynamic> values, String? id) save;
  final String Function(Object error) errorMessage;

  @override
  State<IngredientFormDialog> createState() => _IngredientFormDialogState();
}

class _IngredientFormDialogState extends State<IngredientFormDialog> {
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

  Future<void> _submit() async {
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
        'isActive': _active,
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

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving || _completed,
    child: AlertDialog(
      title: Text(
        widget.existing == null ? 'Add ingredient' : 'Edit ingredient',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Ingredient', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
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
              'Reference pricing and reorder',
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
              decoration: const InputDecoration(labelText: 'Reference unit'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _cost,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Reference cost (RM/${_unit.toLowerCase()})',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _threshold,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Reorder threshold (g)',
              ),
            ),
            const SizedBox(height: 12),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('About cost and stock'),
              children: [
                const Text(
                  'Reference cost is for estimation. Production cost uses consumed batch prices.',
                ),
                const SizedBox(height: 8),
                const Text('Adding an ingredient does not add stock.'),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving...' : 'Save'),
        ),
      ],
    ),
  );
}
