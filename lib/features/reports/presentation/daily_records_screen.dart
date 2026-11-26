import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../data/report_service.dart';
import '../domain/report_models.dart';
import 'report_quantity_chart.dart';

class DailyRecordsScreen extends StatefulWidget {
  const DailyRecordsScreen({
    required this.gateway,
    required this.filters,
    required this.categoryName,
    super.key,
  });

  final ReportGateway gateway;
  final ReportFilters filters;
  final String categoryName;

  @override
  State<DailyRecordsScreen> createState() => _DailyRecordsScreenState();
}

class _DailyRecordsScreenState extends State<DailyRecordsScreen> {
  final _scroll = ScrollController();
  late Future<DailyRecordsPage> _request;
  int _page = 1;

  @override
  void initState() {
    super.initState();
    _request = widget.gateway.getDailyRecords(widget.filters, page: _page);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showPage(int page) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _page = page;
      _request = widget.gateway.getDailyRecords(widget.filters, page: page);
    });
  }

  @override
  Widget build(BuildContext context) {
    final styles = Theme.of(context).textTheme;
    final from = shortReportDate(widget.filters.fromDate);
    final to = shortReportDate(widget.filters.toDate);
    return Scaffold(
      appBar: AppBar(title: const Text('Daily category records')),
      body: SafeArea(
        child: FutureBuilder<DailyRecordsPage>(
          future: _request,
          builder: (context, snapshot) {
            final page = snapshot.connectionState == ConnectionState.done
                ? snapshot.data
                : null;
            final byDate = <String, List<ReportRow>>{};
            for (final row in page?.rows ?? const <ReportRow>[]) {
              byDate.putIfAbsent(row.date, () => []).add(row);
            }
            final dates = byDate.keys.toList()..sort((a, b) => b.compareTo(a));
            return ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Text(
                  from == to ? from : '$from – $to',
                  style: styles.titleMedium,
                ),
                Text(widget.categoryName, style: styles.bodyMedium),
                const SizedBox(height: 12),
                if (snapshot.connectionState != ConnectionState.done)
                  const LinearProgressIndicator()
                else if (snapshot.hasError) ...[
                  Text(
                    snapshot.error is ApiException
                        ? (snapshot.error as ApiException).message
                        : 'Unable to load daily records.',
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => _showPage(_page),
                      child: const Text('Retry'),
                    ),
                  ),
                ] else ...[
                  if (dates.isEmpty)
                    const Text('No completed operations in this range.'),
                  for (final date in dates) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 4),
                      child: Text(
                        shortReportDate(date),
                        style: styles.titleSmall,
                      ),
                    ),
                    for (final row in byDate[date]!)
                      _DailyRecordTile(
                        key: ValueKey((row.date, row.breadCategoryName)),
                        row: row,
                      ),
                  ],
                  if (_page > 1 || page?.hasMore == true)
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: _page > 1
                              ? () => _showPage(_page - 1)
                              : null,
                          child: const Text('Previous'),
                        ),
                        Text('Page $_page'),
                        TextButton(
                          onPressed: page?.hasMore == true
                              ? () => _showPage(_page + 1)
                              : null,
                          child: const Text('Next'),
                        ),
                      ],
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DailyRecordTile extends StatelessWidget {
  const _DailyRecordTile({required this.row, super.key});

  final ReportRow row;

  @override
  Widget build(BuildContext context) {
    String money(num value) => 'RM ${value.toStringAsFixed(2)}';
    final observation = row.evaluationDataOrigin == null
        ? 'Not available'
        : '${row.evaluationDataOrigin}: ${row.evaluationUnitsSold} sold, '
              'error ${row.evaluationPredictionError}';
    return Card(
      child: ExpansionTile(
        dense: true,
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(row.breadCategoryName),
        subtitle: Text('${row.unitsSold} sold · ${row.leftover} leftovers'),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          for (final (label, value) in [
            (
              'Forecast',
              row.forecastHorizon == 'SAME_DAY'
                  ? 'Same-day estimate'
                  : 'Next-day forecast',
            ),
            ('Predicted', '${row.predictedUnitsSold}'),
            ('Produced', '${row.produced}'),
            ('Donated allocations (all statuses)', '${row.donated}'),
            ('Discarded', '${row.wasted}'),
            ('Revenue', money(row.revenue)),
            ('Production ingredient cost', money(row.ingredientCost)),
            ('Gross profit', money(row.grossProfit)),
            ('Comparable observation', observation),
            ('Data origin', row.dataOrigin),
            ('Simulation method', row.simulationMethod),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '$label: $value',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}
