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
    this.onAttemptResult,
    super.key,
  });
  final ModelManagementGateway gateway;
  final List<TrainingCategory> categories;
  final String? initialCategoryId;
  final ValueChanged<String?>? onCategorySelected;
  final void Function(String, String?)? onAttemptResult;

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
        title: const Text('Start model training?'),
        content: Text(
          'Train Random Forest and Linear Regression trial versions for '
          '${category.name}. Evaluate them before activation.',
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
      widget.onAttemptResult?.call(category.id, null);
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      final message = error is ApiException
          ? error.message
          : 'Training failed. Please try again.';
      widget.onAttemptResult?.call(category.id, message);
      if (mounted) {
        setState(() => _error = message);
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
                'Train a prediction model',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Training creates trial versions for testing before activation.',
              ),
              const SizedBox(height: 20),
              LayoutBuilder(
                builder: (context, constraints) => DropdownMenu<String>(
                  key: ValueKey(_categoryId),
                  width: constraints.maxWidth,
                  enableFilter: true,
                  requestFocusOnTap: true,
                  label: const Text('Bread category'),
                  initialSelection: _categoryId,
                  dropdownMenuEntries: [
                    for (final item in widget.categories)
                      DropdownMenuEntry(value: item.id, label: item.name),
                  ],
                  onSelected: _saving
                      ? null
                      : (value) {
                          setState(() {
                            _categoryId = value;
                            _error = null;
                          });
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
                      : eligible < 30
                      ? 'Collecting sales history · $eligible of 30 eligible sales days'
                      : category.trainingEligible == true
                      ? 'Ready to train · $eligible eligible sales days'
                      : '$eligible eligible sales days',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                if (eligible != null && eligible < 30)
                  Text('${30 - eligible} more eligible sales days needed.'),
                if (category.trainingBlocker case final blocker?) Text(blocker),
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
                      title: const Text('Sales data used'),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _detail(
                          'Available history',
                          '${category.historyStart ?? 'N/A'} '
                              'to ${category.historyEnd ?? 'N/A'}',
                        ),
                        _detail(
                          'Training period',
                          '${category.fitStart ?? 'N/A'} to '
                              '${category.fitEnd ?? 'N/A'} '
                              '(${category.fitObservationCount ?? 'N/A'} observations)',
                        ),
                        _detail(
                          'Testing period',
                          '${category.holdoutStart ?? 'N/A'} '
                              'to ${category.holdoutEnd ?? 'N/A'} '
                              '(${category.holdoutObservationCount ?? 'N/A'} observations)',
                        ),
                        _detail(
                          'Actual transactions',
                          '${category.originCounts?['ACTUAL_TRANSACTION'] ?? 0}',
                        ),
                        _detail(
                          'Imported sales history',
                          '${category.originCounts?['IMPORTED_HISTORICAL'] ?? 0}',
                        ),
                        _detail(
                          'Simulated sales',
                          '${category.originCounts?['SIMULATION_GENERATED'] ?? 0}',
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                const Text('Needs attention'),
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
                        category.trainingEligible != false &&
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
                label: Text(
                  _error == null ? 'Start training' : 'Retry training',
                ),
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
