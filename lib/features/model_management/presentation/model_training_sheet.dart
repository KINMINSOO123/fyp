import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../data/model_management_service.dart';
import '../domain/model_review.dart';

class ModelTrainingSheet extends StatefulWidget {
  const ModelTrainingSheet({
    required this.gateway,
    required this.categories,
    this.initialCategoryId,
    this.onCategorySelected,
    super.key,
  });
  final ModelManagementGateway gateway;
  final List<TrainingCategory> categories;
  final String? initialCategoryId;
  final ValueChanged<String?>? onCategorySelected;

  @override
  State<ModelTrainingSheet> createState() => _ModelTrainingSheetState();
}

class _ModelTrainingSheetState extends State<ModelTrainingSheet> {
  String? _categoryId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _categoryId = widget.initialCategoryId;
  }

  Future<void> _train(TrainingCategory category) async {
    if (_saving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Train candidate models?'),
        content: Text(
          'Train Random Forest and Linear Regression candidates for '
          '${category.name}. Training does not activate either model.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Train'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.gateway.train(category.id);
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Training failed. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.categories
        .where((item) => item.id == _categoryId)
        .firstOrNull;
    final eligible = category?.eligibleHistoryDays;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: 0.88,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Train models',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Creates RF and LR candidates. Evaluation and activation '
                'are separate actions.',
              ),
              const SizedBox(height: 20),
              LayoutBuilder(
                builder: (context, constraints) => DropdownMenu<String>(
                  key: ValueKey(_categoryId),
                  width: constraints.maxWidth,
                  enableFilter: true,
                  requestFocusOnTap: true,
                  label: const Text('Active category to train'),
                  initialSelection: _categoryId,
                  dropdownMenuEntries: [
                    for (final item in widget.categories)
                      DropdownMenuEntry(value: item.id, label: item.name),
                  ],
                  onSelected: _saving
                      ? null
                      : (value) {
                          setState(() => _categoryId = value);
                          widget.onCategorySelected?.call(value);
                        },
                ),
              ),
              const SizedBox(height: 16),
              if (category == null)
                const Text('Select an active category to check readiness.'),
              if (category != null) ...[
                Text(
                  eligible == null
                      ? 'Readiness unavailable'
                      : '$eligible eligible historical days',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  eligible == null
                      ? 'The server checks eligibility when training.'
                      : eligible < 30
                      ? 'At least 30 eligible days are required.'
                      : 'Minimum history requirement met.',
                ),
                const SizedBox(height: 12),
                Card(
                  color: Colors.white,
                  child: Theme(
                    data: Theme.of(
                      context,
                    ).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      shape: const Border(),
                      collapsedShape: const Border(),
                      title: const Text('Data and provenance'),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _detail(
                          'Available history',
                          '${category.historyStart ?? 'N/A'} '
                              'to ${category.historyEnd ?? 'N/A'}',
                        ),
                        _detail(
                          'Fitting data',
                          '${category.fitStart ?? 'N/A'} to '
                              '${category.fitEnd ?? 'N/A'} '
                              '(${category.fitObservationCount ?? 'N/A'} observations)',
                        ),
                        _detail(
                          'Reserved holdout',
                          '${category.holdoutStart ?? 'N/A'} '
                              'to ${category.holdoutEnd ?? 'N/A'} '
                              '(${category.holdoutObservationCount ?? 'N/A'} observations)',
                        ),
                        _detail(
                          'Actual transactions',
                          '${category.originCounts?['ACTUAL_TRANSACTION'] ?? 0}',
                        ),
                        _detail(
                          'Imported history',
                          '${category.originCounts?['IMPORTED_HISTORICAL'] ?? 0}',
                        ),
                        _detail(
                          'Simulated operations',
                          '${category.originCounts?['SIMULATION_GENERATED'] ?? 0}',
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed:
                    category != null &&
                        !_saving &&
                        (eligible == null || eligible >= 30)
                    ? () => _train(category)
                    : null,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.model_training),
                label: const Text('Train candidates'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Text('$label: $value', textAlign: TextAlign.left),
  );
}
