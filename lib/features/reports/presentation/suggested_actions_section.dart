import 'package:flutter/material.dart';

import '../domain/report_models.dart';

class SuggestedActionsSection extends StatelessWidget {
  const SuggestedActionsSection({required this.result,
    this.title = 'Insights', super.key});
  final SuggestionResult result;
  final String title;

  @override
  Widget build(BuildContext context) {
    final message = switch (result.status) {
      'NO_COMPLETED_RESULTS' => 'No completed operations to review.',
      'INSUFFICIENT_HISTORY' =>
        'Fewer than 7 completed days per category for a production trend.',
      'MISSING_LOST_SALES' =>
        'Lost-sales information is missing for some completed results.',
      'NO_MATCH' => 'No insights match the selected results.',
      'NO_ACTIONS' => 'No insights from the selected results.',
      'UNAVAILABLE' => 'Insights are unavailable. Pull to refresh.',
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (message != null)
          Card(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(message),
            ),
          ),
        for (final action in result.actions)
          Card(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _icon(action.kind),
                        size: 21,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          action.title,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Text(action.evidence),
                  const SizedBox(height: 7),
                  OutlinedButton.icon(
                    onPressed: () => _showDetails(context, action),
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('View evidence'),
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 4),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    title: const Text('Why?'),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(action.why),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  IconData _icon(String kind) => switch (kind) {
    'PRODUCTION' => Icons.bakery_dining_outlined,
    'DONATION' => Icons.volunteer_activism_outlined,
    'DISPOSAL' => Icons.delete_outline,
    _ => Icons.balance_outlined,
  };

  void _showDetails(BuildContext context, SuggestedAction action) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            8,
            20,
            20 + MediaQuery.viewPaddingOf(sheetContext).bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.75,
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    action.title,
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text('Simulated completed operations'),
                  const SizedBox(height: 12),
                  for (final (label, value) in action.details)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: Text(label)),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(value, textAlign: TextAlign.right),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(action.why),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
