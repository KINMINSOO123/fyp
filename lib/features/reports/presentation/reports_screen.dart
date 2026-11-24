import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../data/report_service.dart';
import '../domain/report_models.dart';
import 'report_quantity_chart.dart';
import 'waste_trend_chart.dart';
import 'suggested_actions_section.dart';
import 'planning_comparison_section.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({this.gateway, super.key});
  final ReportGateway? gateway;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late final ReportGateway _gateway;
  BakeryReport? _report;
  List<ReportCategory> _categories = const [];
  String? _error;
  String? _today;
  String? _anchorDate;
  String? _fromDate;
  String? _toDate;
  String? _categoryId;
  String _period = 'DAY';
  String? _exporting;
  int _page = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? ReportService();
    _loadInitial();
  }

  @override
  void dispose() {
    if (widget.gateway == null) (_gateway as ReportService).close();
    super.dispose();
  }

  String _message(Object error) {
    if (error is ApiException) return error.message;
    if (error is FormatException) return error.message;
    return 'Unable to load report. Please try again.';
  }

  Future<void> _loadInitial() async {
    if (!_loading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final report = await _gateway.get(const {});
      final categories = await _gateway.categories();
      if (!mounted) return;
      setState(() {
        _report = report;
        _categories = categories;
        _today = report.filters.fromDate;
        _anchorDate = report.filters.fromDate;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Map<String, String> _filters() {
    final values = <String, String>{
      'period': _period == 'MONTH' ? 'CUSTOM' : _period,
    };
    if (_period == 'MONTH' && _anchorDate != null) {
      final date = DateTime.parse(_anchorDate!);
      values['fromDate'] =
          '${date.year}-${date.month.toString().padLeft(2, '0')}-01';
      values['toDate'] = DateTime(
        date.year,
        date.month + 1,
        0,
      ).toIso8601String().substring(0, 10);
    } else if (_period == 'CUSTOM') {
      if (_fromDate != null && _toDate != null) {
        values['fromDate'] = _fromDate!;
        values['toDate'] = _toDate!;
      }
    } else if (_anchorDate != null) {
      values['date'] = _anchorDate!;
    }
    if (_categoryId != null) values['breadCategoryId'] = _categoryId!;
    return values;
  }

  Future<void> _load() async {
    if (_period == 'CUSTOM' && (_fromDate == null || _toDate == null)) return;
    setState(() {
      _loading = true;
      _error = null;
      _report = null;
    });
    try {
      final report = await _gateway.get(_filters());
      if (mounted) {
        setState(() {
          _report = report;
          _page = 0;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _chooseDate() async {
    final today = _today;
    if (today == null || _loading) return;
    final chosen = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_anchorDate ?? today),
      firstDate: DateTime(2020),
      lastDate: DateTime.parse(today),
    );
    if (chosen == null || !mounted) return;
    setState(() => _anchorDate = chosen.toIso8601String().substring(0, 10));
    await _load();
  }

  Future<bool> _chooseRange() async {
    final today = _today;
    if (today == null || _loading) return false;
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.parse(today),
      initialDateRange: _fromDate != null && _toDate != null
          ? DateTimeRange(
              start: DateTime.parse(_fromDate!),
              end: DateTime.parse(_toDate!),
            )
          : null,
    );
    if (range == null || !mounted) return false;
    setState(() {
      _fromDate = range.start.toIso8601String().substring(0, 10);
      _toDate = range.end.toIso8601String().substring(0, 10);
    });
    await _load();
    return true;
  }

  Future<void> _export(String format) async {
    if (_report == null || _loading || _exporting != null) return;
    setState(() {
      _exporting = format;
      _error = null;
    });
    try {
      final saved = await _gateway.export(_filters(), format);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved $saved in Downloads / Smart Bakery.')),
      );
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _exporting = null);
    }
  }

  String _rate(num? value) =>
      value == null ? 'Not Applicable' : '${value.toStringAsFixed(2)}%';
  String _money(num value) => 'RM ${value.toStringAsFixed(2)}';
  String _quantity(num value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(2);

  String get _selectedCategory {
    if (_categoryId == null) return 'All categories';
    for (final category in _categories) {
      if (category.id == _categoryId) return category.name;
    }
    return 'Selected category';
  }

  Future<void> _selectPeriod(String value) async {
    if (_loading || value == _period) return;
    final previous = _period;
    setState(() => _period = value);
    if (value == 'CUSTOM' && (_fromDate == null || _toDate == null)) {
      if (!await _chooseRange() && mounted) setState(() => _period = previous);
    } else {
      await _load();
    }
  }

  Future<void> _chooseCategory() async {
    if (_loading) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CategoryPicker(categories: _categories),
    );
    if (chosen == null || !mounted) return;
    setState(() => _categoryId = chosen.isEmpty ? null : chosen);
    await _load();
  }

  String _comparison(ReportRow row) => row.evaluationDataOrigin == null
      ? 'Comparable observation: Not Available'
      : 'Comparable ${row.evaluationDataOrigin}: '
            '${row.evaluationUnitsSold} sold, error ${row.evaluationPredictionError}';

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final total = report?.totals;
    final rows = report?.rows ?? const <ReportRow>[];
    final pages = (rows.length / 50).ceil();
    final visible = rows.skip(_page * 50).take(50);
    final singleDay =
        report != null && report.filters.fromDate == report.filters.toDate;
    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              24 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                runSpacing: 4,
                children: [
                  const BakeryStatusChip(
                    'Simulated data',
                    icon: Icons.science_outlined,
                  ),
                  IconButton(
                    tooltip: 'About report data',
                    icon: const Icon(Icons.info_outline),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('About these reports'),
                        content: const Text(
                          'These are simulated bakery operations, not real customer '
                          'transactions. Financial values are reporting-only. '
                          'Sold units can be limited by production; agreement with '
                          'predictions does not prove demand accuracy.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext),
                            child: const Text('Close'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (value, label) in const [
                      ('DAY', 'Day'),
                      ('WEEK', 'Week'),
                      ('MONTH', 'Month'),
                      ('CUSTOM', 'Custom'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 7),
                        child: ChoiceChip(
                          label: Text(label),
                          selected: _period == value,
                          onSelected: _loading
                              ? null
                              : (_) => _selectPeriod(value),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _loading
                          ? null
                          : (_period == 'CUSTOM' ? _chooseRange : _chooseDate),
                      icon: const Icon(Icons.calendar_month_outlined, size: 18),
                      label: Text(
                        _period == 'CUSTOM'
                            ? 'Choose range'
                            : _period == 'MONTH'
                            ? 'Choose month'
                            : 'Choose date',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _loading ? null : _chooseCategory,
                      icon: const Icon(Icons.search, size: 18),
                      label: Text(
                        _selectedCategory,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
              if (_loading || _exporting != null)
                const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _loading
                            ? null
                            : (_today == null ? _loadInitial : _load),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              if (_loading && report == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: Text('Loading report…')),
                ),
              if (report != null && total != null) ...[
                const SizedBox(height: 12),
                Text(
                  singleDay
                      ? shortReportDate(report.filters.fromDate)
                      : '${shortReportDate(report.filters.fromDate)} - ${shortReportDate(report.filters.toDate)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  '${_quantity(total.resultCount)} completed category-days',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                if (rows.isEmpty)
                  Column(
                    children: [
                      const SizedBox(height: 12),
                      WasteTrendChart(report: report, weekly: _wasteTrendWeekly(report)),
                      const SizedBox(height: 12),
                      SuggestedActionsSection(title: 'Insights',
                        result: report.suggestedActions),
                      Align(
                        alignment: Alignment.centerRight,
                        child: _exportMenu(),
                      ),
                    ],
                  )
                else ...[
                  const SizedBox(height: 14),
                  Text(
                    'Period totals',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  _summaryCards(total),
                  const SizedBox(height: 10),
                  _operations(report),
                  const SizedBox(height: 12),
                  WasteTrendChart(report: report, weekly: _wasteTrendWeekly(report)),
                  const SizedBox(height: 12),
                  SuggestedActionsSection(title: 'Insights',
                    result: report.suggestedActions),
                  const SizedBox(height: 12),
                  PlanningComparisonSection(
                    comparison: report.planningComparison),
                  const SizedBox(height: 12),
                  _disposalReasons(report),
                  const SizedBox(height: 12),
                  ReportQuantityChart(report: report),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Daily category records',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      _exportMenu(),
                    ],
                  ),
                  for (final row in visible)
                    _DailyRecordCard(
                      row: row,
                      singleDay: singleDay,
                      money: _money,
                      comparison: _comparison(row),
                    ),
                ],
                if (pages > 1)
                  Row(
                    children: [
                      TextButton(
                        onPressed: _page > 0
                            ? () => setState(() => _page--)
                            : null,
                        child: const Text('Previous'),
                      ),
                      Expanded(
                        child: Text(
                          'Page ${_page + 1} of $pages',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      TextButton(
                        onPressed: _page + 1 < pages
                            ? () => setState(() => _page++)
                            : null,
                        child: const Text('Next'),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  bool _wasteTrendWeekly(BakeryReport report) {
    if (_period == 'MONTH') return true;
    if (_period != 'CUSTOM') return false;
    final start = DateTime.parse(report.filters.fromDate);
    final end = DateTime.parse(report.filters.toDate);
    return end.difference(start).inDays >= 7;
  }

  Widget _summaryCards(ReportTotals total) => LayoutBuilder(
    builder: (context, constraints) {
      final cards = [
        _SummaryCard(
          'Units sold',
          _quantity(total.unitsSold),
          Icons.shopping_bag_outlined,
        ),
        _SummaryCard(
          'Leftovers',
          _quantity(total.leftover),
          Icons.recycling_outlined,
        ),
        _SummaryCard('Revenue', _money(total.revenue), Icons.payments_outlined),
        _SummaryCard(
          'Production ingredient cost',
          _money(total.ingredientCost),
          Icons.inventory_2_outlined,
        ),
      ];
      final scale = MediaQuery.textScalerOf(context).scale(1);
      if (constraints.maxWidth < 300 || scale > 1.3) {
        return Column(
          children: [
            for (final card in cards)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(width: double.infinity, child: card),
              ),
          ],
        );
      }
      return Column(
        children: [
          for (var index = 0; index < 4; index += 2)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: cards[index]),
                    const SizedBox(width: 8),
                    Expanded(child: cards[index + 1]),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _disposalReasons(BakeryReport report) {
    final values = report.disposalByReason;
    final maximum = values.fold<int>(
      0,
      (max, item) => item.quantity > max ? item.quantity : max,
    );
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Disposal by reason',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (values.isEmpty) const Text('No bread disposals in this range.'),
            for (final item in values) ...[
              Row(
                children: [
                  Expanded(child: Text(item.label)),
                  Text('${item.quantity} units'),
                ],
              ),
              const SizedBox(height: 3),
              LinearProgressIndicator(
                value: maximum == 0 ? 0 : item.quantity / maximum,
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }

  Widget _operations(BakeryReport report) {
    final total = report.totals;
    final hasSameDay = report.rows.any(
      (row) => row.forecastHorizon == 'SAME_DAY',
    );
    final sameDayError = report.rows
        .where((row) => row.forecastHorizon == 'SAME_DAY')
        .fold<num>(0, (sum, row) => sum + row.salesPredictionError);
    final nextDayError = report.rows
        .where((row) => row.forecastHorizon == 'NEXT_DAY')
        .fold<num>(0, (sum, row) => sum + row.salesPredictionError);
    return Card(
      color: Colors.white,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        title: const Text('Operations details'),
        subtitle: const Text(
          'Production, allocations and reporting-only finances',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Detail('Predicted units', _quantity(total.predictedUnitsSold)),
              _Detail('Produced units', _quantity(total.produced)),
              _Detail('Simulated lost sales', _quantity(total.lostSales)),
              _Detail('Estimated demand', _quantity(total.estimatedDemand)),
              _Detail(
                'Signed prediction error',
                _quantity(total.salesPredictionError),
              ),
              if (hasSameDay) ...[
                _Detail('Same-day signed error', _quantity(sameDayError)),
                _Detail('Next-day signed error', _quantity(nextDayError)),
              ],
              const Divider(),
              _Detail('Leftovers', _quantity(total.leftover)),
              _Detail('Donation allocations (all statuses)', _quantity(total.donated)),
              _Detail('Discarded', _quantity(total.wasted)),
              _Detail(
                'Still unallocated',
                _quantity(total.remainingUnallocated),
              ),
              _Detail('Leftover rate', _rate(total.leftoverRatePct)),
              _Detail(
                'Discarded waste rate',
                _rate(total.discardedWasteRatePct),
              ),
              _Detail('Sales fulfilment', _rate(total.salesFulfilmentPct)),
              const Divider(),
              _Detail('Revenue', _money(total.revenue)),
              _Detail(
                'Production ingredient cost',
                _money(total.ingredientCost),
              ),
              _Detail(
                'Gross profit (revenue - ingredient cost)',
                _money(total.grossProfit),
              ),
              _Detail('Gross profit margin', _rate(total.grossProfitMarginPct)),
              Text(
                'Gross profit subtracts ingredient cost from revenue; it is not net profit.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _exportMenu() => PopupMenuButton<String>(
    tooltip: 'Export report',
    enabled: !_loading && _exporting == null,
    onSelected: _export,
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'CSV', child: Text('Export CSV')),
      PopupMenuItem(value: 'PDF', child: Text('Export PDF')),
    ],
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.ios_share_outlined, size: 18),
          SizedBox(width: 5),
          Text('Export'),
        ],
      ),
    ),
  );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard(this.label, this.value, this.icon);
  final String label, value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Card(
    color: Colors.white,
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              Icon(
                icon,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            value,
            style: Theme.of(context).textTheme.titleMedium,
            softWrap: true,
          ),
        ],
      ),
    ),
  );
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.25;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label),
              Text(value, style: Theme.of(context).textTheme.titleSmall),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 55, child: Text(label)),
            const SizedBox(width: 8),
            Expanded(
              flex: 45,
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _DailyRecordCard extends StatelessWidget {
  const _DailyRecordCard({
    required this.row,
    required this.singleDay,
    required this.money,
    required this.comparison,
  });
  final ReportRow row;
  final bool singleDay;
  final String Function(num) money;
  final String comparison;
  @override
  Widget build(BuildContext context) => Card(
    color: Colors.white,
    child: ExpansionTile(
      shape: const Border(),
      collapsedShape: const Border(),
      title: Text(row.breadCategoryName),
      subtitle: Text(
        '${singleDay ? '' : '${shortReportDate(row.date)} | '}'
        '${row.unitsSold} sold | ${row.leftover} leftovers',
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Detail(
              'Source',
              row.simulationMethod == 'SYNTHETIC_HISTORICAL_REPLAY_V1'
                  ? 'Historical simulated operations'
                  : 'Simulated operations',
            ),
            _Detail(
              'Forecast horizon',
              row.forecastHorizon == 'SAME_DAY'
                  ? 'Same-day estimate'
                  : 'Next-day forecast',
            ),
            _Detail('Predicted', row.predictedUnitsSold.toString()),
            _Detail('Produced', row.produced.toString()),
            _Detail('Sold', row.unitsSold.toString()),
            _Detail('Leftovers', row.leftover.toString()),
            _Detail('Donation allocations (all statuses)', row.donated.toString()),
            _Detail('Discarded', row.wasted.toString()),
            _Detail(
              'Signed prediction error',
              row.salesPredictionError.toString(),
            ),
            _Detail('Revenue', money(row.revenue)),
            _Detail('Production ingredient cost', money(row.ingredientCost)),
            _Detail('Gross profit', money(row.grossProfit)),
            _Detail('Comparable observation', comparison),
          ],
        ),
        _Detail('Data origin', row.dataOrigin),
        _Detail('Simulation method', row.simulationMethod),
      ],
    ),
  );
}

class _CategoryPicker extends StatefulWidget {
  const _CategoryPicker({required this.categories});
  final List<ReportCategory> categories;
  @override
  State<_CategoryPicker> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends State<_CategoryPicker> {
  final _search = TextEditingController();
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final matching = widget.categories
        .where((category) => category.name.toLowerCase().contains(query))
        .toList();
    final screenHeight = MediaQuery.sizeOf(context).height;
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    final availableHeight = screenHeight - keyboardHeight - 32;
    final sheetHeight = availableHeight < screenHeight * 0.65
        ? availableHeight
        : screenHeight * 0.65;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, keyboardHeight + 16),
        child: SizedBox(
          height: sheetHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Bread category',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Search bread category',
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
              Expanded(
                child: ListView(
                  children: [
                    ListTile(
                      title: const Text('All categories'),
                      onTap: () => Navigator.pop(context, ''),
                    ),
                    for (final category in matching)
                      ListTile(
                        title: Text(category.name),
                        onTap: () => Navigator.pop(context, category.id),
                      ),
                    if (matching.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No matching categories.'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
