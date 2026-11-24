import 'dart:math';

import 'package:flutter/material.dart';

String _creationRequestId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class CategoryFormDialog extends StatefulWidget {
  const CategoryFormDialog({
    required this.initialOrder,
    required this.save,
    required this.errorMessage,
    this.existing,
    super.key,
  });
  final int initialOrder;
  final Map<String, dynamic>? existing;
  final Future<void> Function(Map<String, dynamic> values, String? id) save;
  final String Function(Object error) errorMessage;

  @override
  State<CategoryFormDialog> createState() => _CategoryFormDialogState();
}

class _CategoryFormDialogState extends State<CategoryFormDialog> {
  late final String _requestId;
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _order;
  late final TextEditingController _shelfLife;
  late final TextEditingController _price;
  late bool _active;
  bool _saving = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _requestId = _creationRequestId();
    final existing = widget.existing;
    _name = TextEditingController(text: existing?['name'] as String? ?? '');
    _description = TextEditingController(
      text: existing?['description'] as String? ?? '',
    );
    _order = TextEditingController(
      text: '${existing?['displayOrder'] ?? widget.initialOrder}',
    );
    _shelfLife = TextEditingController(
      text: '${existing?['shelfLifeHours'] ?? 24}',
    );
    _price = TextEditingController(text: '${existing?['sellingPrice'] ?? 0}');
    _active = existing?['isActive'] == true;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _order.dispose();
    _shelfLife.dispose();
    _price.dispose();
    super.dispose();
  }

  void _notice(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _submit() async {
    if (_saving) return;
    final displayOrder = int.tryParse(_order.text);
    final hours = int.tryParse(_shelfLife.text);
    final sellingPrice = double.tryParse(_price.text);
    if (displayOrder == null ||
        hours == null ||
        sellingPrice == null ||
        _name.text.trim().isEmpty) {
      _notice('Enter valid category fields.');
      return;
    }
    setState(() => _saving = true);
    try {
      if (widget.existing?['isActive'] == true && !_active) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (confirmationContext) => AlertDialog(
            title: const Text('Deactivate category?'),
            content: const Text(
              'It will be hidden from new planning. Saved history remains available.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(confirmationContext, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(confirmationContext, true),
                child: const Text('Confirm deactivation'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      final values = <String, dynamic>{
        if (widget.existing == null) 'requestId': _requestId,
        'name': _name.text.trim(),
        'description': _description.text.trim().isEmpty
            ? null
            : _description.text.trim(),
        'displayOrder': displayOrder,
        'shelfLifeHours': hours,
        'sellingPrice': sellingPrice,
        'isActive': _active,
      };
      await widget.save(values, widget.existing?['id'] as String?);
      if (mounted) {
        setState(() => _completed = true);
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) _notice(widget.errorMessage(error));
    } finally {
      if (mounted && !_completed) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving || _completed,
    child: AlertDialog(
      title: Text(
        widget.existing == null ? 'Add bread category' : 'Edit bread category',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _description,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _order,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Display order'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _shelfLife,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Shelf life (hours)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Selling price (MYR)',
              ),
            ),
            SwitchListTile(
              title: const Text('Active'),
              value: _active,
              onChanged: widget.existing == null || _saving
                  ? null
                  : (value) => setState(() => _active = value),
            ),
            if (widget.existing == null)
              const Text('Create inactive, add a recipe, then activate.'),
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
