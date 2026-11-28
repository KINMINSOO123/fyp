import 'dart:developer' as developer;

import 'package:flutter/material.dart';

import '../../../core/theme/bakery_theme.dart';
import '../data/inventory_admin_service.dart';
import '../domain/expiring_batches.dart';
import '../../profile/domain/user_profile.dart';
import 'inventory_admin_screen.dart';

class StockExpiryScreen extends StatefulWidget {
  const StockExpiryScreen({
    this.expiringSoon = false,
    this.role = UserRole.bakeryManager,
    this.gateway,
    this.onFindBatch,
    super.key,
  });
  final UserRole role;
  final VoidCallback? onFindBatch;
  final bool expiringSoon;
  final StockExpiryGateway? gateway;

  @override
  State<StockExpiryScreen> createState() => _StockExpiryScreenState();
}

class _IngredientRecipesSheet extends StatefulWidget {
  const _IngredientRecipesSheet({required this.name, required this.load});

  final String name;
  final Future<List<String>> Function() load;

  @override
  State<_IngredientRecipesSheet> createState() =>
      _IngredientRecipesSheetState();
}

class _IngredientRecipesSheetState extends State<_IngredientRecipesSheet> {
  late Future<List<String>> _request;

  @override
  void initState() {
    super.initState();
    _request = widget.load();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SizedBox(
      width: double.infinity,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Recipes · ${widget.name}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close recipes',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Flexible(
                child: FutureBuilder<List<String>>(
                  future: _request,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Text('Loading recipes…');
                    }
                    if (snapshot.hasError) {
                      return Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        children: [
                          const Text('Recipes could not load.'),
                          TextButton(
                            onPressed: () =>
                                setState(() => _request = widget.load()),
                            child: const Text('Retry'),
                          ),
                        ],
                      );
                    }
                    final names = snapshot.data!;
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (names.isEmpty)
                            const Text('No active recipes use this ingredient')
                          else ...[
                            for (final name in names)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 7,
                                ),
                                child: Text(name),
                              ),
                            const SizedBox(height: 8),
                            const Text('Check demand before producing.'),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _BatchPages extends StatefulWidget {
  const _BatchPages({
    required this.title,
    required this.emptyMessage,
    required this.fetch,
    required this.row,
    this.subtitle,
    this.history,
  });

  final String title;
  final String? subtitle;
  final String emptyMessage;
  final Future<List<Map<String, dynamic>>> Function(int page) fetch;
  final Widget Function(Map<String, dynamic> batch, int rank) row;
  final Widget Function()? history;

  @override
  State<_BatchPages> createState() => _BatchPagesState();
}

class _BatchPagesState extends State<_BatchPages> {
  final _items = <Map<String, dynamic>>[];
  int _nextPage = 1;
  bool _hasMore = true;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.fetch(_nextPage);
      if (!mounted) return;
      setState(() {
        _items.addAll(page);
        _nextPage++;
        _hasMore = page.length == 50;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: SafeArea(
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _items.length + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            if (widget.history case final history?) {
              return Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute<void>(builder: (_) => history())),
                  icon: const Icon(Icons.history),
                  label: const Text('View batch history'),
                ),
              );
            }
            return Text(
              widget.subtitle ?? '',
              style: Theme.of(context).textTheme.titleMedium,
            );
          }
          if (index <= _items.length) {
            return widget.row(_items[index - 1], index);
          }
          if (_loading) return const LinearProgressIndicator();
          if (_failed) {
            return OutlinedButton(
              onPressed: _load,
              child: const Text('Could not load batches. Retry'),
            );
          }
          if (_items.isEmpty) return Text(widget.emptyMessage);
          if (_hasMore) {
            return OutlinedButton(
              onPressed: _load,
              child: const Text('Load more batches'),
            );
          }
          return const SizedBox.shrink();
        },
      ),
    ),
  );
}

class _StockExpiryScreenState extends State<StockExpiryScreen> {
  late final StockExpiryGateway _gateway;

  final _search = TextEditingController();
  late bool _soonOnly;
  bool _loading = true;
  String? _error;
  String? _today;
  List<Map<String, dynamic>> _ingredients = [];

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? InventoryAdminService();
    _soonOnly = widget.expiringSoon;

    _load();
  }

  @override
  void dispose() {
    _search.dispose();

    if (widget.gateway == null) (_gateway as InventoryAdminService).close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final timer = Stopwatch()..start();
      final summary = await _gateway.stockExpiry();
      final ingredients = summary['items'] as List<Map<String, dynamic>>;
      developer.log(
        'Summary: ${ingredients.length} ingredients in ${timer.elapsedMilliseconds} ms',
        name: 'stock_expiry',
      );
      if (!mounted) return;
      setState(() {
        _today = summary['today'] as String;
        _ingredients = ingredients;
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
    final text = grams
        .toStringAsFixed(value >= 1000 ? 6 : 3)
        .replaceFirst(RegExp(r'\.?0+$'), '');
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

  Future<void> _recipes(Map<String, dynamic> ingredient) =>
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        useSafeArea: true,
        isScrollControlled: true,
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width),
        builder: (_) => _IngredientRecipesSheet(
          name: ingredient['name'] as String,
          load: () =>
              _gateway.recipesUsingIngredient(ingredient['id'] as String),
        ),
      );

  Widget _batchRow(Map<String, dynamic> batch, int index) {
    final days = expiryDaysRemaining(batch, _today!, true);
    final reference = batch['id'] as String;
    final shortReference = reference.split('-').first;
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
                  '${index == 1 ? 'Use first' : 'Use next'} · #$shortReference',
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

  void _openBatches(Map<String, dynamic> ingredient) {
    final id = ingredient['id'] as String;
    final name = ingredient['name'] as String;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _BatchPages(
          title: name,
          emptyMessage: 'No usable batches.',
          fetch: (page) async {
            final result = await _gateway.stockExpiry(
              ingredientId: id,
              page: page,
            );
            return result['items'] as List<Map<String, dynamic>>;
          },
          row: _batchRow,
          history: () => _BatchPages(
            title: 'Batch history',
            subtitle: name,
            emptyMessage: 'No recorded batches.',
            fetch: (page) => _gateway.ingredientHistory(id, page),
            row: (batch, _) => ListTile(
              title: Text(_historyStatus(batch)),
              subtitle: Text(
                'Received ${_date(batch['receivedDate'] as String)}\n'
                'Expiry ${_date(batch['expiryDate'] as String)}',
              ),
              trailing: Text(_grams(batch['remainingQuantityGrams'] as num)),
            ),
          ),
        ),
      ),
    );
  }

  String _historyStatus(Map<String, dynamic> batch) {
    final status = batch['status'] as String;
    if (status == 'DISCARDED') return 'Discarded';
    if (status == 'EXPIRED') return 'Expired';
    if (status == 'DEPLETED' || (batch['remainingQuantityGrams'] as num) <= 0) {
      return 'Used up';
    }
    if ((batch['expiryDate'] as String).compareTo(_today!) < 0) {
      return 'Expired';
    }
    if (status == 'ACTIVE') {
      return (batch['receivedDate'] as String).compareTo(_today!) > 0
          ? 'Not yet received'
          : 'Active';
    }
    return status[0].toUpperCase() +
        status.substring(1).toLowerCase().replaceAll('_', ' ');
  }

  Widget _ingredientCard(Map<String, dynamic> ingredient) {
    final first = ingredient['firstBatch'] as Map<String, dynamic>?;
    final soon = ingredient['expiringSoonCount'] as int;
    final total = ingredient['usableGrams'] as num;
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
            if (ingredient['expiredWithStock'] == true)
              const Text(
                'Expired stock remaining',
                style: TextStyle(
                  color: BakeryColors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (first == null)
              Text(ingredient['isActive'] == true ? 'Out of stock' : 'Inactive')
            else
              _batchRow(first, 1),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => _openBatches(ingredient),
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: const Text('View batches'),
                ),
                TextButton.icon(
                  onPressed: () => _recipes(ingredient),
                  icon: const Icon(Icons.menu_book_outlined),
                  label: const Text('View recipes'),
                ),
              ],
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
            return !_soonOnly || (ingredient['expiringSoonCount'] as int) > 0;
          }).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock & Expiry'),
        actions: [
          if (widget.onFindBatch case final findBatch?)
            PopupMenuButton<String>(
              tooltip: 'Stock & Expiry options',
              onSelected: (_) => findBatch(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'find', child: Text('Find batch')),
              ],
            ),
          if (widget.role == UserRole.bakeryManager)
            PopupMenuButton<String>(
              tooltip: 'Batch options',
              onSelected: (_) async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const InventoryAdminScreen(
                      role: UserRole.bakeryManager,
                      batchManagement: true,
                    ),
                  ),
                );
                if (mounted) await _load();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'manage', child: Text('Manage batches')),
              ],
            ),
          IconButton(
            onPressed: _loading ? null : _load,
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
                  TextButton(
                    onPressed: _loading ? null : _load,
                    child: const Text('Retry'),
                  ),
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
