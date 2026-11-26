import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../../inventory/data/inventory_admin_service.dart';
import '../../inventory/domain/expiring_batches.dart';
import '../../inventory/data/recommendation_service.dart';
import '../../inventory/domain/recommendation_plan.dart';
import '../../notifications/data/notification_service.dart';
import '../../notifications/domain/notification_models.dart';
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
    super.key,
  });
  final String today;
  final void Function(String destination) open;
  final void Function(String targetDate) openPredictionForDate;
  final Future<void> Function(String destination, String? categoryName)
      openTodayAction;
  final Future<void> Function() onDateRollover;
  final int refreshToken;

  @override
  State<ManagerOverview> createState() => _ManagerOverviewState();
}

class _ManagerOverviewState extends State<ManagerOverview> {
  final _predictions = PredictionService();
  final _plans = RecommendationService();
  final _inventory = InventoryAdminService();
  final _pos = PosSimulationService();
  final _reports = ReportService();
  final _notifications = NotificationService();
  List<DailyPrediction>? _tomorrowPredictions;
  RecommendationPlan? _tomorrowPlan;
  RecommendationPlan? _todayPlan;
  bool _todayPlanFailed = false;
  bool _todayPlanLoading = false;
  SimulationResult? _todayResult;
  int? _lowStock;
  int? _expiringBatches;
  List<BakeryNotification>? _alerts;
  List<ManagerChartPoint>? _history;
  TodayTaskSet? _todayTasks;
  final _errors = <String>{};
  bool _loading = true;
  bool _historyLoading = true;
  int _loadSequence = 0;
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
      _load();
    }
  }

  @override
  void dispose() {
    _rolloverTimer?.cancel();
    _predictions.close();
    _plans.close();
    _inventory.close();
    _pos.close();
    _reports.close();
    _notifications.close();
    super.dispose();
  }

  Future<T?> _try<T>(String key, Future<T> Function() request) async {
    final sequence = _loadSequence;
    try {
      return await request();
    } on ApiException catch (error) {
      if (error.statusCode != 404 && sequence == _loadSequence) {
        _errors.add(key);
      }
    } catch (_) {
      if (sequence == _loadSequence) _errors.add(key);
    }
    return null;
  }

  Future<void> _loadTodayPlan(String date, int sequence) async {
    setState(() {
      _todayPlanLoading = true;
      _todayPlanFailed = false;
    });
    RecommendationPlan? plan;
    var failed = false;
    try {
      final predictions = await _predictions.getByDate(date);
      if (predictions.isNotEmpty) {
        final loaded = await _plans.getPlan(date);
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

  Future<void> _load() async {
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
      _alerts = null;
      _history = null;
      _todayTasks = null;
    });
    final tomorrow = _tomorrow;
    final today = widget.today;
    final start = DateTime.parse(
      today,
    ).subtract(const Duration(days: 365)).toIso8601String().substring(0, 10);
    final predictions = await _try(
      'predictions',
      () => _predictions.getByDate(tomorrow),
    );
    final plan = predictions?.isNotEmpty == true
        ? await _try('plan', () => _plans.getPlan(tomorrow))
        : null;
    final ingredients = await _try('stock', _inventory.ingredients);
    final categories = await _try('history categories', _inventory.categories);
    final batches = <Map<String, dynamic>>[];
    bool batchesLoaded = true;
    try {
      for (var page = 1; ; page++) {
        final rows = await _inventory.batches(page);
        batches.addAll(rows);
        if (rows.length < 50) break;
      }
    } catch (_) {
      if (sequence == _loadSequence) _errors.add('expiring batches');
      batchesLoaded = false;
    }
    final response = await _try('POS', () => _pos.getResult(today));
    final result = response?.isCompleteFor(today) == true ? response : null;
    final todayTasks = await _try('today actions', _reports.getTodayActions);
    if (!mounted || sequence != _loadSequence) return;
    if (result == null) await _loadTodayPlan(today, sequence);
    final alerts = await _try(
      'alerts',
      () => _notifications.list(unreadOnly: true),
    );
    if (!mounted || sequence != _loadSequence) return;
    if (todayTasks?.nextBoundaryAt != null) {
      _rolloverTimer?.cancel();
      final wait = todayTasks!.nextBoundaryAt!
          .difference(DateTime.now().toUtc()) + const Duration(seconds: 2);
      _rolloverTimer = Timer(wait.isNegative ? Duration.zero : wait,
        widget.onDateRollover);
    }
    setState(() {
      _tomorrowPredictions = predictions;
      _tomorrowPlan = plan;
      _todayResult = result;
      _todayTasks = todayTasks?.date == today ? todayTasks : null;
      if (todayTasks != null && todayTasks.date != today) {
        _errors.add('bakery date changed');
      }
      _lowStock = ingredients?.where((row) {
        final quantity = row['snapshotQuantityGrams'];
        final threshold = row['reorderThresholdGrams'];
        return row['isActive'] == true &&
            quantity is num &&
            threshold is num &&
            quantity < threshold;
      }).length;
      if (batchesLoaded && ingredients != null) {
        final active = {for (final row in ingredients)
          row['id']: row['isActive'] == true};
        _expiringBatches = batches.where((batch) =>
          expiryDaysRemaining(batch, today,
            active[batch['ingredientId']] == true) != null).length;
      }
      _alerts = alerts?.items.toList()
        ?..sort((a, b) {
          const rank = {'CRITICAL': 0, 'WARNING': 1, 'INFO': 2};
          final severity = rank[a.severity]!.compareTo(rank[b.severity]!);
          return severity != 0 ? severity : b.createdAt.compareTo(a.createdAt);
        });
      _loading = false;
    });
    if (todayTasks != null && todayTasks.date != today) {
      unawaited(widget.onDateRollover());
    }
    final report = await _try(
      'history',
      () => _reports.get({
        'period': 'CUSTOM',
        'fromDate': start,
        'toDate': today,
      }),
    );
    if (!mounted || sequence != _loadSequence) return;
    setState(() {
      _history = report == null || categories == null
          ? null
          : _chartDays(
              report,
              categories.where((row) => row['isActive'] == true).length,
            );
      _historyLoading = false;
    });
  }

  List<ManagerChartPoint> _chartDays(BakeryReport report, int categoryCount) {
    final byDate = <String, List<ReportRow>>{};
    for (final row in report.rows) {
      if (row.forecastHorizon != 'NEXT_DAY') continue;
      (byDate[row.date] ??= []).add(row);
    }
    final dates =
        byDate.keys
            .where(
              (date) =>
                  categoryCount > 0 && byDate[date]!.length == categoryCount,
            )
            .toList()
          ..sort();
    return dates.reversed
        .take(12)
        .map((date) {
          final rows = byDate[date]!;
          return ManagerChartPoint(
            date,
            rows.fold<num>(0, (sum, row) => sum + row.predictedUnitsSold),
            rows.fold<num>(0, (sum, row) => sum + row.unitsSold),
          );
        })
        .toList()
        .reversed
        .toList();
  }

  Widget _summary(
    String title,
    String value,
    String detail,
    IconData icon,
    String destination, {
    VoidCallback? onTap,
  }) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap ?? () => widget.open(destination),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(44),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    icon,
                    size: 19,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ],
              ),
            ),
            Text(value, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(detail, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    ),
  );

  Widget _pair(Widget first, Widget second) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      if (box.maxWidth < 310 || scale > 1.35) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, second],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: first),
            const SizedBox(width: 8),
            Expanded(child: second),
          ],
        ),
      );
    },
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

  Widget _quickAction(
    IconData icon,
    String title,
    String status,
    String destination,
  ) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => widget.open(destination),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 8),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(status, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    ),
  );

  List<SuggestedAction> get _actionableTasks => visibleTodayTasks(
    _todayTasks,
    predictionsLoaded: _tomorrowPredictions != null,
    hasPredictions: _tomorrowPredictions?.isNotEmpty == true,
    tomorrowPlan: _tomorrowPlan,
    planLookupFailed: _errors.contains('plan'),
  );

  String _taskDestination(SuggestedAction task) =>
      task.kind == 'ALLOCATION' ? 'leftovers' :
      _tomorrowPredictions?.isEmpty == true ? 'prediction' : 'plan';

  Future<void> _openTask(SuggestedAction task) async {
    if (_todayTasks?.date != widget.today) {
      await _load();
      return;
    }
    await widget.openTodayAction(_taskDestination(task),
      task.breadCategoryName);
  }

  Widget _taskCard(SuggestedAction task, {bool inSheet = false}) => Card(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(task.kind == 'ALLOCATION'
              ? Icons.recycling_outlined : Icons.event_note_outlined,
            color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(task.title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 3),
              Text(task.evidence),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () async {
                  if (inSheet) Navigator.of(context).pop();
                  await _openTask(task);
                },
                child: Text(_taskDestination(task) == 'prediction'
                    ? 'Start planning' : task.actionLabel),
              ),
            ],
          )),
        ],
      ),
    ),
  );

  Future<void> _showAllTasks(List<SuggestedAction> tasks) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight:
          MediaQuery.sizeOf(sheetContext).height * 0.75),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Text("Today's actions · ${_shortDate(widget.today)}",
              style: Theme.of(sheetContext).textTheme.titleLarge),
            const SizedBox(height: 8),
            for (final task in tasks) _taskCard(task, inSheet: true),
          ],
        ),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final todayTasks = _todayTasks;
    final actionableTasks = _actionableTasks;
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
        : _todayPlanLoading || _loading
        ? 'Loading today’s plan…'
        : _todayPlan == null || _todayPlan!.entries.isEmpty
        ? 'No production plan for today'
        : _todayPlan!.entries.any((e) => e.state == PlanningState.unconfirmed)
        ? 'Plan not confirmed'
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
        BakerySectionHeader('Tomorrow\'s Planning · ${_shortDate(_tomorrow)}'),
        _pair(
          _summary(
            'Predicted units',
            predicted == null
                ? (_loading ? 'Loading' : 'Unavailable')
                : predicted.isEmpty
                ? 'Not generated'
                : '${predicted.fold<int>(0, (sum, e) => sum + e.predictedUnitsSold)}',
            predicted?.isEmpty == true
                ? 'Generate prediction'
                : 'View prediction',
            Icons.auto_graph,
            'prediction',
            onTap: () => widget.openPredictionForDate(_tomorrow),
          ),
          _summary(
            'Confirmed units',
            plan == null
                ? (_loading ||
                          _errors.contains('plan') ||
                          _errors.contains('predictions')
                      ? 'Unavailable'
                      : 'Not confirmed')
                : confirmedCount == 0
                ? 'Not confirmed'
                : '$production',
            plan == null
                ? 'Review plan'
                : '$confirmedCount of $totalCount confirmed',
            Icons.fact_check_outlined,
            'plan',
          ),
        ),
        BakerySectionHeader(
          'Today\'s Operations · ${_shortDate(widget.today)}',
        ),
        _pair(
          _summary(
            'Low-stock items',
            _lowStock == null
                ? (_loading ? 'Loading' : 'Unavailable')
                : '$_lowStock',
            'Current stock',
            Icons.inventory_2_outlined,
            'inventory',
          ),
          _summary(
            'Leftovers',
            result == null ? '—' : '$leftovers',
            result == null
                ? (posUnavailable
                      ? 'Status unavailable'
                      : 'After POS completion')
                : 'Today\'s completed run',
            Icons.recycling_outlined,
            'leftovers',
          ),
        ),
        Card(child: ListTile(
          leading: const Icon(Icons.event_busy_outlined),
          title: const Text('Ingredients expiring soon'),
          subtitle: Text(_expiringBatches == null
              ? (_loading ? 'Loading' : 'Unavailable')
              : _expiringBatches == 0
                  ? 'No batches expire today or within 3 days'
                  : '$_expiringBatches batches · Expires today or within 3 days'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => widget.open('expiring-batches'),
        )),
        Card(
          child: ListTile(
            leading: const Icon(Icons.point_of_sale_outlined),
            title: Text(
              result == null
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
                    onPressed: () => _loadTodayPlan(widget.today, _loadSequence),
                    child: const Text('Retry'),
                  )
                : const Icon(Icons.chevron_right),
            onTap: () => widget.open('pos'),
          ),
        ),
        BakerySectionHeader("Today's actions · ${_shortDate(widget.today)}"),
        if (_loading && todayTasks == null)
          const LinearProgressIndicator()
        else if (todayTasks == null || _errors.contains('today actions') ||
            _errors.contains('bakery date changed') ||
            _errors.contains('POS') || _errors.contains('plan') ||
            _errors.contains('predictions'))
          Card(child: ListTile(
            leading: const Icon(Icons.error_outline),
            title: const Text('Actions unavailable'),
            trailing: TextButton(onPressed: _load, child: const Text('Retry')),
          ))
        else if (todayTasks.status == 'NO_COMPLETED_RESULTS')
          const Card(child: ListTile(
            leading: Icon(Icons.hourglass_empty),
            title: Text('Waiting for today’s completed results'),
          ))
        else if (todayTasks.status == 'ELIGIBILITY_UNVERIFIED')
          const Card(child: ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Check today’s remaining bread'),
            subtitle: Text('Donation eligibility is not verified.'),
          ))
        else if (actionableTasks.isEmpty && todayTasks.hasUnverifiedBread)
          const Card(child: ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Check today\'s remaining bread'),
            subtitle: Text('Allocation eligibility is not verified.'),
          ))
        else if (actionableTasks.isEmpty)
          const Card(child: ListTile(
            leading: Icon(Icons.check_circle_outline),
            title: Text('You’re all caught up'),
          ))
        else ...[
          for (final task in actionableTasks.take(3)) _taskCard(task),
          if (actionableTasks.length > 3)
            TextButton.icon(
              onPressed: () => _showAllTasks(actionableTasks),
              icon: const Icon(Icons.list_alt_outlined),
              label: Text('View all ${actionableTasks.length} actions'),
            ),
        ],
        const BakerySectionHeader('Alerts'),
        if (_alerts == null && !_loading) const Text('Alerts unavailable.'),
        if (_alerts?.isEmpty == true) const Text('No unread alerts.'),
        for (final alert in _alerts?.take(3) ?? <BakeryNotification>[])
          Card(
            child: ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: Text(
                alert.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                alert.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showDialog<void>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: Text(alert.title),
                  content: SingleChildScrollView(child: Text(alert.message)),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Close'),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        widget.open('notifications');
                      },
                      child: const Text('View notifications'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        TextButton(
          onPressed: () => widget.open('notifications'),
          child: const Text('View all alerts'),
        ),
        const BakerySectionHeader('Quick actions'),
        LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final tiles = [
              _quickAction(
                Icons.auto_graph,
                'Prediction',
                predicted?.isEmpty == true ? 'Generate' : 'View saved',
                'prediction',
              ),
              _quickAction(
                Icons.event_note,
                'Production plan',
                plan == null
                    ? 'Review'
                    : '$confirmedCount of $totalCount confirmed',
                'plan',
              ),
              _quickAction(
                Icons.play_circle_outline,
                'POS',
                result != null
                    ? 'View completed'
                    : posUnavailable
                    ? 'Status unavailable'
                    : 'Start',
                'pos',
              ),
            ];
            if (box.maxWidth < 310 || scale > 1.3) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: tiles,
              );
            }
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var index = 0; index < tiles.length; index++) ...[
                    if (index > 0) const SizedBox(width: 8),
                    Expanded(child: tiles[index]),
                  ],
                ],
              ),
            );
          },
        ),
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
