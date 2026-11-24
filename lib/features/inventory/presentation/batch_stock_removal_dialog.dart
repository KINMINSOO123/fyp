import 'package:flutter/material.dart';

class BatchStockRemovalDialog extends StatefulWidget {
  const BatchStockRemovalDialog({
    required this.batch,
    required this.save,
    required this.errorMessage,
    super.key,
  });

  final Map<String, dynamic> batch;
  final Future<void> Function(String batchId, Map<String, dynamic> values) save;
  final String Function(Object error) errorMessage;

  @override
  State<BatchStockRemovalDialog> createState() =>
      _BatchStockRemovalDialogState();
}

class _BatchStockRemovalDialogState extends State<BatchStockRemovalDialog> {
  final _grams = TextEditingController();
  final _note = TextEditingController();
  String _reason = 'DISCARD';
  bool _busy = false;
  bool _completed = false;

  @override
  void dispose() {
    _grams.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _completed) return;
    final removed = double.tryParse(_grams.text.trim());
    if (removed == null || removed <= 0 || _note.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a positive amount and reason.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (confirmationContext) => AlertDialog(
          title: const Text('Confirm stock removal?'),
          content: Text(
            'Remove $removed g from this batch as $_reason? This records an inventory movement.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(confirmationContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(confirmationContext, true),
              child: const Text('Confirm removal'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await widget.save(widget.batch['id'] as String, {
        'removedGrams': removed,
        'reason': _reason,
        'note': _note.text.trim(),
      });
      if (mounted) {
        setState(() => _completed = true);
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(widget.errorMessage(error))));
      }
    } finally {
      if (mounted && !_completed) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy || _completed,
    child: AlertDialog(
      title: const Text('Remove batch stock'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Remaining: ${widget.batch['remainingQuantityGrams']} g'),
            const SizedBox(height: 16),
            TextField(
              controller: _grams,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'Remove (g)'),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _reason,
              isExpanded: true,
              items: const [
                DropdownMenuItem(value: 'DISCARD', child: Text('Discard')),
                DropdownMenuItem(
                  value: 'CORRECTION',
                  child: Text('Stock correction'),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _reason = value ?? _reason),
              decoration: const InputDecoration(labelText: 'Action'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'Reason / note'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Working...' : 'Review removal'),
        ),
      ],
    ),
  );
}
