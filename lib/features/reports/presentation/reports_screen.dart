import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../data/report_service.dart';
import '../domain/report_models.dart';
import 'daily_records_screen.dart';
import 'report_quantity_chart.dart';
import 'waste_trend_chart.dart';
import 'waste_comparison.dart';
import 'prediction_accuracy_section.dart';

enum _ReportType {
  operational('Operational Report'),
  waste('Waste Report'),
  accuracy('Prediction Accuracy Report');

  const _ReportType(this.label);
  final String label;
}

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({
    this.gateway,
    this.showPredictionAccuracy = true,
    super.key,
  });
  final ReportGateway? gateway;
  final bool showPredictionAccuracy;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late final ReportGateway _gateway;
  final _scroll = ScrollController();
  _ReportType _reportType = _ReportType.operational;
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
  bool _loading = true;
  bool _fullAccuracyHistory = false;
  int _accuracyRefreshVersion = 0;

  bool get _showingAccuracy => _reportType == _ReportType.accuracy;
  bool get _showingAccuracyHistory => _showingAccuracy && _fullAccuracyHistory;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? ReportService();
    _loadInitial();
  }

  @override
  void dispose() {
    _scroll.dispose();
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
    if (_showingAccuracy) {
      setState(() => _accuracyRefreshVersion++);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _report = null;
    });
    try {
      final report = await _gateway.get(_filters());
      if (mounted) {
        setState(() => _report = report);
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

  void _selectReportType(_ReportType? value) {
    if (value == null || value == _reportType) return;
    final leavingAccuracy = _showingAccuracy;
    setState(() => _reportType = value);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (leavingAccuracy) _load();
  }

  Map<String, String> _accuracyFilters() {
    if (_fullAccuracyHistory) {
      return {'breadCategoryId': ?_categoryId};
    }
    if (_period != 'MONTH') return _filters();
    return {
      'period': 'MONTH',
      'date': ?_anchorDate,
      'breadCategoryId': ?_categoryId,
    };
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

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final total = report?.totals;
    final singleDay =
        report != null && report.filters.fromDate == report.filters.toDate;
    return Scaffold(
      appBar: AppBar(title: const Text('Reports'), actions: [_reportInfo()]),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              DropdownButtonFormField<_ReportType>(
                initialValue: _reportType,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Report type'),
                items: [
                  for (final type in _ReportType.values)
                    if (type != _ReportType.accuracy ||
                        widget.showPredictionAccuracy)
                      DropdownMenuItem(value: type, child: Text(type.label)),
                ],
                onChanged: _selectReportType,
              ),
              const SizedBox(height: 8),
              if (_showingAccuracy) ...[
                DefaultTabController(
                  length: 2,
                  initialIndex: _fullAccuracyHistory ? 1 : 0,
                  child: TabBar(
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    tabs: [
                      for (final label in const [
                        'Period Comparison',
                        'Full Data Prediction Accuracy',
                      ])
                        Tab(
                          height: MediaQuery.textScalerOf(context).scale(64),
                          child: Text(label, textAlign: TextAlign.center),
                        ),
                    ],
                    onTap: (index) =>
                        setState(() => _fullAccuracyHistory = index == 1),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (!_showingAccuracyHistory)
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
                  if (!_showingAccuracyHistory) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _loading
                            ? null
                            : (_period == 'CUSTOM'
                                  ? _chooseRange
                                  : _chooseDate),
                        icon: const Icon(
                          Icons.calendar_month_outlined,
                          size: 18,
                        ),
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
                  ],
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
              if (_showingAccuracy) ...[
                const SizedBox(height: 12),
                if (_period != 'CUSTOM' ||
                    _showingAccuracyHistory ||
                    (_fromDate != null && _toDate != null))
                  PredictionAccuracySection(
                    gateway: _gateway,
                    filters: _accuracyFilters(),
                    fullHistory: _fullAccuracyHistory,
                    refreshVersion: _accuracyRefreshVersion,
                  ),
              ] else if (report != null && total != null) ...[
                const SizedBox(height: 12),
                Text(
                  singleDay
                      ? shortReportDate(report.filters.fromDate)
                      : '${shortReportDate(report.filters.fromDate)} - ${shortReportDate(report.filters.toDate)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${_quantity(total.resultCount)} completed category-days',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const BakeryStatusChip(
                      'Simulated data',
                      icon: Icons.science_outlined,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_reportType == _ReportType.operational) ...[
                  Text(
                    'Period totals',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (report.rows.isEmpty)
                    const Text('No completed operations in this range.')
                  else ...[
                    _summaryCards(total),
                    const SizedBox(height: 10),
                    _operations(report),
                    const SizedBox(height: 12),
                    ReportQuantityChart(
                      report: report,
                      aggregateByCategory: true,
                    ),
                    _categoryRankings(report.rows),
                  ],
                  const SizedBox(height: 12),
                  _recordActions(report),
                ],
                if (_reportType == _ReportType.waste) ...[
                  WasteTrendChart(
                    report: report,
                    weekly: _wasteTrendWeekly(report),
                  ),
                  if (report.rows.isNotEmpty) _wasteRates(total),
                  _disposalReasons(report),
                  if (_period != 'CUSTOM' && _today != null)
                    WasteComparison(
                      gateway: _gateway,
                      report: report,
                      period: _period,
                      today: _today!,
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _reportInfo() => IconButton(
    tooltip: 'About report data',
    icon: const Icon(Icons.info_outline),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('About these reports'),
        content: const Text(
          'These reports show simulated operations. Financial values are for '
          'reporting only. Sales may be limited by how much bread was produced.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );

  Widget _recordActions(BakeryReport report) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => DailyRecordsScreen(
                  gateway: _gateway,
                  filters: report.filters,
                  categoryName: _selectedCategory,
                ),
              ),
            ),
            icon: const Icon(Icons.list_alt_outlined),
            label: const Text('View daily records'),
          ),
          _exportMenu(),
        ],
      ),
    ),
  );

  Widget _categoryRankings(List<ReportRow> rows) {
    final totals = <String, ({num surplus, num lostSales})>{};
    for (final row in rows) {
      final current = totals[row.breadCategoryName];
      totals[row.breadCategoryName] = (
        surplus: (current?.surplus ?? 0) + row.leftover,
        lostSales: (current?.lostSales ?? 0) + (row.lostSales ?? 0),
      );
    }
    Widget ranking(
      String title,
      num Function(({num surplus, num lostSales}) row) count,
    ) {
      final ranked =
          totals.entries.where((entry) => count(entry.value) > 0).toList()
            ..sort((a, b) {
              final byCount = count(b.value).compareTo(count(a.value));
              return byCount == 0 ? a.key.compareTo(b.key) : byCount;
            });
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          if (ranked.isEmpty) const Text('None recorded'),
          for (final entry in ranked.take(3))
            _Detail(entry.key, '${_quantity(count(entry.value))} units'),
        ],
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            ranking('Most surplus', (row) => row.surplus),
            const SizedBox(height: 12),
            ranking('Most estimated lost sales', (row) => row.lostSales),
          ],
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
          'Produced units',
          _quantity(total.produced),
          Icons.bakery_dining_outlined,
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
              if (item.quantity > 0) ..._disposalTip(report, item),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _disposalTip(BakeryReport report, DisposalReasonTotal item) {
    final reason = item.reasonCode ?? item.label.toUpperCase();
    final (tip, detailLabel) = switch (reason) {
      'DAMAGED' => (
        'Review handling, storage and packaging for damaged bread.',
        'Damaged',
      ),
      'EXPIRED' => (
        'Review shelf life, storage and donation timing for expired bread.',
        'Expired bread',
      ),
      _ => (null, null),
    };
    if (tip == null) return const [];
    final evidence = [
      for (final action in report.suggestedActions.actions)
        if (action.kind == 'DISPOSAL')
          for (final (label, value) in action.details)
            if (label == detailLabel && value != '0 units')
              (action.breadCategoryName ?? action.title, value),
    ];
    return [
      const SizedBox(height: 6),
      Text(tip, style: Theme.of(context).textTheme.bodySmall),
      if (evidence.isNotEmpty)
        TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text('${item.label} disposal evidence'),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (category, units) in evidence)
                    _Detail(category, units),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
          child: const Text('View evidence'),
        ),
    ];
  }

  Widget _wasteRates(ReportTotals total) => Card(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Waste rates', style: Theme.of(context).textTheme.titleMedium),
          _Detail('Leftover rate', _rate(total.leftoverRatePct)),
          _Detail('Discarded waste rate', _rate(total.discardedWasteRatePct)),
        ],
      ),
    ),
  );

  Widget _operations(BakeryReport report) {
    final total = report.totals;
    return Card(
      color: Colors.white,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        title: const Text('Operations details'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Detail('Predicted units', _quantity(total.predictedUnitsSold)),
              _Detail('Produced units', _quantity(total.produced)),
              _Detail('Units sold', _quantity(total.unitsSold)),
              _Detail('Estimated lost sales', _quantity(total.lostSales)),
              _Detail(
                'Estimated customer demand',
                _quantity(total.unitsSold + total.lostSales),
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
