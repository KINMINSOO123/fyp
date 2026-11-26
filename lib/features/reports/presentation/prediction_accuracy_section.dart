import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../data/report_service.dart';
import '../domain/prediction_accuracy.dart';
import 'report_quantity_chart.dart';

class PredictionAccuracySection extends StatefulWidget {
  const PredictionAccuracySection({
    required this.gateway,
    required this.filters,
    required this.fullHistory,
    required this.refreshVersion,
    super.key,
  });

  final ReportGateway gateway;
  final Map<String, String> filters;
  final bool fullHistory;
  final int refreshVersion;

  @override
  State<PredictionAccuracySection> createState() =>
      _PredictionAccuracySectionState();
}

class _PredictionAccuracySectionState extends State<PredictionAccuracySection> {
  late Future<Object> _request;

  @override
  void initState() {
    super.initState();
    _request = _load();
  }

  @override
  void didUpdateWidget(covariant PredictionAccuracySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshVersion != widget.refreshVersion ||
        oldWidget.fullHistory != widget.fullHistory ||
        oldWidget.filters.length != widget.filters.length ||
        oldWidget.filters.entries.any(
          (entry) => widget.filters[entry.key] != entry.value,
        )) {
      _request = _load();
    }
  }

  Future<Object> _load() => widget.fullHistory
      ? widget.gateway.getAccuracyHistory(widget.filters['breadCategoryId'])
      : widget.gateway.getAccuracy(widget.filters);

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Average forecast error',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'About average forecast error',
                icon: const Icon(Icons.info_outline),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Average forecast error'),
                    content: const Text(
                      'This measures how far forecasts were from simulated customer demand. Lower is better.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          FutureBuilder<Object>(
            future: _request,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              if (snapshot.hasError) {
                final error = snapshot.error;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      error is ApiException
                          ? error.message
                          : 'Unable to load prediction accuracy.',
                    ),
                    TextButton(
                      onPressed: () => setState(() => _request = _load()),
                      child: const Text('Retry'),
                    ),
                  ],
                );
              }
              final result = snapshot.requireData;
              return result is AccuracyComparison
                  ? _PeriodComparison(comparison: result)
                  : _MonthlyAccuracyChart(
                      months: result as List<AccuracySample>,
                    );
            },
          ),
        ],
      ),
    ),
  );
}

const _noMatches = 'No matching forecast and sales simulation records';

String _metric(double value) =>
    value > 0 && value < .005 ? '<0.01' : value.toStringAsFixed(2);

class _PeriodComparison extends StatelessWidget {
  const _PeriodComparison({required this.comparison});

  final AccuracyComparison comparison;

  String? get _change {
    final selected = comparison.selected.mae;
    final previous = comparison.previous.mae;
    if (selected == null || previous == null) return null;
    final delta = selected - previous;
    if (delta == 0) return 'No change';
    final label = delta < 0 ? '↓ Lower error' : '↑ Higher error';
    if (previous == 0) return '$label · +${_metric(delta)} units';
    final sign = delta < 0 ? '−' : '+';
    return '$label · $sign${_metric(delta.abs() / previous * 100)}%';
  }

  @override
  Widget build(BuildContext context) {
    final change = _change;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _period(context, 'Selected period', comparison.selected),
        const Divider(),
        _period(context, 'Previous period', comparison.previous),
        if (change != null) ...[
          const SizedBox(height: 12),
          Text(change, style: Theme.of(context).textTheme.titleSmall),
        ],
      ],
    );
  }

  Widget _period(BuildContext context, String label, AccuracySample value) {
    final end = value.toDate!;
    final dates = value.fromDate == end
        ? shortReportDate(end)
        : '${shortReportDate(value.fromDate)} – ${shortReportDate(end)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          Text(dates, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Text(
            value.mae == null ? _noMatches : '${_metric(value.mae!)} units MAE',
          ),
          Text(
            '${value.sampleCount} ${value.sampleCount == 1 ? 'sample' : 'samples'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _MonthlyAccuracyChart extends StatelessWidget {
  const _MonthlyAccuracyChart({required this.months});

  final List<AccuracySample> months;

  @override
  Widget build(BuildContext context) {
    if (months.isEmpty) return const Text(_noMatches);
    final theme = Theme.of(context);
    final largest = months.fold<double>(
      0,
      (max, month) => math.max(max, month.mae ?? 0),
    );
    final step = math.max(1, (largest / 2).ceil());
    final ceiling = step * 2;
    const plotHeight = 140.0;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'MAE (units)',
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurface,
          ),
        ),
        if (months.every((month) => month.mae == null)) const Text(_noMatches),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: plotHeight,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final value in [ceiling, step, 0])
                    Text('$value', style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final month in months)
                      SizedBox(
                        width: 88 * math.max(1, scale),
                        child: _month(context, month, plotHeight, ceiling),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _month(
    BuildContext context,
    AccuracySample month,
    double plotHeight,
    num ceiling,
  ) {
    final theme = Theme.of(context);
    final date = DateTime.parse(month.fromDate);
    final label = MaterialLocalizations.of(
      context,
    ).formatShortMonthDay(date).replaceFirst(RegExp(r'^\d+\s+|\s+\d+$'), '');
    final mae = month.mae;
    return Column(
      children: [
        Container(
          height: plotHeight,
          alignment: Alignment.bottomCenter,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
          ),
          child: mae == null
              ? const SizedBox.shrink()
              : Tooltip(
                  message: '${_metric(mae)} units MAE',
                  child: Container(
                    height: math.max(2, (plotHeight - 1) * mae / ceiling),
                    width: 24,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(4),
                      ),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 4),
        Text(
          '$label ${date.year}',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
        Text(mae == null ? '—' : _metric(mae)),
        Text(
          '${month.sampleCount} ${month.sampleCount == 1 ? 'sample' : 'samples'}',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
