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
    if (selected != null && mounted) {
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${widget.categoryName} recipe')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (var index = 0; index < _rows.length; index++)
            Card(
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Ingredient ${index + 1}',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _chooseIngredient(_rows[index]),
                      icon: const Icon(Icons.search),
                      label: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          widget.ingredients
                                  .where(
                                    (item) =>
                                        item['id'] == _rows[index].ingredientId,
                                  )
                                  .map((item) => item['name'] as String)
                                  .firstOrNull ??
                              'Choose ingredient',
                          softWrap: true,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _rows[index].controller,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Quantity',
                              suffixText: 'g per bread',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: () => setState(() {
                            _rows.removeAt(index).controller.dispose();
                          }),
                          tooltip: 'Remove ingredient',
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => setState(() => _rows.add(_RecipeRow(null, ''))),
            icon: const Icon(Icons.add),
            label: const Text('Add ingredient'),
          ),
          const SizedBox(height: 24),
        ],
      ),
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton(onPressed: _save, child: const Text('Save recipe')),
      ),
    ),
  );
}
