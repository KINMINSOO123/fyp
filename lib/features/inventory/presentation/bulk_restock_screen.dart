import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../data/inventory_admin_service.dart';
import 'receipt_form_defaults.dart';

class _ReceiptRow {
  _ReceiptRow(String today)
    : received = TextEditingController(text: today),
      expiry = TextEditingController(
        text: suggestReceiptExpiry(DateTime.parse(today)),
      );

  final key = newBatchReceiptKey();
  String? ingredientId;
  final quantity = TextEditingController();
  final cost = TextEditingController();
  final TextEditingController received;
  final TextEditingController expiry;
  final source = TextEditingController(text: 'NSK');
  bool expiryEdited = false;

  void dispose() {
    for (final controller in [quantity, cost, received, expiry, source]) {
      controller.dispose();
    }
  }
}

class BulkRestockScreen extends StatefulWidget {
  const BulkRestockScreen({
    required this.today,
    required this.neededGrams,
    this.gateway,
    super.key,
  });

  final String today;
  final Map<String, num> neededGrams;
  final InventoryAdminGateway? gateway;

  @override
  State<BulkRestockScreen> createState() => _BulkRestockScreenState();
}

class _BulkRestockScreenState extends State<BulkRestockScreen> {
  final _form = GlobalKey<FormState>();
  late final InventoryAdminGateway _gateway;
  late final List<_ReceiptRow> _rows;
  List<Map<String, dynamic>> _ingredients = [];
  bool _loading = true;
  bool _saving = false;
  bool _loadFailed = false;
  List<Map<String, dynamic>>? _unconfirmedSubmission;
  String? _error;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? InventoryAdminService();
    _rows = [
      for (final shortage in widget.neededGrams.entries)
        _ReceiptRow(widget.today)
          ..ingredientId = shortage.key
          ..quantity.text = receiptQuantityText(shortage.value),
    ];
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
      _error = null;
    });
    try {
      final items = await _gateway.ingredients();
      if (!mounted) return;
      setState(() {
        _ingredients = items.where((item) => item['isActive'] == true).toList();
        for (final row in _rows) {
          _prefillCost(row, _ingredient(row.ingredientId));
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _error = error is ApiException
            ? error.message
            : 'Could not load ingredients.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    if (widget.gateway == null) (_gateway as InventoryAdminService).close();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final previousAttempt = _unconfirmedSubmission;
    if (previousAttempt == null && !_form.currentState!.validate()) return;
    final rows =
        previousAttempt ??
        [
          for (final row in _rows)
            {
              'ingredientId': row.ingredientId!,
              'receivedDate': row.received.text.trim(),
              'expiryDate': row.expiry.text.trim(),
              'quantityGrams': double.parse(row.quantity.text.trim()),
              'unitCostSnapshot': double.parse(row.cost.text.trim()),
              'source': row.source.text.trim().isEmpty
                  ? null
                  : row.source.text.trim(),
              'receiptKey': row.key,
            },
        ];
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _gateway.receiveBatches(rows);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      final uncertain = error is! ApiException || error.statusCode >= 500;
      setState(() {
        _unconfirmedSubmission = uncertain ? rows : null;
        _error = uncertain
            ? 'Could not verify the save. Retry to check and record these same batches safely.'
            : error.message;
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _numberError(
    String? input,
    int decimals,
    double max, {
    bool positive = false,
  }) {
    final amount = double.tryParse(input?.trim() ?? '');
    final scale = decimals == 2 ? 100 : 1000;
    if (amount == null ||
        !amount.isFinite ||
        amount >= max ||
        amount < (positive ? 1 / scale : 0) ||
        (amount * scale - (amount * scale).round()).abs() > 1e-6) {
      return 'Enter a ${positive ? 'positive' : 'nonnegative'} amount with up to $decimals decimals.';
    }
    return null;
  }

  Map<String, dynamic>? _ingredient(String? id) =>
      _ingredients.where((item) => item['id'] == id).firstOrNull;

  void _prefillCost(_ReceiptRow row, Map<String, dynamic>? ingredient) {
    row.cost.text = receiptCostText(ingredient);
  }

  Widget _batchFields(_ReceiptRow row, int index, bool editable) {
    final needed = widget.neededGrams[row.ingredientId];
    final ingredient = _ingredient(row.ingredientId);
    return Card(
      key: ValueKey(row.key),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    ingredient?['name'] as String? ??
                        (row.ingredientId == null
                            ? 'Batch ${index + 1}'
                            : 'Ingredient unavailable'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove batch ${index + 1}',
                  onPressed: !editable
                      ? null
                      : () {
                          setState(() => _rows.remove(row));
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => row.dispose(),
                          );
                        },
                  icon: const Icon(Icons.remove_circle_outline),
                ),
              ],
            ),
            if (needed != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  '${needed.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '')} g needed',
                ),
              ),
            DropdownButtonFormField<String>(
              initialValue: ingredient == null ? null : row.ingredientId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Ingredient'),
              items: [
                for (final item in _ingredients)
                  DropdownMenuItem(
                    value: item['id'] as String,
                    child: Text(
                      item['name'] as String,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              validator: (id) => id == null ? 'Choose an ingredient.' : null,
              onChanged: !editable
                  ? null
                  : (id) {
                      setState(() {
                        row.ingredientId = id;
                        _prefillCost(row, _ingredient(id));
                      });
                    },
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: row.quantity,
              enabled: editable,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Received quantity (g)',
              ),
              validator: (value) =>
                  _numberError(value, 3, 100000000000, positive: true),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: row.cost,
              enabled: editable,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Batch cost (MYR/kg)',
              ),
              validator: (value) => _numberError(value, 2, 10000000000),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: row.received,
              enabled: editable,
              keyboardType: TextInputType.datetime,
              decoration: const InputDecoration(
                labelText: 'Received date (YYYY-MM-DD)',
              ),
              onChanged: (value) {
                final date = parseReceiptDate(value.trim());
                if (date != null && !row.expiryEdited) {
                  row.expiry.text = suggestReceiptExpiry(date);
                }
              },
              validator: (value) {
                final date = parseReceiptDate(value?.trim() ?? '');
                return date == null ||
                        date.isAfter(DateTime.parse(widget.today))
                    ? 'Enter a valid date on or before today.'
                    : null;
              },
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: row.expiry,
              enabled: editable,
              keyboardType: TextInputType.datetime,
              decoration: const InputDecoration(
                labelText: 'Expiry date (YYYY-MM-DD)',
              ),
              onChanged: (_) => row.expiryEdited = true,
              validator: (value) {
                final date = parseReceiptDate(value?.trim() ?? '');
                return date == null ||
                        !date.isAfter(DateTime.parse(widget.today))
                    ? 'Enter a valid expiry date after today.'
                    : null;
              },
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: row.source,
              enabled: editable,
              decoration: const InputDecoration(
                labelText: 'Supplier/source (optional)',
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editable = !_saving && _unconfirmedSubmission == null;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Record multiple batches')),
        body: SafeArea(
          child: Form(
            key: _form,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_loading) const LinearProgressIndicator(),
                  if (_loadFailed)
                    TextButton(
                      onPressed: _load,
                      child: const Text('Retry loading ingredients'),
                    ),
                  if (!_loading && !_loadFailed && _ingredients.isEmpty)
                    const Text('No active ingredients are available.'),
                  if (_ingredients.isNotEmpty) ...[
                    const Text(receiptPackageReminder),
                    const SizedBox(height: 12),
                    for (var index = 0; index < _rows.length; index++)
                      _batchFields(_rows[index], index, editable),
                    if (_rows.length < 50 && editable)
                      TextButton.icon(
                        onPressed: () => setState(
                          () => _rows.add(_ReceiptRow(widget.today)),
                        ),
                        icon: const Icon(Icons.add),
                        label: const Text('Add batch'),
                      ),
                  ],
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (_ingredients.isNotEmpty)
                    FilledButton(
                      onPressed: _saving || _rows.isEmpty || _rows.length > 50
                          ? null
                          : _save,
                      child: Text(
                        _saving
                            ? 'Saving…'
                            : _unconfirmedSubmission != null
                            ? 'Retry save'
                            : 'Save batches',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
