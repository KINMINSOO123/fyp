import 'package:flutter/material.dart';

import '../../pos_simulation/data/pos_simulation_service.dart';
import '../data/inventory_admin_service.dart';
import '../domain/expiring_batches.dart';

class StockExpiryScreen extends StatefulWidget {
  const StockExpiryScreen({
    this.expiringSoon = false,
    this.gateway,
    this.bakeryToday,
    super.key,
  });
  final bool expiringSoon;
  final InventoryAdminGateway? gateway;
  final Future<String> Function()? bakeryToday;

  @override
  State<StockExpiryScreen> createState() => _StockExpiryScreenState();
}

class _StockExpiryScreenState extends State<StockExpiryScreen> {
  late final InventoryAdminGateway _gateway;
  PosSimulationService? _dateService;
  final _search = TextEditingController();
  late bool _soonOnly;
  bool _loading = true;
  String? _error;
  String? _today;
  List<Map<String, dynamic>> _ingredients = [];
  List<Map<String, dynamic>> _batches = [];

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? InventoryAdminService();
    _soonOnly = widget.expiringSoon;
    if (widget.bakeryToday == null) _dateService = PosSimulationService();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _dateService?.close();
    if (widget.gateway == null) (_gateway as InventoryAdminService).close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final today =
          await (widget.bakeryToday?.call() ?? _dateService!.getBakeryToday());
      final ingredients = await _gateway.ingredients();
      final batches = <Map<String, dynamic>>[];
      for (var page = 1; ; page++) {
        final rows = await _gateway.batches(page);
        batches.addAll(rows);
        if (rows.length < 50) break;
      }
      batches.sort(compareFefoBatches);
      if (!mounted) return;
      setState(() {
        _today = today;
        _ingredients = ingredients;
        _batches = batches;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Stock could not load.';
          _loading = false;
        });
      }
    }
  }

  String _grams(num value) {
    final grams = value >= 1000 ? value / 1000 : value;
    final unit = value >= 1000 ? 'kg' : 'g';
    final text = grams.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
    return '$text $unit';
  }

  String _date(String raw) {
    final date = DateTime.tryParse(raw);
    if (date == null) return raw;
    const months = [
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
    return '${date.day} ${months[date.month - 1]} ${date.year}';
  }

  List<Map<String, dynamic>> _usable(Map<String, dynamic> ingredient) =>
      _batches
          .where(
            (batch) =>
                batch['ingredientId'] == ingredient['id'] &&
                batchUsableToday(
                  batch,
                  _today!,
                  ingredient['isActive'] == true,
                ),
          )
          .toList();

  Future<void> _recipes(Map<String, dynamic> ingredient) async {
    try {
      final names = <String>[];
      for (final category in await _gateway.categories()) {
        if (category['isActive'] != true) continue;
        final rows = await _gateway.recipe(category['id'] as String);
        if (rows.any((row) => row['ingredientId'] == ingredient['id'])) {
          names.add(category['name'] as String);
        }
      }
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recipes · ${ingredient['name']}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  if (names.isEmpty)
                    const Text('No active recipes use this ingredient.'),
                  for (final name in names)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Text(name),
                    ),
                  const SizedBox(height: 12),
                  const Text('Check demand before producing.'),
                ],
              ),
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Recipes could not load. Try again.')),
        );
      }
    }
  }

  Widget _batchRow(Map<String, dynamic> batch, int index) {
    final days = expiryDaysRemaining(batch, _today!, true);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 13,
            child: Text('$index', style: const TextStyle(fontSize: 12)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  index == 1 ? 'Use first' : 'Use next',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                Text(
                  '${_grams(batch['remainingQuantityGrams'] as num)} remaining · ${_date(batch['expiryDate'] as String)}',
                ),
                if (days != null)
                  Text(
                    days < 2 ? expiryUrgency(days) : 'In $days days',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.tertiary,
                    ),
                  ),
              ],
            ),
          ),
          const Icon(Icons.inventory_2_outlined, size: 18),
        ],
      ),
    );
  }

  Widget _ingredientCard(Map<String, dynamic> ingredient) {
    final usable = _usable(ingredient);
    final unavailable = _batches
        .where(
          (batch) =>
              batch['ingredientId'] == ingredient['id'] &&
              !usable.contains(batch),
        )
        .toList();
    final soon = usable
        .where((batch) => expiryDaysRemaining(batch, _today!, true) != null)
        .length;
    final total = usable.fold<num>(
      0,
      (sum, batch) => sum + (batch['remainingQuantityGrams'] as num),
    );
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.bakery_dining_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ingredient['name'] as String,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Usable stock · ${_grams(total)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (soon > 0)
              Text(
                '$soon expiring soon',
                style: TextStyle(color: Theme.of(context).colorScheme.tertiary),
              ),
            const SizedBox(height: 5),
            if (usable.isEmpty)
              const Text('No usable stock')
            else
              _batchRow(usable.first, 1),
            ExpansionTile(
              title: const Text('View batches'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              children: [
                for (var i = 1; i < usable.length; i++)
                  _batchRow(usable[i], i + 1),
                if (usable.length == 1)
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('No more usable batches'),
                  ),
              ],
            ),
            if (unavailable.isNotEmpty)
              ExpansionTile(
                title: Text('Unavailable · ${unavailable.length}'),
                tilePadding: EdgeInsets.zero,
                shape: const Border(),
                collapsedShape: const Border(),
                children: [
                  for (final batch in unavailable)
                    ListTile(
                      dense: true,
                      title: Text(
                        '${_grams(batch['remainingQuantityGrams'] as num)} remaining',
                      ),
                      subtitle: Text(
                        'Expiry ${_date(batch['expiryDate'] as String)}',
                      ),
                    ),
                ],
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _recipes(ingredient),
                icon: const Icon(Icons.menu_book_outlined),
                label: const Text('View recipes'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final visible = _today == null
        ? <Map<String, dynamic>>[]
        : _ingredients.where((ingredient) {
            if (!(ingredient['name'] as String).toLowerCase().contains(query)) {
              return false;
            }
            return !_soonOnly ||
                _usable(ingredient).any(
                  (batch) => expiryDaysRemaining(batch, _today!, true) != null,
                );
          }).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock & Expiry'),
        actions: [
          IconButton(
            onPressed: _load,
            tooltip: 'Refresh stock',
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => const AlertDialog(
                content: Text('Batches expiring earliest are used first.'),
              ),
            ),
            tooltip: 'FEFO order',
            icon: const Icon(Icons.info_outline),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                12,
                12,
                12,
                24 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              children: [
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Search ingredients',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _search.clear();
                              setState(() {});
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: !_soonOnly,
                      onSelected: (_) => setState(() => _soonOnly = false),
                    ),
                    ChoiceChip(
                      label: const Text('Expiring soon'),
                      selected: _soonOnly,
                      onSelected: (_) => setState(() => _soonOnly = true),
                    ),
                  ],
                ),
                Text('${visible.length} ingredients'),
                if (visible.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No matching ingredients.'),
                  ),
                for (final ingredient in visible) _ingredientCard(ingredient),
              ],
            ),
    );
  }
}
