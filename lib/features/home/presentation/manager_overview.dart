import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_theme.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../../inventory/data/recommendation_service.dart';
import '../../inventory/domain/recommendation_plan.dart';
import '../../pos_simulation/data/pos_simulation_service.dart';
import '../../pos_simulation/domain/simulation_result.dart';
import '../../prediction/data/prediction_service.dart';
import '../../prediction/domain/daily_prediction.dart';
import '../../reports/data/report_service.dart';
import '../../reports/domain/report_models.dart';
import '../domain/today_task_visibility.dart';
import 'manager_history_chart.dart';

class ManagerOverview extends StatefulWidget {
  const ManagerOverview({
    required this.today,
    required this.open,
    required this.openPredictionForDate,
    required this.openTodayAction,
    required this.onDateRollover,
    required this.refreshToken,
    this.apiClient,
    super.key,
  });
  final String today;
  final void Function(String destination) open;
  final void Function(String targetDate) openPredictionForDate;
  final Future<void> Function(String destination, String? categoryName)
  openTodayAction;
  final Future<void> Function() onDateRollover;
  final int refreshToken;
  final ApiClient? apiClient;

  @override
  State<ManagerOverview> createState() => _ManagerOverviewState();
}

class _ManagerOverviewState extends State<ManagerOverview> {
  late final _api = widget.apiClient ?? ApiClient();
  late final _predictions = PredictionService(apiClient: _api);
  late final _plans = RecommendationService(apiClient: _api);
  late final _pos = PosSimulationService(apiClient: _api);
  late final _reports = ReportService(apiClient: _api);
  List<DailyPrediction>? _tomorrowPredictions;
  RecommendationPlan? _tomorrowPlan;
  RecommendationPlan? _todayPlan;
  bool _todayPlanFailed = false;
  bool _todayPlanLoading = false;
  SimulationResult? _todayResult;
  int? _lowStock;
  int? _expiringBatches;
  List<ManagerChartPoint>? _history;
  TodayTaskSet? _todayTasks;
  final _errors = <String>{};
  bool _loading = true;
  bool _historyLoading = true;
  int _loadSequence = 0;
  Future<void>? _inFlight;
  String? _loadingDate;
  var _pending = <String>{};
  Timer? _rolloverTimer;

  String get _tomorrow => DateTime.parse(
    widget.today,
  ).add(const Duration(days: 1)).toIso8601String().substring(0, 10);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ManagerOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.today != widget.today ||
        oldWidget.refreshToken != widget.refreshToken) {
      _load(afterChange: oldWidget.today == widget.today);
    }
  }

  @override
  void dispose() {
    _rolloverTimer?.cancel();
    if (widget.apiClient == null) _api.close();
    super.dispose();
  }

  Future<T?> _try<T>(String key, Future<T> Function() request) async {
    final sequence = _loadSequence;
    try {
      return await _timed(key, request);
    } catch (_) {
      if (sequence == _loadSequence) _errors.add(key);
    }
    return null;
  }

  Future<T> _timed<T>(String label, Future<T> Function() request) async {
    final watch = Stopwatch()..start();
    var outcome = 'ok';
    try {
      return await request();
    } catch (error) {
      outcome = error is ApiException ? 'HTTP ${error.statusCode}' : 'failed';
      rethrow;
    } finally {
      if (!kReleaseMode) {
        developer.log(
          '$label: ${watch.elapsedMilliseconds} ms ($outcome)',
          name: 'bakery.manager_home',
        );
      }
    }
  }

  bool _current(int sequence) => mounted && sequence == _loadSequence;

  void _publish(int sequence, String key, VoidCallback update) {
    if (!_current(sequence)) return;
    setState(() {
      _pending.remove(key);
      update();
    });
  }

  Future<void> _loadTodayPlan(String date, int sequence) async {
    if (_todayPlanLoading) return;
    setState(() {
      _todayPlanLoading = true;
      _todayPlanFailed = false;
    });
    RecommendationPlan? plan;
    var failed = false;
    try {
      final predictions = await _timed(
        'today prediction',
        () => _predictions.getByDate(date),
      );
      if (predictions.isNotEmpty && _current(sequence)) {
        final loaded = await _timed('today plan', () => _plans.getPlan(date));
        if (loaded.targetDate != date) {
          throw const FormatException('Unexpected production plan date.');
        }
        plan = loaded;
      }
    } catch (_) {
      failed = true;
    }
    if (!mounted || sequence != _loadSequence) return;
    setState(() {
      _todayPlan = plan;
      _todayPlanFailed = failed;
      _todayPlanLoading = false;
    });
  }

  Future<void> _load({bool afterChange = false}) async {
    final date = widget.today;
    final existing = _inFlight;
    if (existing != null && _loadingDate == date) {
      await existing;
      if (!afterChange ||
          !mounted ||
          widget.today != date ||
          _inFlight != null) {
        return;
      }
    }
    _loadingDate = date;
    final run = _loadSummaries();
    _inFlight = run;
    try {
      await run;
    } finally {
      if (identical(_inFlight, run)) _inFlight = null;
    }
  }

  Future<void> _loadSummaries() async {
    final sequence = ++_loadSequence;
    _rolloverTimer?.cancel();
    setState(() {
      _loading = true;
      _historyLoading = true;
      _errors.clear();
      _tomorrowPredictions = null;
      _tomorrowPlan = null;
      _todayPlan = null;
      _todayPlanFailed = false;
      _todayPlanLoading = false;
      _todayResult = null;
      _lowStock = null;
      _expiringBatches = null;
      _history = null;
      _todayTasks = null;
      _pending = {'predictions', 'plan', 'stock', 'POS', 'today actions'};
    });
    final tomorrow = _tomorrow;
    final today = widget.today;
    Future<void> planning() async {
      final predictions = await _try(
        'predictions',
        () => _predictions.getByDate(tomorrow),
      );
      _publish(
        sequence,
        'predictions',
        () => _tomorrowPredictions = predictions,
      );
      if (!_current(sequence)) return;
      final plan = predictions?.isNotEmpty == true
          ? await _try('plan', () => _plans.getPlan(tomorrow))
          : null;
      _publish(sequence, 'plan', () => _tomorrowPlan = plan);
    }

    Future<void> stock() async {
      final counts = await _try('stock', () async {
        final data = (await _api.getJson(
          '/api/reports/home-stock?date=$today',
        ))['data'];
        if (data is! Map<String, dynamic> ||
            data['lowStock'] is! int ||
            data['expiringBatches'] is! int) {
          throw const FormatException('Invalid stock summary.');
        }
        return (
          lowStock: data['lowStock'] as int,
          expiring: data['expiringBatches'] as int,
        );
      });
      _publish(sequence, 'stock', () {
        _lowStock = counts?.lowStock;
        _expiringBatches = counts?.expiring;
      });
    }

    Future<void> pos() async {
      final response = await _try('POS', () => _pos.getResult(today));
      final result = response?.isCompleteFor(today) == true ? response : null;
      _publish(sequence, 'POS', () => _todayResult = result);
      if (_current(sequence) && result == null && !_errors.contains('POS')) {
        await _loadTodayPlan(today, sequence);
      }
    }

    Future<void> actions() async {
      final tasks = await _try('today actions', _reports.getTodayActions);
      if (!_current(sequence)) return;
      _publish(sequence, 'today actions', () {
        _todayTasks = tasks?.date == today ? tasks : null;
        if (tasks != null && tasks.date != today) {
          _errors.add('bakery date changed');
        }
      });
      if (tasks != null && tasks.date != today) {
        unawaited(widget.onDateRollover());
      } else if (tasks?.nextBoundaryAt != null) {
        final wait =
            tasks!.nextBoundaryAt!.difference(DateTime.now().toUtc()) +
            const Duration(seconds: 2);
        _rolloverTimer = Timer(
          wait.isNegative ? Duration.zero : wait,
          widget.onDateRollover,
        );
      }
    }

    Future<void> history() async {
      final points = await _try('history', () async {
        final data = (await _api.getJson(
          '/api/reports/home-history?date=$today',
        ))['data'];
        if (data is! List || data.length > 12) {
          throw const FormatException('Invalid chart history.');
        }
        return [
          for (final row in data)
            ManagerChartPoint(
              row['date'] as String,
              row['predicted'] as num,
              row['sold'] as num,
            ),
        ];
      });
      _publish(sequence, 'history', () {
        _history = points;
        _historyLoading = false;
      });
    }

    final historyRequest = history();
    await Future.wait([planning(), stock(), pos(), actions()]);
    if (_current(sequence)) setState(() => _loading = false);
    await historyRequest;
  }

  Widget _planningCard({
    required String demand,
    required String production,
    required bool hasPrediction,
    required bool canOpenPrediction,
    String? progress,
  }) => Card(
    color: BakeryColors.primary,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            "Tomorrow's planning",
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 2),
          Text(
            _shortDate(_tomorrow),
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, box) {
              final metrics = [
                _planningMetric('Predicted demand', demand),
                _planningMetric(
                  'Confirmed production',
                  production,
                  detail: progress,
                ),
              ];
              if (box.maxWidth < 255 ||
                  MediaQuery.textScalerOf(context).scale(1) > 1.35) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    metrics.first,
                    const SizedBox(height: 10),
                    metrics.last,
                  ],
                );
              }
              return Table(
                columnWidths: const {1: FixedColumnWidth(12)},
                defaultVerticalAlignment: TableCellVerticalAlignment.top,
                children: [
                  const TableRow(
                    children: [
                      Text(
                        'Predicted demand',
                        style: TextStyle(color: Colors.white),
                      ),
                      SizedBox(),
                      Text(
                        'Confirmed production',
                        style: TextStyle(color: Colors.white),
                      ),
                    ],
                  ),
                  TableRow(
                    children: [
                      _planningMetric(null, demand),
                      const SizedBox(),
                      _planningMetric(null, production, detail: progress),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BakeryColors.accent,
              foregroundColor: BakeryColors.text,
            ),
            onPressed: hasPrediction
                ? () => widget.openTodayAction('plan', null)
                : canOpenPrediction
                ? () => widget.openPredictionForDate(_tomorrow)
                : null,
            child: Text(hasPrediction ? 'Review plan' : 'Generate prediction'),
          ),
        ],
      ),
    ),
  );

  Widget _planningMetric(String? label, String value, {String? detail}) {
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null)
          Text(label, style: theme.bodyMedium?.copyWith(color: Colors.white)),
        const SizedBox(height: 3),
        Text(
          value,
          style: theme.titleLarge?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        if (detail != null)
          Text(detail, style: theme.bodySmall?.copyWith(color: Colors.white)),
      ],
    );
  }

  Widget _stockPriority({
    required IconData icon,
    required int? count,
    required String description,
    required String destination,
  }) => Card(
    child: ListTile(
      dense: true,
      leading: Icon(
        icon,
        color: count != null && count > 0
            ? BakeryColors.warning
            : BakeryColors.primary,
      ),
      title: Text.rich(
        TextSpan(
          children: [
            if (count != null)
              TextSpan(
                text: '$count ',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            TextSpan(text: description),
          ],
        ),
      ),
      subtitle: count == null
          ? Text(_pending.contains('stock') ? 'Loading' : 'Unavailable')
          : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => widget.open(destination),
    ),
  );

  String _shortDate(String iso) {
    final date = DateTime.parse(iso);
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
    return '${date.day} ${months[date.month - 1]} ${date.year}';
  }

  List<SuggestedAction> get _actionableTasks => visibleTodayTasks(
    _todayTasks,
    predictionsLoaded: _tomorrowPredictions != null,
    hasPredictions: _tomorrowPredictions?.isNotEmpty == true,
    tomorrowPlan: _tomorrowPlan,
    planLookupFailed: _errors.contains('plan') || _pending.contains('plan'),
  );

  String? _taskDestination(SuggestedAction task) => switch (task.kind) {
    'ALLOCATION' => 'leftovers',
    'PRODUCTION' =>
      _tomorrowPredictions?.isEmpty == true ? 'prediction' : 'plan',
    'LOW_STOCK' => 'inventory',
    _ => null,
  };

  String _groupSummary(List<SuggestedAction> tasks) {
    final count = tasks.length;
    switch (tasks.first.kind) {
      case 'ALLOCATION':
        if (tasks.every((task) => task.affectedUnits != null)) {
          final units = tasks.fold(0, (sum, task) => sum + task.affectedUnits!);
          return '$units ${units == 1 ? 'unit' : 'units'} to allocate';
        }
      case 'PRODUCTION':
        return '$count ${count == 1 ? 'category' : 'categories'} to review';
      case 'LOW_STOCK':
        return '$count ${count == 1 ? 'ingredient' : 'ingredients'} affected';
    }
    return '$count ${count == 1 ? 'item' : 'items'}';
  }

  Future<void> _showTaskGroup(List<SuggestedAction> tasks) async {
    final date = widget.today;
    final first = tasks.first;
    final destination = _taskDestination(first);
    final allocation = first.kind == 'ALLOCATION';
    final production = first.kind == 'PRODUCTION';
    final rows = [...tasks];
    if (allocation) {
      rows.sort((a, b) {
        final byQuantity = (b.affectedUnits ?? -1).compareTo(
          a.affectedUnits ?? -1,
        );
        return byQuantity != 0
            ? byQuantity
            : (a.breadCategoryName ?? '').compareTo(b.breadCategoryName ?? '');
      });
    }
    final simulated = rows.every(
      (task) =>
          task.details.contains(('Source', 'Completed simulated operation')),
    );
    final categories = rows
        .map((task) => task.breadCategoryName)
        .nonNulls
        .toSet()
        .length;
    final footerLabel = switch (destination) {
      'leftovers' => 'Manage leftovers',
      'prediction' => 'Start planning',
      'plan' => 'Review plan',
      'inventory' => 'View inventory',
      _ => null,
    };

    final open = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: BakeryColors.background,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  children: [
                    Text(first.title, style: theme.textTheme.titleLarge),
                    Text(_shortDate(date)),
                    if (simulated)
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: BakeryStatusChip('Simulated sales'),
                      ),
                    const SizedBox(height: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(
                          alpha: 0.08,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _groupSummary(tasks).replaceFirst(
                                'awaiting allocation',
                                'to allocate',
                              ),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (allocation && categories > 0)
                              Text(
                                'Across $categories bread ${categories == 1 ? 'category' : 'categories'}',
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final (index, task) in rows.indexed) ...[
                      if (index > 0)
                        const Divider(height: 1, color: BakeryColors.divider),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    task.breadCategoryName ?? task.evidence,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if ((!(allocation || production) ||
                                          task.affectedUnits == null) &&
                                      task.breadCategoryName != null)
                                    Text(task.evidence),
                                  for (final (label, value) in task.details)
                                    if (label != 'Bakery date' &&
                                        !(simulated && label == 'Source') &&
                                        !(task.affectedUnits != null &&
                                            ((allocation &&
                                                    label == 'Remaining') ||
                                                (production &&
                                                    label == 'Lost sales'))))
                                      Text('$label: $value'),
                                ],
                              ),
                            ),
                            if ((allocation || production) &&
                                task.affectedUnits != null) ...[
                              const SizedBox(width: 12),
                              Text(
                                production
                                    ? '${task.affectedUnits} lost sales'
                                    : '${task.affectedUnits} ${task.affectedUnits == 1 ? 'unit' : 'units'}',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (footerLabel != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: FilledButton(
                    onPressed: () => Navigator.of(sheetContext).pop(true),
                    child: Text(footerLabel),
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (!mounted || open != true) return;
    if (date == widget.today &&
        _todayTasks?.date == date &&
        destination != null) {
      await widget.openTodayAction(destination, null);
    }
    if (mounted) await _load(afterChange: true);
  }

  @override
  Widget build(BuildContext context) {
    final todayTasks = _todayTasks;
    final actionableTasks = _todayTasks?.date == widget.today
        ? _actionableTasks
        : <SuggestedAction>[];
    final groups = <String, List<SuggestedAction>>{};
    for (final task in actionableTasks) {
      if (task.kind != 'LOW_STOCK') (groups[task.kind] ??= []).add(task);
    }
    final productionTasks =
        todayTasks?.actions.any((task) => task.kind == 'PRODUCTION') == true;
    final predicted = _tomorrowPredictions;
    final plan = _tomorrowPlan;
    final confirmed = plan?.entries
        .where((e) => e.state != PlanningState.unconfirmed)
        .toList();
    final confirmedCount = confirmed?.length ?? 0;
    final totalCount = plan?.entries.length ?? 0;
    final production = confirmed?.fold<int>(
      0,
      (sum, e) => sum + (e.finalSelectedQty ?? 0),
    );
    final result = _todayResult;
    final leftovers = result?.items.fold<int>(0, (sum, e) => sum + e.leftover);
    final revenue = result?.items.fold<double>(0, (sum, e) => sum + e.revenue);
    final posUnavailable = _errors.contains('POS');
    final nextAction = result != null
        ? 'View completed simulation'
        : posUnavailable
        ? 'Retry POS status'
        : _todayPlanFailed
        ? 'Couldn’t load today’s plan'
        : _todayPlanLoading || _pending.contains('POS')
        ? 'Loading today’s plan…'
        : _todayPlan == null || _todayPlan!.entries.isEmpty
        ? 'No production plan for today'
        : _todayPlan!.entries.any((e) => e.state == PlanningState.unconfirmed)
        ? 'Plan not confirmed · Review today’s plan'
        : 'Start POS simulation';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(),
        if (_errors.isNotEmpty)
          BakeryNotice(
            'Some home data could not load: ${_errors.join(', ')}.',
            kind: BakeryNoticeKind.warning,
          ),
        if (_errors.isNotEmpty)
          TextButton.icon(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry summaries'),
          ),
        _planningCard(
          demand: predicted == null
              ? (_pending.contains('predictions') ? 'Loading' : 'Unavailable')
              : predicted.isEmpty
              ? 'Not generated yet'
              : '${predicted.fold<int>(0, (sum, e) => sum + e.predictedUnitsSold)} units',
          production: _pending.contains('plan')
              ? 'Loading'
              : _errors.contains('plan') || _errors.contains('predictions')
              ? 'Unavailable'
              : confirmedCount == 0
              ? 'Not confirmed'
              : '$production units',
          progress: totalCount > 0
              ? '$confirmedCount of $totalCount confirmed'
              : null,
          hasPrediction: predicted?.isNotEmpty == true,
          canOpenPrediction: predicted?.isEmpty == true,
        ),
        BakerySectionHeader("Today's priorities · ${_shortDate(widget.today)}"),
        _stockPriority(
          icon: Icons.inventory_2_outlined,
          count: _lowStock,
          description: _lowStock == 1
              ? 'ingredient low on stock'
              : 'ingredients low on stock',
          destination: 'low-stock',
        ),
        _stockPriority(
          icon: Icons.event_busy_outlined,
          count: _expiringBatches,
          description: _expiringBatches == 1
              ? 'batch expiring soon'
              : 'batches expiring soon',
          destination: 'expiring-batches',
        ),
        Card(
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.point_of_sale_outlined),
            title: Text(
              _pending.contains('POS')
                  ? 'Loading POS status…'
                  : result == null
                  ? (posUnavailable
                        ? 'POS status unavailable'
                        : 'POS not completed')
                  : 'POS completed',
            ),
            subtitle: Text(
              result == null
                  ? nextAction
                  : 'Revenue RM ${revenue!.toStringAsFixed(2)} · $leftovers leftovers',
            ),
            trailing: result == null && _todayPlanFailed && !posUnavailable
                ? TextButton(
                    onPressed: () =>
                        _loadTodayPlan(widget.today, _loadSequence),
                    child: const Text('Retry'),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _pending.contains('POS') || _todayPlanLoading
                ? null
                : posUnavailable
                ? _load
                : _todayPlanFailed && result == null
                ? null
                : () => widget.open(
                    result == null &&
                            _todayPlan?.entries.any(
                                  (e) => e.state == PlanningState.unconfirmed,
                                ) ==
                                true
                        ? 'today-plan'
                        : 'pos',
                  ),
          ),
        ),
        if (_pending.contains('today actions') ||
            (productionTasks &&
                actionableTasks.isEmpty &&
                _pending.contains('plan')))
          const LinearProgressIndicator()
        else if (todayTasks == null ||
            _errors.contains('today actions') ||
            _errors.contains('bakery date changed') ||
            (productionTasks &&
                actionableTasks.isEmpty &&
                (_errors.contains('plan') || _errors.contains('predictions'))))
          Card(
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: const Text('Actions unavailable'),
              trailing: TextButton(
                onPressed: _load,
                child: const Text('Retry'),
              ),
            ),
          )
        else if (todayTasks.status == 'ELIGIBILITY_UNVERIFIED')
          const Card(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Check today’s remaining bread'),
              subtitle: Text('Donation eligibility is not verified.'),
            ),
          )
        else if (actionableTasks.isEmpty && todayTasks.hasUnverifiedBread)
          const Card(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Check today\'s remaining bread'),
              subtitle: Text('Allocation eligibility is not verified.'),
            ),
          )
        else if (groups.isNotEmpty) ...[
          for (final group in groups.values)
            Card(
              child: ListTile(
                dense: true,
                leading: Icon(
                  group.first.kind == 'ALLOCATION'
                      ? Icons.recycling_outlined
                      : Icons.task_alt,
                ),
                title: Text(group.first.title),
                subtitle: Text(
                  _groupSummary(group),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showTaskGroup(group),
              ),
            ),
        ],
        const BakerySectionHeader('Predicted vs sold · last 12 dates'),
        if (_historyLoading) const LinearProgressIndicator(),
        if (_history == null && !_historyLoading)
          const Text('History unavailable.'),
        if (_history?.isEmpty == true)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No matched completed history.'),
            ),
          ),
        if (_history != null && _history!.isNotEmpty)
          ManagerHistoryChart(
            points: _history!,
            onViewDetails: () => widget.open('reports'),
          ),
      ],
    );
  }
}
