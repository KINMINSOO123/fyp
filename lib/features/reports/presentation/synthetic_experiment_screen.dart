import 'package:flutter/material.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import 'synthetic_monthly_chart.dart';

abstract interface class SyntheticExperimentGateway {
  Future<Map<String, dynamic>?> getExperiment();
  Future<Map<String, String>> getCategoryNames();
  void close();
}

class _ExperimentApi implements SyntheticExperimentGateway {
  final _api = ApiClient();

  @override
  Future<Map<String, dynamic>?> getExperiment() async {
    final response = await _api.getJson(
      '/api/reports/synthetic-experiment',
      timeout: const Duration(seconds: 35),
    );
    final value = response['data'];
    if (value != null && value is! Map<String, dynamic>) {
      throw const FormatException('Invalid experiment response.');
    }
    return value as Map<String, dynamic>?;
  }

  @override
  Future<Map<String, String>> getCategoryNames() async {
    final response = await _api.getJson('/api/reports/categories');
    final value = response['data'];
    if (value is! List) throw const FormatException('Invalid categories.');
    final names = <String, String>{};
    for (final item in value) {
      if (item is! Map<String, dynamic> ||
          item['id'] is! String ||
          item['name'] is! String) {
        throw const FormatException('Invalid category.');
      }
      names[item['id'] as String] = item['name'] as String;
    }
    return names;
  }

  @override
  void close() => _api.close();
}

class SyntheticExperimentScreen extends StatefulWidget {
  const SyntheticExperimentScreen({this.gateway, super.key});
  final SyntheticExperimentGateway? gateway;

  @override
  State<SyntheticExperimentScreen> createState() =>
      _SyntheticExperimentScreenState();
}

class _SyntheticExperimentScreenState extends State<SyntheticExperimentScreen> {
  late final SyntheticExperimentGateway _gateway;
  Map<String, dynamic>? _data;
  Map<String, String> _categoryNames = const {};
  bool _loading = true;
  String? _error;
  String? _decisionCategory;
  String? _decisionDate;
  String _decisionFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? _ExperimentApi();
    _load();
  }

  @override
  void dispose() {
    if (widget.gateway == null) _gateway.close();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_loading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final data = await _gateway.getExperiment();
      final names = data == null
          ? <String, String>{}
          : await _gateway.getCategoryNames();
      if (mounted) {
        setState(() {
          _data = data;
          _categoryNames = names;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Unable to load the synthetic experiment.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> _items(dynamic value) => value is List
      ? value.whereType<Map<String, dynamic>>().toList()
      : const [];
  String _number(dynamic value) =>
      value is num && value.isFinite ? value.toStringAsFixed(2) : 'Unavailable';
  String _count(dynamic value) =>
      value is num && value.isFinite ? value.toInt().toString() : 'Unavailable';
  String _date(String? iso) {
    if (iso == null || iso.length < 10) return 'Unavailable';
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${parsed.day} ${months[parsed.month - 1]} ${parsed.year}';
  }

  String _month(String? iso) {
    if (iso == null || iso.length < 7) return 'Unavailable';
    return _date('$iso-01').substring(2);
  }

  String? _partialMonth(String? lastDate) {
    final date = lastDate == null ? null : DateTime.tryParse(lastDate);
    if (date == null) return null;
    final lastDay = DateTime(date.year, date.month + 1, 0).day;
    if (date.day == lastDay) return null;
    return '${date.year}-${date.month.toString().padLeft(2, '0')}';
  }

  String _reason(dynamic raw) => switch (raw) {
    'FIRST_EVALUATED_MODEL' => 'First evaluated model',
    'MAE_NOT_WORSE_ON_COMMON_HOLDOUT' => 'MAE did not worsen',
    'HIGHER_MAE_RETAINED_PRIOR_MODEL' => 'Higher MAE; previous model kept',
    _ => raw == null ? 'Decision unavailable' : 'Other recorded decision',
  };

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final monthly = _items(data?['monthly']);
    final weekly = _items(data?['weeklyTraining']);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Synthetic Experiment'),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Monthly Results'),
              Tab(text: 'Model Decisions'),
            ],
          ),
        ),
        body: SafeArea(
          child: _loading && data == null
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      TextButton(onPressed: _load, child: const Text('Retry')),
                    ],
                  ),
                )
              : data == null
              ? const Center(
                  child: Text('No synthetic experiment has been prepared.'),
                )
              : Stack(
                  children: [
                    TabBarView(
                      children: [
                        _overview(data, monthly, weekly),
                        _monthly(
                          monthly,
                          _partialMonth(data['lastDate'] as String?),
                        ),
                        _decisions(weekly),
                      ],
                    ),
                    if (_loading) const LinearProgressIndicator(),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _overview(
    Map<String, dynamic> data,
    List<Map<String, dynamic>> monthly,
    List<Map<String, dynamic>> weekly,
  ) {
    final categories = weekly
        .map((row) => row['breadCategoryId'])
        .whereType<String>()
        .toSet()
        .length;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: _padding(),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(
                label: Text(
                  data['status'] == 'COMPLETED'
                      ? 'Completed'
                      : (data['status']?.toString() ?? 'Status unavailable'),
                ),
                avatar: data['status'] == 'COMPLETED'
                    ? const Icon(Icons.check_circle_outline, size: 17)
                    : null,
              ),
              Text(
                '${_date(data['firstDate'] as String?)} - '
                '${_date(data['lastDate'] as String?)}',
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text('Synthetic data — not real customer accuracy'),
          const SizedBox(height: 10),
          Card(
            color: Colors.white,
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              title: const Text('About this experiment'),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: const [
                Text(
                  'The May sales and replayed demand are adapted demo data. '
                  'The replay predicts chronologically and compares saved simulated '
                  'demand with a historical-mean baseline built from earlier observations. '
                  'Fulfilled sales may be limited by production and stock. These results '
                  'do not establish accuracy on real customers.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _summaryCards([
            (
              'Completed dates',
              '${_count(data['completedDays'])} / '
                  '${_count(data['expectedDays'])}',
            ),
            ('Categories evaluated', '$categories'),
            ('RF candidates', '${weekly.length}'),
            ('Selected RF versions', _count(data['activatedModels'])),
          ]),
          const SizedBox(height: 10),
          Card(
            color: Colors.white,
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              title: const Text('Run details'),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                _line('Imported May rows', _count(data['importedMayRows'])),
                _line(
                  'Demo restock batches',
                  _count(data['demoRestockBatches']),
                ),
                _line('Candidates rejected', _count(data['rejectedByMae'])),
                _line('Selection', 'Selected for experiment only'),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Monthly demand error',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text('RF versus earlier historical mean - lower is better'),
          const SizedBox(height: 8),
          SyntheticMonthlyChart(
            monthly: monthly,
            partialMonth: _partialMonth(data['lastDate'] as String?),
          ),
          const SizedBox(height: 12),
          Card(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'A/B comparison',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'The saved stockout A/B comparison is a local JSON result. '
                    'The current app API does not expose it, so this screen cannot '
                    'display branch A or B without an API integration. '
                    'Branch B assumes full synthetic demand is observable.',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _monthly(
    List<Map<String, dynamic>> monthly,
    String? partialMonth,
  ) => RefreshIndicator(
    onRefresh: _load,
    child: ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: _padding(),
      itemCount: monthly.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Synthetic data — not real customer accuracy'),
                SizedBox(height: 4),
                Text(
                  'Prediction versus sold is separate because stockouts limit sales.',
                ),
              ],
            ),
          );
        }
        final item = monthly[index - 1];
        final month = item['month'] as String?;
        final partial = month == partialMonth;
        return Card(
          color: Colors.white,
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(_month(month) + (partial ? ' - partial month' : '')),
            subtitle: Text('${_count(item['observationCount'])} category-days'),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
            children: [
              const _MetricHeader(),
              _metricRow('RF vs demand', item['demandMae'], item['demandRmse']),
              _metricRow(
                'Historical mean vs demand',
                item['historicalMeanDemandMae'],
                item['historicalMeanDemandRmse'],
              ),
              _metricRow('RF vs units sold', item['soldMae'], item['soldRmse']),
              const Divider(),
              _line(
                'Calendar days with stockout',
                _count(item['stockoutDistinctDays']),
              ),
              _line(
                'Category-days with stockout',
                _count(item['stockoutCategoryDays']),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _decisions(List<Map<String, dynamic>> weekly) {
    final filtered = weekly.where((row) {
      final category = row['breadCategoryId'];
      final date = row['date'];
      final selected = row['activated'] == true;
      return (_decisionCategory == null || category == _decisionCategory) &&
          (_decisionDate == null || date == _decisionDate) &&
          (_decisionFilter == 'ALL' ||
              (_decisionFilter == 'SELECTED' && selected) ||
              (_decisionFilter == 'REJECTED' && !selected));
    }).toList();
    final dates =
        weekly.map((row) => row['date']).whereType<String>().toSet().toList()
          ..sort();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: _padding(),
        itemCount: filtered.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('Synthetic data — not real customer accuracy'),
                ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final narrow = constraints.maxWidth < 560;
                    final width = narrow
                        ? constraints.maxWidth
                        : (constraints.maxWidth - 8) / 2;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: width,
                          child: DropdownButtonFormField<String>(
                            isExpanded: true,
                            initialValue: _decisionCategory ?? '',
                            decoration: const InputDecoration(
                              labelText: 'Bread category',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('All categories'),
                              ),
                              for (final id
                                  in weekly
                                      .map((row) => row['breadCategoryId'])
                                      .whereType<String>()
                                      .toSet())
                                DropdownMenuItem(
                                  value: id,
                                  child: Text(
                                    _categoryNames[id] ??
                                        'Category name unavailable',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (value) => setState(
                              () => _decisionCategory = value == ''
                                  ? null
                                  : value,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: DropdownButtonFormField<String>(
                            isExpanded: true,
                            initialValue: _decisionDate ?? '',
                            decoration: const InputDecoration(
                              labelText: 'Training date',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('All training dates'),
                              ),
                              for (final date in dates)
                                DropdownMenuItem(
                                  value: date,
                                  child: Text(_date(date)),
                                ),
                            ],
                            onChanged: (value) => setState(
                              () => _decisionDate = value == '' ? null : value,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final value in const ['ALL', 'SELECTED', 'REJECTED'])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(
                              value == 'ALL'
                                  ? 'All'
                                  : value == 'SELECTED'
                                  ? 'Selected'
                                  : 'Rejected',
                            ),
                            selected: _decisionFilter == value,
                            onSelected: (_) =>
                                setState(() => _decisionFilter = value),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('${filtered.length} decisions'),
                ),
                if (filtered.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('No model decisions match these filters.'),
                  ),
              ],
            );
          }
          final item = filtered[index - 1];
          final id = item['breadCategoryId'] as String?;
          final selected = item['activated'] == true;
          return Card(
            color: Colors.white,
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              title: Text(_categoryNames[id] ?? 'Category name unavailable'),
              subtitle: Text(
                '${_date(item['date'] as String?)} - '
                '${selected ? 'Selected for experiment' : 'Rejected'}',
              ),
              childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
              children: [
                _line('Candidate MAE', _number(item['candidateMae'])),
                _line(
                  'Previous selected RF MAE',
                  item['comparableActiveMae'] == null &&
                          item['decision'] == 'FIRST_EVALUATED_MODEL'
                      ? 'No previous model'
                      : _number(item['comparableActiveMae']),
                ),
                _line('Decision', _reason(item['decision'])),
                const Divider(),
                ExpansionTile(
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: const Text('Technical details'),
                  tilePadding: EdgeInsets.zero,
                  children: [
                    _line('Category ID', id ?? 'Unavailable'),
                    _line('Candidate RMSE', _number(item['candidateRmse'])),
                    _line(
                      'Evaluation label',
                      item['evaluationLabel']?.toString() ?? 'Unavailable',
                    ),
                    _line('Model ID', 'Unavailable from report API'),
                    _line('Fingerprint', 'Unavailable from report API'),
                    _line('Holdout dates', 'Unavailable from report API'),
                    _line(
                      'Holdout sample count',
                      'Unavailable from report API',
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  EdgeInsets _padding() => EdgeInsets.fromLTRB(
    16,
    14,
    16,
    24 + MediaQuery.viewPaddingOf(context).bottom,
  );

  Widget _summaryCards(List<(String, String)> items) => LayoutBuilder(
    builder: (context, constraints) {
      final oneColumn =
          constraints.maxWidth < 300 ||
          MediaQuery.textScalerOf(context).scale(1) > 1.3;
      if (oneColumn) {
        return Column(
          children: [for (final item in items) _SummaryTile(item.$1, item.$2)],
        );
      }
      return Column(
        children: [
          for (var i = 0; i < items.length; i += 2)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _SummaryTile(items[i].$1, items[i].$2)),
                  Expanded(
                    child: _SummaryTile(items[i + 1].$1, items[i + 1].$2),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );

  Widget _line(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 55, child: Text(label)),
        const SizedBox(width: 8),
        Expanded(flex: 45, child: Text(value, textAlign: TextAlign.right)),
      ],
    ),
  );

  Widget _metricRow(String label, dynamic mae, dynamic rmse) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 54, child: Text(label)),
        Expanded(
          flex: 23,
          child: Text(_number(mae), textAlign: TextAlign.right),
        ),
        Expanded(
          flex: 23,
          child: Text(_number(rmse), textAlign: TextAlign.right),
        ),
      ],
    ),
  );
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Card(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 9),
          Text(value, style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    ),
  );
}

class _MetricHeader extends StatelessWidget {
  const _MetricHeader();
  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(flex: 54, child: Text('Comparison')),
      Expanded(
        flex: 23,
        child: Text(
          'MAE',
          textAlign: TextAlign.right,
          style: Theme.of(context).textTheme.labelMedium,
        ),
      ),
      Expanded(
        flex: 23,
        child: Text(
          'RMSE',
          textAlign: TextAlign.right,
          style: Theme.of(context).textTheme.labelMedium,
        ),
      ),
    ],
  );
}
