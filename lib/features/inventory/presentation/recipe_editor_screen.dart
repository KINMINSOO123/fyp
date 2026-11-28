import 'package:flutter/material.dart';

class RecipeEditorScreen extends StatefulWidget {
  const RecipeEditorScreen({
    required this.categoryName,
    required this.ingredients,
    required this.current,
    super.key,
  });
  final String categoryName;
  final List<Map<String, dynamic>> ingredients;
  final List<Map<String, dynamic>> current;

  @override
  State<RecipeEditorScreen> createState() => _RecipeEditorScreenState();
}

class _RecipeRow {
  _RecipeRow(this.ingredientId, String grams)
    : controller = TextEditingController(text: grams);
  String? ingredientId;
  final TextEditingController controller;
}

class _RecipeEditorScreenState extends State<RecipeEditorScreen> {
  final _rows = <_RecipeRow>[];

  @override
  void initState() {
    super.initState();
    for (final item in widget.current) {
      _rows.add(
        _RecipeRow(item['ingredientId'] as String, '${item['gramsPerUnit']}'),
      );
    }
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.controller.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseIngredient(_RecipeRow row) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (sheetContext) {
        var query = '';
        return StatefulBuilder(
          builder: (context, refresh) {
            final matches = widget.ingredients
                .where(
                  (item) => (item['name'] as String).toLowerCase().contains(
                    query.toLowerCase(),
                  ),
                )
                .toList();
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  MediaQuery.viewInsetsOf(sheetContext).bottom + 16,
                ),
                child: SizedBox(
                  height: MediaQuery.sizeOf(sheetContext).height * 0.6,
                  child: Column(
                    children: [
                      TextField(
                        autofocus: true,
                        decoration: const InputDecoration(
                          labelText: 'Search ingredient',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (value) => refresh(() => query = value),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: matches.isEmpty
                            ? const Center(
                                child: Text('No matching ingredients'),
                              )
                            : ListView.builder(
                                itemCount: matches.length,
                                itemBuilder: (context, index) {
                                  final item = matches[index];
                                  return ListTile(
                                    title: Text(
                                      item['name'] as String,
                                      softWrap: true,
                                    ),
                                    subtitle: item['isActive'] == true
                                        ? null
                                        : const Text('Inactive'),
                                    onTap: () => Navigator.pop(
                                      sheetContext,
                                      item['id'] as String,
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    if (selected != null && mounted && _rows.contains(row)) {
      setState(() => row.ingredientId = selected);
    }
  }

  void _save() {
    final items = <Map<String, dynamic>>[];
    for (final row in _rows) {
      final grams = double.tryParse(row.controller.text.trim());
      if (row.ingredientId == null ||
          grams == null ||
          grams <= 0 ||
          !grams.isFinite) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Choose an ingredient and positive grams per bread.'),
          ),
        );
        return;
      }
      items.add({'ingredientId': row.ingredientId, 'gramsPerUnit': grams});
    }
    if (items.isEmpty ||
        items.map((item) => item['ingredientId']).toSet().length !=
            items.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one unique ingredient.')),
      );
      return;
    }
    Navigator.pop(context, items);
  }

  void _removeRow(_RecipeRow row) {
    setState(() => _rows.remove(row));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => row.controller.dispose(),
    );
  }

  Widget _ingredientRow(_RecipeRow row) {
    final name =
        widget.ingredients
            .where((item) => item['id'] == row.ingredientId)
            .map((item) => item['name'] as String)
            .firstOrNull ??
        'Choose ingredient';
    return Padding(
      key: ObjectKey(row),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton(
                  style: TextButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  onPressed: () => _chooseIngredient(row),
                  child: Text(name, textAlign: TextAlign.start),
                ),
                TextButton(
                  onPressed: () => _removeRow(row),
                  child: const Text('Remove'),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 104,
            child: Semantics(
              label: 'Amount for $name in grams',
              child: TextField(
                controller: row.controller,
                textAlign: TextAlign.end,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                  suffixText: 'g',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${widget.categoryName} recipe')),
    body: SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Amounts per bun',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (_rows.isNotEmpty)
                  Card(
                    child: Column(
                      children: [
                        for (var index = 0; index < _rows.length; index++) ...[
                          if (index > 0)
                            Divider(
                              height: 1,
                              indent: 12,
                              endIndent: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.outlineVariant,
                            ),
                          _ingredientRow(_rows[index]),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () =>
                      setState(() => _rows.add(_RecipeRow(null, ''))),
                  icon: const Icon(Icons.add),
                  label: const Text('Add ingredient'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              onPressed: _save,
              child: const Text('Save recipe'),
            ),
          ),
        ],
      ),
    ),
  );
}
