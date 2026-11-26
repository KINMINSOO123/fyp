import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/report_service.dart';
import '../domain/report_models.dart';
import 'report_quantity_chart.dart';

typedef WasteRange = ({String from, String to});

String _iso(DateTime date) => date.toIso8601String().substring(0, 10);
DateTime _utc(String iso) => DateTime.parse('${iso}T00:00:00Z');

({WasteRange selected, WasteRange previous}) wasteComparisonRanges(
  String period,
  ReportFilters filters,
  String today,
) {
  final start = _utc(filters.fromDate);
  if (period == 'MONTH') {
    final previousStart = DateTime.utc(start.year, start.month - 1);
    final previousLast = DateTime.utc(start.year, start.month, 0);
    final now = _utc(today);
    final current = start.year == now.year && start.month == now.month;
    final elapsed = math.min(now.day, previousLast.day);
    return (
      selected: (
        from: filters.fromDate,
        to: current
            ? _iso(DateTime.utc(start.year, start.month, elapsed))
            : filters.toDate,
      ),
      previous: (
        from: _iso(previousStart),
        to: current
            ? _iso(
                DateTime.utc(previousStart.year, previousStart.month, elapsed),
              )
            : _iso(previousLast),
      ),
    );
  }

  final end = filters.toDate.compareTo(today) > 0 ? today : filters.toDate;
  final offset = Duration(days: period == 'WEEK' ? 7 : 1);
  return (
    selected: (from: filters.fromDate, to: end),
    previous: (
      from: _iso(start.subtract(offset)),
      to: _iso(_utc(end).subtract(offset)),
    ),
  );
}

String wasteChange(int previous, int selected) {
  final change = selected - previous;
  if (change == 0) return 'No change';
  if (previous == 0) {
    return '↑ ${change.abs()} more ${change == 1 ? 'unit' : 'units'} discarded';
  }
  final percent = (change.abs() / previous * 100).toStringAsFixed(1);
  return change < 0 ? '↓ $percent% less waste' : '↑ $percent% more waste';
}

class WasteComparison extends StatefulWidget {
  const WasteComparison({
    required this.gateway,
    required this.report,
    required this.period,
    required this.today,
    super.key,
  });

  final ReportGateway gateway;
  final BakeryReport report;
  final String period, today;

  @override
  State<WasteComparison> createState() => _WasteComparisonState();
}

class _WasteComparisonState extends State<WasteComparison> {
  late Future<({int? previous, int? selected})> _request;

  @override
  void initState() {
    super.initState();
    _request = _load();
  }

  @override
  void didUpdateWidget(covariant WasteComparison oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.report != oldWidget.report ||
        widget.period != oldWidget.period ||
        widget.today != oldWidget.today) {
      _request = _load();
    }
  }

  Future<({int? previous, int? selected})> _load() async {
    final current = widget.report;
    final filters = current.filters;
    final ranges = wasteComparisonRanges(widget.period, filters, widget.today);
    int? units(BakeryReport report) =>
        report.rows.isEmpty ? null : report.totals.wasted.toInt();
    Future<int?> read(WasteRange range) async {
      if (range.from == filters.fromDate && range.to == filters.toDate) {
        return units(current);
      }
      return units(
        await widget.gateway.get({
          'period': 'CUSTOM',
          'fromDate': range.from,
          'toDate': range.to,
          'breadCategoryId': ?filters.breadCategoryId,
        }),
      );
    }

    final values = await Future.wait([
      read(ranges.previous),
      read(ranges.selected),
    ]);
    return (previous: values[0], selected: values[1]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ranges = wasteComparisonRanges(
      widget.period,
      widget.report.filters,
      widget.today,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: FutureBuilder(
          future: _request,
          builder: (context, snapshot) {
            final ready = snapshot.connectionState == ConnectionState.done;
            final previous = ready ? snapshot.data?.previous : null;
            final selected = ready ? snapshot.data?.selected : null;
            final maximum = math.max(1, math.max(previous ?? 0, selected ?? 0));
            final change = previous == null || selected == null
                ? null
                : wasteChange(previous, selected);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Text(
                      'Waste Comparison',
                      style: theme.textTheme.titleMedium,
                    ),
                    if (change != null)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Text(
                            change,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (!ready)
                  const LinearProgressIndicator()
                else if (snapshot.hasError) ...[
                  const Text('Comparison unavailable.'),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() => _request = _load()),
                      child: const Text('Retry'),
                    ),
                  ),
                ] else ...[
                  _row(
                    context,
                    'Previous period',
                    ranges.previous,
                    previous,
                    maximum,
                    colors.outline,
                  ),
                  const SizedBox(height: 12),
                  _row(
                    context,
                    'Selected period',
                    ranges.selected,
                    selected,
                    maximum,
                    colors.secondary,
                    soFar:
                        selected != null && ranges.selected.to == widget.today,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    WasteRange range,
    int? units,
    int maximum,
    Color color, {
    bool soFar = false,
  }) {
    final theme = Theme.of(context);
    final from = shortReportDate(range.from);
    final to = shortReportDate(range.to);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          runSpacing: 2,
          children: [
            Text(
              soFar ? '$label · So far' : label,
              style: theme.textTheme.titleSmall,
            ),
            Text(
              units == null ? 'No data' : '$units units discarded',
              style: theme.textTheme.titleSmall,
            ),
          ],
        ),
        Text(
          from == to ? from : '$from – $to',
          style: theme.textTheme.bodySmall,
        ),
        if (units != null) ...[
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: units / maximum,
              minHeight: 8,
              color: color,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              semanticsLabel: '$label discarded bread',
              semanticsValue: '$units units',
            ),
          ),
        ],
      ],
    );
  }
}
