import 'package:flutter/material.dart';

import '../domain/report_models.dart';

class PlanningComparisonSection extends StatelessWidget {
  const PlanningComparisonSection({required this.comparison, super.key});
  final PlanningComparison? comparison;

  @override
  Widget build(BuildContext context) {
    final data = comparison;
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Historical planning comparison',
            style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (data == null)
            const Text('Comparison unavailable for this report.')
          else if (data.status == 'NO_MATCH')
            const Text('No matching model-based category dates with earlier history.')
          else ...[
            Text('${data.pairs} matched category-days'),
            const SizedBox(height: 10),
            _row('Surplus', data.meanSurplus, data.modelSurplus),
            _row('Lost sales', data.meanLostSales, data.modelLostSales),
            const SizedBox(height: 6),
            Text(_summary(data), style: Theme.of(context).textTheme.bodyMedium),
          ],
          if (data != null)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              shape: const Border(), collapsedShape: const Border(),
              title: const Text('Details'),
              children: [
                Align(alignment: Alignment.centerLeft,
                  child: Text('Same saved category-date pairs. Each plan makes its predicted quantity; demand is sold + lost sales. Hypothetical surplus and lost sales are compared without changing saved production or allocations. Surplus is not discarded bread.')),
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft,
                  child: Text('${data.categories} categories · ${data.demandUnits} demand units · ${data.importedProxyPairs} pairs use earlier imported sales as a demand proxy.')),
                const SizedBox(height: 8),
                const Align(alignment: Alignment.centerLeft,
                  child: Text('Only saved next-day demand-target Random Forest predictions are included. The historical mean uses validated observations strictly before each target date. Results use simulated operations where present.')),
              ],
            ),
        ]),
      ),
    );
  }

  Widget _row(String label, int mean, int model) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(children: [
      Expanded(child: Text(label)),
      Expanded(child: Text('Mean $mean', textAlign: TextAlign.right)),
      const SizedBox(width: 8),
      Expanded(child: Text('Model $model', textAlign: TextAlign.right)),
    ]),
  );

  String _summary(PlanningComparison data) {
    final surplusChange = data.meanSurplus - data.modelSurplus;
    final lostChange = data.modelLostSales - data.meanLostSales;
    final surplusText = surplusChange > 0
        ? '$surplusChange fewer surplus units'
        : surplusChange < 0
            ? '${-surplusChange} more surplus units'
            : 'Equal surplus';
    final lostText = lostChange > 0
        ? '$lostChange more lost sales'
        : lostChange < 0
            ? '${-lostChange} fewer lost sales'
            : 'equal lost sales';
    return 'Model plan: $surplusText; $lostText.';
  }
}
