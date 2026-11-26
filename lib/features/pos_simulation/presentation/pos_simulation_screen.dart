import 'package:flutter/material.dart';

import '../../../core/theme/bakery_theme.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../../../core/network/api_exception.dart';
import '../../inventory/data/recommendation_service.dart';
import '../../inventory/domain/recommendation_plan.dart';
import '../../inventory/presentation/production_planning_screen.dart';
import '../../prediction/data/prediction_service.dart';
import '../../prediction/presentation/prediction_screen.dart';
import '../../profile/domain/user_profile.dart';
import '../data/pos_simulation_service.dart';
import '../domain/simulation_result.dart';

enum _CategoryFilter { all, stockout, leftovers }

class PosSimulationScreen extends StatefulWidget {
  const PosSimulationScreen({
    required this.role,
    this.gateway,
    this.planningGateway,
    this.predictionGateway,
    super.key,
  });

  final UserRole role;
  final PosSimulationGateway? gateway;
  final RecommendationGateway? planningGateway;
  final PredictionGateway? predictionGateway;

  @override
  State<PosSimulationScreen> createState() => _PosSimulationScreenState();
}

class _PosSimulationScreenState extends State<PosSimulationScreen> {
  late final PosSimulationGateway _gateway;
  late final RecommendationGateway _planningGateway;
  late final PredictionGateway _predictionGateway;
  bool _missingPrediction = false;
  String? _date;
  String? _today;
  String? _error;
  String? _planningIssue;
  SimulationResult? _result;
  RecommendationPlan? _plan;
  bool _loading = true;
  bool _running = false;
  final TextEditingController _categorySearch = TextEditingController();
  _CategoryFilter _categoryFilter = _CategoryFilter.all;

  bool get _manager => widget.role == UserRole.bakeryManager;
  bool get _ready =>
      _manager &&
      _date == _today &&
      _result != null &&
      _result!.date == _today &&
      !_result!.isCompleteFor(_result!.date) &&
      _plan != null &&
      !_plan!.hasShortage &&
      _plan!.entries.isNotEmpty &&
      _plan!.entries.every((entry) => entry.state == PlanningState.confirmed);

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? PosSimulationService();
    _planningGateway = widget.planningGateway ?? RecommendationService();
    _predictionGateway = widget.predictionGateway ?? PredictionService();
    _load();
  }

  @override
  void dispose() {
    _categorySearch.dispose();
    if (widget.gateway == null) (_gateway as PosSimulationService).close();
    if (widget.planningGateway == null) {
      (_planningGateway as RecommendationService).close();
    }
    if (widget.predictionGateway == null) {
      (_predictionGateway as PredictionService).close();
    }
    super.dispose();
  }

  String _message(Object error) {
    if (error is ApiException) return error.message;
    if (error is FormatException) return error.message;
    return 'Unable to load POS simulation. Please try again.';
  }

  Future<void> _load([String? selectedDate]) async {
    setState(() {
      _loading = true;
      _error = null;
      _planningIssue = null;
    });
    try {
      final today = await _gateway.getBakeryToday();
      final date = selectedDate ?? _date ?? today;
      final result = await _gateway.getResult(date);
      RecommendationPlan? plan;
      String? issue;
      var missingPrediction = false;
      if (_manager && !result.isCompleteFor(date)) {
        if (date == today) {
          try {
            missingPrediction = (await _predictionGateway.getByDate(
              date,
            )).isEmpty;
          } catch (error) {
            issue = _message(error);
          }
        }
        try {
          if (!missingPrediction && issue == null) {
            plan = await _planningGateway.getPlan(date);
          }
        } catch (error) {
          issue = _message(error);
        }
      }
      if (!mounted) return;
      setState(() {
        _today = today;
        _date = date;
        _result = result;
        _plan = plan;
        _planningIssue = issue;
        _missingPrediction = missingPrediction;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _chooseDate() async {
    final today = _today;
    if (today == null || _loading || _running) return;
    final chosen = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_date ?? today),
      firstDate: DateTime(2020),
      lastDate: DateTime.parse(today),
    );
    if (chosen == null || !mounted) return;
    await _load(chosen.toIso8601String().substring(0, 10));
  }

  Future<void> _run() async {
    final date = _date;
    if (date == null || !_ready || _running) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Run POS simulation?'),
        content: Text(
          'Run the confirmed production plan for $date using current '
          'weather at simulation time. Independent customer demand '
          'is generated before sales are limited by production. This '
          'deducts ingredients and saves results for every active category.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Run Simulation'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final result = await _gateway.run(date);
      if (!mounted) return;
      setState(() {
        _result = result;
        _plan = null;
      });
    } catch (error) {
      if (error is ApiException && error.code == 'ALREADY_SIMULATED') {
        await _load(date);
      } else if (mounted) {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final plan = _plan;
    final query = _categorySearch.text.trim().toLowerCase();
    final matchingItems =
        result?.items.where((item) {
          final matchesName = item.breadCategoryName.toLowerCase().contains(
            query,
          );
          final matchesFilter = switch (_categoryFilter) {
            _CategoryFilter.all => true,
            _CategoryFilter.stockout => item.lostSales > 0,
            _CategoryFilter.leftovers => item.leftover > 0,
          };
          return matchesName && matchesFilter;
        }).toList() ??
        <SimulationItem>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('POS Simulation'),
        actions: [
          IconButton(
            tooltip: 'About this simulation',
            icon: const Icon(Icons.error_outline),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                content: const Text(
                  'This is a demo simulation. No real customer transactions are recorded.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => _load(_date),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Simulation date',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _date ?? 'Loading...',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: _loading || _running ? null : _chooseDate,
                        icon: const Icon(Icons.calendar_month_outlined),
                        label: const Text('Choose another date'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (_loading || _running) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(
                  _running
                      ? 'Checking current weather and saving simulation...'
                      : 'Loading simulation and production plan...',
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 16),
                BakeryNotice(_error!, kind: BakeryNoticeKind.error),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _running
                        ? null
                        : _ready
                        ? _run
                        : () => _load(_date),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ),
              ],
              if (result != null && result.isCompleteFor(_date ?? '')) ...[
                BakerySectionHeader(
                  'Completed · ${result.items.length} categories',
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _categorySearch,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: 'Search bread category',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _categorySearch.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _categorySearch.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.clear),
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final (filter, label) in [
                      (_CategoryFilter.all, 'All'),
                      (_CategoryFilter.stockout, 'Stockout'),
                      (_CategoryFilter.leftovers, 'Leftovers'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _categoryFilter == filter,
                        onSelected: (_) =>
                            setState(() => _categoryFilter = filter),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '${matchingItems.length} of ${result.items.length} categories',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                if (matchingItems.isEmpty)
                  const BakeryNotice(
                    'No bread categories match this search and filter.',
                  ),
                for (final item in matchingItems) _ResultCard(item: item),
              ] else if (!_loading && _manager) ...[
                const BakerySectionHeader('Production prerequisites'),
                if (_date == _today && _missingPrediction) ...[
                  const BakeryNotice('Today has no saved estimate.'),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PredictionScreen(
                            role: UserRole.bakeryManager,
                            initialDate: _today,
                          ),
                        ),
                      );
                      if (mounted) await _load(_today);
                    },
                    icon: const Icon(Icons.auto_graph),
                    label: const Text('Generate today\'s estimate'),
                  ),
                ],
                if (_planningIssue != null)
                  BakeryNotice(_planningIssue!, kind: BakeryNoticeKind.warning),
                if (_date == _today &&
                    !_missingPrediction &&
                    plan != null &&
                    !_ready)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              ProductionPlanningScreen(initialDate: _today),
                        ),
                      );
                      if (mounted) await _load(_today);
                    },
                    icon: const Icon(Icons.event_note),
                    label: const Text('Review and confirm today\'s plan'),
                  ),
                if (plan != null) ...[
                  if (plan.hasShortage)
                    const BakeryNotice(
                      'Confirmed quantities exceed valid ingredient stock.',
                      kind: BakeryNoticeKind.warning,
                    ),
                  for (final entry in plan.entries)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.breadCategoryName,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              entry.state == PlanningState.confirmed
                                  ? '${entry.finalSelectedQty} units confirmed'
                                  : entry.state == PlanningState.processed
                                  ? 'Already processed'
                                  : 'Manager confirmation required',
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 16),
                if (_date != _today)
                  const BakeryNotice(
                    'Past dates are view-only. A labelled historical scenario '
                    'is not available for a new simulation.',
                    kind: BakeryNoticeKind.info,
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _ready && !_running ? _run : null,
                    icon: const Icon(Icons.play_circle_outline),
                    label: const Text('Run Simulation'),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'A saved prediction and confirmed production are required.',
                ),
              ] else if (!_loading) ...[
                const SizedBox(height: 16),
                const BakeryNotice('No completed simulation for this date.'),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.item});
  final SimulationItem item;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.breadCategoryName, style: textTheme.titleLarge),
            if (item.simulationMethod == 'SYNTHETIC_HISTORICAL_REPLAY_V1') ...[
              const SizedBox(height: 6),
              const BakeryStatusChip('Historical simulated operation'),
            ],
            const Divider(height: 24, color: BakeryColors.divider),
            Text('Demand and production', style: textTheme.titleMedium),
            const SizedBox(height: 10),
            _MetricGroup([
              ('Predicted sales', item.predictedUnitsSold),
              ('Simulated customer demand', item.simulatedDemand),
              ('Production quantity', item.produced),
            ]),
            const Divider(height: 24, color: BakeryColors.divider),
            Text('Sales outcome', style: textTheme.titleMedium),
            const SizedBox(height: 10),
            _MetricGroup([
              ('Units sold', item.unitsSold),
              ('Lost sales', item.lostSales),
              ('Leftover', item.leftover),
            ]),
            _ResultValue(
              'Unallocated leftover',
              '${item.remainingUnallocatedLeftover} units',
            ),
            const Divider(height: 24, color: BakeryColors.divider),
            Text(
              'Prediction and financial summary',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Text(
              item.predictionMode == 'MODEL'
                  ? 'Tree agreement ${item.confidence!.toStringAsFixed(1)}% (not accuracy)'
                  : 'Cold-start heuristic (low confidence)',
            ),
            const SizedBox(height: 10),
            _ResultValue(
              'Prediction error',
              '${item.salesPredictionError} units',
            ),
            _ResultValue('Revenue', 'RM ${item.revenue.toStringAsFixed(2)}'),
            _ResultValue(
              'Ingredient cost',
              'RM ${item.ingredientCost.toStringAsFixed(2)}',
            ),
            _ResultValue(
              'Gross profit',
              'RM ${item.grossProfit.toStringAsFixed(2)}',
            ),
            if (item.simulationSnapshot != null) ...[
              const Divider(height: 24, color: BakeryColors.divider),
              _ScenarioDetails(item: item),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetricGroup extends StatelessWidget {
  const _MetricGroup(this.metrics);
  final List<(String, int)> metrics;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final stacked =
          constraints.maxWidth < 315 ||
          MediaQuery.textScalerOf(context).scale(1) > 1.3;
      final width = stacked
          ? constraints.maxWidth
          : (constraints.maxWidth - 12) / 2;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final (label, value) in metrics)
            SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$value units',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: stacked
                        ? null
                        : MediaQuery.textScalerOf(context).scale(46),
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _ScenarioDetails extends StatelessWidget {
  const _ScenarioDetails({required this.item});
  final SimulationItem item;

  @override
  Widget build(BuildContext context) {
    final snapshot = item.simulationSnapshot!;
    final baseline = snapshot['baseline'];
    final weather = snapshot['currentWeather'];
    final current = weather is Map;
    final condition = current
        ? weather['condition']
        : snapshot['weatherCondition'];
    final holiday = snapshot['holiday'];
    return ExpansionTile(
      key: ValueKey('scenario-${item.breadCategoryName}'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: const Text('Scenario details'),
      children: [
        _detailHeading(context, 'Baseline and scenario'),
        _DetailRow(
          'Base demand',
          baseline is Map && baseline['value'] != null
              ? '${baseline['value']} units'
              : 'Unknown',
        ),
        _DetailRow('Generated demand', '${item.simulatedDemand} units'),
        _detailHeading(
          context,
          'Weather and calendar',
          info:
              'Current weather describes the time of the run, not the whole day.',
        ),
        _DetailRow(
          current ? 'Weather at run time' : 'Weather scenario',
          _weatherName(condition),
          secondary: current
              ? _bakeryWeatherTime(weather['providerTimestamp'])
              : null,
        ),
        _DetailRow(
          'KL holiday',
          holiday == true
              ? 'Yes'
              : holiday == false
              ? 'No'
              : 'Unknown',
        ),
        _detailHeading(context, 'Demand adjustments'),
        _DetailRow('Weekday', _adjustment(snapshot['weekdayFactor'])),
        _DetailRow('Holiday', _adjustment(snapshot['holidayFactor'])),
        _DetailRow('Weather', _adjustment(snapshot['weatherFactor'])),
        if (snapshot.containsKey('monsoonFactor'))
          _DetailRow('Monsoon', _adjustment(snapshot['monsoonFactor'])),
        _DetailRow('Random variation', _percentage(snapshot['variationPct'])),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: const Text('Source details'),
          children: [
            _DetailRow(
              'Baseline source',
              baseline is Map ? _known(baseline['source']) : 'Unknown',
            ),
            _DetailRow('Scenario version', _known(snapshot['scenarioVersion'])),
            _DetailRow('Simulation method', item.simulationMethod),
            if (snapshot.containsKey('seed'))
              _DetailRow('Random seed', _known(snapshot['seed'])),
            if (current) ...[
              _DetailRow('Weather provider', _known(weather['provider'])),
              _DetailRow(
                'Fetched (bakery time, MYT)',
                _bakeryWeatherTime(weather['fetchedAt']),
              ),
              _DetailRow('Location', _location(weather['location'])),
            ],
          ],
        ),
      ],
    );
  }
}

Widget _detailHeading(BuildContext context, String title, {String? info}) =>
    Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleSmall),
          ),
          if (info != null)
            Tooltip(
              message: info,
              child: const Icon(Icons.info_outline, size: 18),
            ),
        ],
      ),
    );

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value, {this.secondary});
  final String label;
  final String value;
  final String? secondary;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final labelStyle = Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: BakeryColors.secondary);
        final valueStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: BakeryColors.text,
          fontWeight: FontWeight.w600,
        );
        final labelWidth = (constraints.maxWidth - 8) * 0.55;
        final valueWidth = (constraints.maxWidth - 8) * 0.45;
        bool exceedsTwoLines(String text, TextStyle? style, double width) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: Directionality.of(context),
            maxLines: 2,
          )..layout(maxWidth: width);
          final exceeds = painter.didExceedMaxLines;
          painter.dispose();
          return exceeds;
        }

        final stacked =
            constraints.maxWidth < 240 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3 ||
            exceedsTwoLines(label, labelStyle, labelWidth) ||
            exceedsTwoLines(value, valueStyle, valueWidth);
        final valueColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(value, style: valueStyle),
            if (secondary != null) Text(secondary!, style: labelStyle),
          ],
        );
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: labelStyle),
                    const SizedBox(height: 2),
                    valueColumn,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: labelWidth,
                      child: Text(label, style: labelStyle),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: valueColumn),
                  ],
                ),
        );
      },
    ),
  );
}

class _ResultValue extends StatelessWidget {
  const _ResultValue(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: BakeryColors.secondary),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(color: BakeryColors.text),
        ),
      ],
    ),
  );
}

String _known(Object? value) => value == null || value.toString().trim().isEmpty
    ? 'Unknown'
    : value.toString();

String _weatherName(Object? value) {
  final text = _known(value);
  if (text == 'Unknown') return text;
  final lower = text.toLowerCase();
  return '${lower[0].toUpperCase()}${lower.substring(1)}';
}

String _percentage(Object? value) {
  if (value is! num || !value.isFinite) return 'Unknown';
  final amount = value.toDouble();
  final formatted = amount
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'\.?0+$'), '');
  return '${amount > 0 ? '+' : ''}$formatted%';
}

String _adjustment(Object? factor) {
  if (factor is! num || !factor.isFinite || factor <= 0) return 'Unknown';
  return _percentage((factor - 1) * 100);
}

String _location(Object? value) {
  if (value is! Map ||
      value['latitude'] is! num ||
      value['longitude'] is! num) {
    return 'Unknown';
  }
  return '${value['latitude']}, ${value['longitude']}';
}

String _bakeryWeatherTime(Object? value) {
  final instant = value is String ? DateTime.tryParse(value) : null;
  if (instant == null) return 'Unavailable';
  final local = instant.toUtc().add(const Duration(hours: 8));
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
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.day} ${months[local.month - 1]} ${local.year}, '
      '${two(local.hour)}:${two(local.minute)} MYT';
}
