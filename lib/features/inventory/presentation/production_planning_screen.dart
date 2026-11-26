import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_theme.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../../prediction/data/prediction_service.dart';
import '../data/recommendation_service.dart';
import '../data/restock_service.dart';
import 'manager_restock_screen.dart';
import '../domain/recommendation_plan.dart';

enum _PlanFilter { all, unconfirmed, confirmed }

class ProductionPlanningScreen extends StatefulWidget {
  const ProductionPlanningScreen({
    this.gateway,
    this.predictionGateway,
    this.restockGateway,
    this.restockScreenBuilder,
    this.initialDate,
    this.initialCategoryName,
    super.key,
  });
  final RecommendationGateway? gateway;
  final PredictionGateway? predictionGateway;
  final RestockGateway? restockGateway;
  final Widget Function(String ingredientId, num suggestedGrams)?
  restockScreenBuilder;
  final String? initialDate;
  final String? initialCategoryName;

  @override
  State<ProductionPlanningScreen> createState() =>
      _ProductionPlanningScreenState();
}

class _ProductionPlanningScreenState extends State<ProductionPlanningScreen> {
  late final RecommendationGateway _gateway;
  late final PredictionGateway _predictionGateway;
  late final RestockGateway _restockGateway;
  RecommendationPlan? _plan;
  RestockPreview? _restock;
  String? _date;
  String? _tomorrowDate;
  String? get _todayDate {
    final tomorrow = DateTime.tryParse(_tomorrowDate ?? '');
    return tomorrow
        ?.subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
  }

  bool get _editable => _date == _todayDate || _date == _tomorrowDate;
  String? _error;
  String? _restockError;
  bool _missingPrediction = false;
  bool _loading = true;
  bool _busy = false;
  int _loadVersion = 0;
  final TextEditingController _categorySearch = TextEditingController();
  _PlanFilter _filter = _PlanFilter.all;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? RecommendationService();
    _predictionGateway = widget.predictionGateway ?? PredictionService();
    _restockGateway = widget.restockGateway ?? RestockService();
    _date = widget.initialDate;
    _categorySearch.text = widget.initialCategoryName ?? '';
    _load();
  }

  @override
  void dispose() {
    _categorySearch.dispose();
    if (widget.gateway == null) (_gateway as RecommendationService).close();
    if (widget.predictionGateway == null) {
      (_predictionGateway as PredictionService).close();
    }
    if (widget.restockGateway == null) {
      (_restockGateway as RestockService).close();
    }
    super.dispose();
  }

  String _message(Object error) {
    if (error is ApiException) return error.message;
    if (error is FormatException) return error.message;
    return 'Unable to load production planning. Please try again.';
  }

  Future<void> _load() async {
    final version = ++_loadVersion;
    setState(() {
      _loading = true;
      _error = null;
      _restockError = null;
      _plan = null;
      _restock = null;
      _missingPrediction = false;
    });
    try {
      final next = await _predictionGateway.getNextDayState();
      final date = _date ?? next.targetDate;
      final predictions = date == next.targetDate
          ? next.predictions
          : await _predictionGateway.getByDate(date);
      final plan = predictions.isEmpty ? null : await _gateway.getPlan(date);
      RestockPreview? restock;
      String? restockError;
      if (plan != null) {
        try {
          restock = await _restockGateway.preview(date);
        } catch (error) {
          restockError = _message(error);
        }
      }
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _date = date;
        _tomorrowDate = next.targetDate;
        _missingPrediction = plan == null;
        _plan = plan;
        _restock = restock;
        _restockError = restockError;
      });
    } catch (error) {
      if (mounted && version == _loadVersion) {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _chooseDate() async {
    final selected = DateTime.tryParse(_date ?? '');
    if (selected == null || _loading || _busy) return;
    final chosen = await showDatePicker(
      context: context,
      initialDate: selected,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'View production planning date',
    );
    if (chosen == null || !mounted) return;
    final date =
        '${chosen.year.toString().padLeft(4, '0')}-'
        '${chosen.month.toString().padLeft(2, '0')}-'
        '${chosen.day.toString().padLeft(2, '0')}';
    if (date == _date) return;
    setState(() => _date = date);
    await _load();
  }

  Future<void> _restockIngredient(Map<String, dynamic> shortage) async {
    if (_busy) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            widget.restockScreenBuilder?.call(
              shortage['ingredientId'] as String,
              shortage['additionalGrams'] as num,
            ) ??
            ManagerRestockScreen(
              ingredientId: shortage['ingredientId'] as String,
              suggestedGrams: shortage['additionalGrams'] as num,
            ),
      ),
    );
    if (saved == true && mounted) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Batch recorded. Stock and production plan refreshed.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _showRestockDetails() async {
    final shortages = _restock?.shortages ?? const <Map<String, dynamic>>[];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ingredients to restock',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Additional stock for desired production across all categories.',
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: shortages.length,
                    itemBuilder: (context, index) {
                      final shortage = shortages[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${shortage['ingredientName']}'),
                        subtitle: Text(
                          '${_grams(shortage['additionalGrams'] as num)} g additional',
                        ),
                        trailing: !_editable || _busy
                            ? null
                            : TextButton(
                                onPressed: () async {
                                  Navigator.pop(sheetContext);
                                  await _restockIngredient(shortage);
                                },
                                child: const Text('Restock'),
                              ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _edit(RecommendationEntry entry) async {
    final date = _date;
    if (date == null ||
        !_editable ||
        _busy ||
        entry.state == PlanningState.processed) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preview = await _gateway.getPlan(
        date,
        revisingPredictionId: entry.state == PlanningState.confirmed
            ? entry.predictionId
            : null,
      );
      if (!mounted) return;
      if (preview.hasShortage) {
        setState(
          () => _error =
              'Existing commitments exceed valid stock. Revise or restock first.',
        );
        return;
      }
      final current = preview.entries
          .where((item) => item.predictionId == entry.predictionId)
          .firstOrNull;
      if (current?.recommendedProduction == null) {
        setState(() => _error = 'A current recommendation is unavailable.');
        return;
      }
      final saved = await Navigator.of(context).push<RecommendationPlan>(
        MaterialPageRoute(
          builder: (_) => _DecisionEditor(
            entry: current!,
            revising: entry.state == PlanningState.confirmed,
            gateway: _gateway,
          ),
        ),
      );
      if (mounted && saved != null) await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final entries = plan?.entries ?? const <RecommendationEntry>[];
    final completed =
        entries.isNotEmpty &&
        entries.every((entry) => entry.state == PlanningState.processed);
    final confirmedCount = entries
        .where(
          (entry) =>
              entry.state == PlanningState.confirmed ||
              entry.state == PlanningState.processed,
        )
        .length;
    final query = _categorySearch.text.trim().toLowerCase();
    final visible = entries.where((entry) {
      if (!entry.breadCategoryName.toLowerCase().contains(query)) return false;
      return switch (_filter) {
        _PlanFilter.all => true,
        _PlanFilter.unconfirmed => entry.state == PlanningState.unconfirmed,
        _PlanFilter.confirmed => entry.state != PlanningState.unconfirmed,
      };
    }).toList();
    final restockCount = _restock?.shortages.length ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Production Planning')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Production date',
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                        Text(
                          _date ?? (_loading ? 'Loading...' : 'Unavailable'),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _loading || _busy ? null : _chooseDate,
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: const Text('Change'),
                  ),
                ],
              ),
              if (_loading || _busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                const SizedBox(height: 8),
                BakeryNotice(_error!, kind: BakeryNoticeKind.error),
                TextButton(
                  onPressed: _loading ? null : _load,
                  child: const Text('Retry'),
                ),
              ],
              if (_missingPrediction && !_loading)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: BakeryNotice(
                    'No predictions available for this date.',
                  ),
                ),
              if (plan != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$confirmedCount of ${entries.length} categories confirmed',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const Tooltip(
                      message: 'Confirming a plan does not deduct inventory.',
                      child: Icon(Icons.info_outline, size: 20),
                    ),
                  ],
                ),
                if (completed)
                  const BakeryNotice(
                    'Production completed. Plans are read-only.',
                  ),
                if (plan.hasShortage) ...[
                  const SizedBox(height: 8),
                  BakeryNotice(
                    'Confirmed commitments exceed valid stock for '
                    '${plan.shortages.length} ingredient(s). New recommendations '
                    'are paused until stock or decisions change.',
                    kind: BakeryNoticeKind.warning,
                  ),
                  TextButton.icon(
                    onPressed: () => _showCommitmentShortages(plan),
                    icon: const Icon(Icons.warning_amber_outlined),
                    label: const Text('View confirmed-stock shortage'),
                  ),
                ],
                if (_restockError != null)
                  BakeryNotice(
                    'Desired-stock preview unavailable: $_restockError',
                    kind: BakeryNoticeKind.warning,
                  ),
                if (restockCount > 0) ...[
                  const SizedBox(height: 8),
                  Card(
                    child: ListTile(
                      dense: true,
                      leading: const Icon(Icons.inventory_2_outlined),
                      title: Text(
                        '$restockCount ingredient(s) need more stock',
                      ),
                      subtitle: const Text(
                        'For desired quantities across all categories',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _showRestockDetails,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  'Category plans',
                  style: Theme.of(context).textTheme.titleLarge,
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
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final (filter, label) in [
                      (_PlanFilter.all, 'All'),
                      (_PlanFilter.unconfirmed, 'Unconfirmed'),
                      (_PlanFilter.confirmed, 'Confirmed'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _filter == filter,
                        onSelected: (_) {
                          FocusScope.of(context).unfocus();
                          setState(() => _filter = filter);
                        },
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '${visible.length} of ${entries.length} categories',
                  ),
                ),
                if (visible.isEmpty)
                  const BakeryNotice(
                    'No categories match this search and filter.',
                  ),
                for (final entry in visible)
                  _PlanCard(
                    entry: entry,
                    commitmentShortage: plan.hasShortage,
                    canEdit:
                        _editable &&
                        !completed &&
                        !plan.hasShortage &&
                        entry.state != PlanningState.processed,
                    onEdit: () => _edit(entry),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showCommitmentShortages(RecommendationPlan plan) =>
      showModalBottomSheet<void>(
        context: context,
        builder: (context) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(
                  'Confirmed-stock shortage',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'Outstanding confirmed quantities exceed valid stock.',
                ),
                for (final shortage in plan.shortages)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(shortage.name),
                    subtitle: Text('${_grams(shortage.shortageGrams)} g short'),
                  ),
              ],
            ),
          ),
        ),
      );
}

String _grams(num value) {
  final fixed = value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  final parts = fixed.split('.');
  final digits = parts[0];
  final grouped = digits.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (match) => ',',
  );
  return parts.length == 2 ? '$grouped.${parts[1]}' : grouped;
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.entry,
    required this.commitmentShortage,
    required this.canEdit,
    required this.onEdit,
  });
  final RecommendationEntry entry;
  final bool commitmentShortage;
  final bool canEdit;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final confirmed = entry.state == PlanningState.confirmed;
    final processed = entry.state == PlanningState.processed;
    final color = processed
        ? Theme.of(context).colorScheme.surfaceContainerLow
        : BakeryColors.surface;
    final statusColor = confirmed
        ? Colors.green.shade900
        : processed
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : Colors.brown.shade800;
    final recommendation = entry.recommendedProduction;
    final recommendationText = recommendation == null
        ? commitmentShortage
              ? 'Unavailable: confirmed stock shortage'
              : 'Unavailable: refresh plan'
        : '$recommendation units';
    return Card(
      color: color,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              entry.breadCategoryName,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  confirmed
                      ? Icons.check_circle
                      : processed
                      ? Icons.lock_outline
                      : Icons.schedule,
                  size: 18,
                  color: statusColor,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    confirmed
                        ? 'Confirmed decision'
                        : processed
                        ? 'Production completed'
                        : 'Needs confirmation',
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final values = [
                  ('Predicted', '${entry.predictedUnitsSold} units'),
                  (
                    confirmed || processed
                        ? 'Saved recommendation'
                        : 'Current recommendation',
                    recommendationText,
                  ),
                  (
                    'Confirmed',
                    entry.finalSelectedQty == null
                        ? 'Not confirmed'
                        : '${entry.finalSelectedQty} units',
                  ),
                ];
                final narrow =
                    constraints.maxWidth < 320 ||
                    MediaQuery.textScalerOf(context).scale(1) > 1.3;
                return Wrap(
                  spacing: 8,
                  runSpacing: 10,
                  children: [
                    for (final (label, value) in values)
                      SizedBox(
                        width: narrow
                            ? (constraints.maxWidth - 8) / 2
                            : (constraints.maxWidth - 16) / 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: MediaQuery.textScalerOf(
                                context,
                              ).scale(40),
                              child: Text(
                                label,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            Text(
                              value,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight:
                                        label == 'Confirmed' && confirmed
                                        ? FontWeight.bold
                                        : null,
                                  ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
            if (commitmentShortage)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Stock shortage affects this date; confirmation paused.',
                ),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              shape: const Border(
                top: BorderSide(color: BakeryColors.divider),
                bottom: BorderSide(color: BakeryColors.divider),
              ),
              collapsedShape: const Border(
                top: BorderSide(color: BakeryColors.divider),
                bottom: BorderSide(color: BakeryColors.divider),
              ),
              title: const Text('Planning details'),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    entry.predictionMode == 'COLD_START'
                        ? 'Cold-start: low-confidence heuristic estimate'
                        : '${entry.lowConfidence ? 'Low Confidence' : 'Model agreement'}: '
                              '${entry.confidence!.toStringAsFixed(1)}%',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${confirmed || processed ? 'Maximum when confirmed' : 'Maximum with available ingredients'}: '
                        '${entry.maxProducible?.toString() ?? 'Unavailable'} units',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const Tooltip(
                      message:
                          'Confirmed quantities and earlier recommendations reserve shared stock for planning. Confirmation does not deduct stock.',
                      child: Icon(Icons.info_outline, size: 18),
                    ),
                  ],
                ),
                for (final ingredient in entry.ingredientRequirements)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${ingredient.name}: ${_grams(ingredient.gramsPerUnit)} g/unit',
                    ),
                  ),
              ],
            ),
            if (canEdit)
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  onPressed: onEdit,
                  child: Text(
                    confirmed ? 'Revise Decision' : 'Confirm Production',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DecisionEditor extends StatefulWidget {
  const _DecisionEditor({
    required this.entry,
    required this.revising,
    required this.gateway,
  });
  final RecommendationEntry entry;
  final bool revising;
  final RecommendationGateway gateway;

  @override
  State<_DecisionEditor> createState() => _DecisionEditorState();
}

class _DecisionEditorState extends State<_DecisionEditor> {
  late final TextEditingController _quantity = TextEditingController(
    text: widget.entry.recommendedProduction.toString(),
  );
  final TextEditingController _reason = TextEditingController();
  String _option = 'ACCEPT_RECOMMENDATION';
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _quantity.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final recommended = widget.entry.recommendedProduction!;
    final selected = _option == 'ACCEPT_RECOMMENDATION'
        ? recommended
        : int.tryParse(_quantity.text.trim());
    final reason = _option == 'ACCEPT_RECOMMENDATION'
        ? null
        : _reason.text.trim();
    if (selected == null ||
        selected < 0 ||
        (_option == 'REDUCE' && selected >= recommended) ||
        (_option != 'ACCEPT_RECOMMENDATION' &&
            (reason == null || reason.isEmpty))) {
      setState(
        () =>
            _error = 'Enter a valid whole quantity and reason for this option.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.gateway.confirm(
        predictionId: widget.entry.predictionId,
        finalSelectedQty: selected,
        selectedOption: _option,
        decisionReason: reason,
      );
      if (mounted) Navigator.pop(context, updated);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Unable to save the decision. Refresh and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.revising ? 'Revise Decision' : 'Confirm Production'),
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.entry.breadCategoryName,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            'Current recommendation: ${widget.entry.recommendedProduction} units',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          Text(
            'Sequential maximum: ${widget.entry.maxProducible} units',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _option,
            decoration: const InputDecoration(labelText: 'Decision'),
            items: const [
              DropdownMenuItem(
                value: 'ACCEPT_RECOMMENDATION',
                child: Text('Accept recommendation'),
              ),
              DropdownMenuItem(value: 'REDUCE', child: Text('Reduce quantity')),
              DropdownMenuItem(
                value: 'MANUAL_OVERRIDE',
                child: Text('Manual override'),
              ),
            ],
            onChanged: _saving
                ? null
                : (value) => setState(() => _option = value!),
          ),
          const SizedBox(height: 12),
          if (_option != 'ACCEPT_RECOMMENDATION') ...[
            TextField(
              controller: _quantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Selected whole units',
              ),
            ),
            TextField(
              controller: _reason,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
          ],
          if (_option == 'MANUAL_OVERRIDE')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'An override may redistribute unconfirmed recommendations. The server checks all confirmed commitments and valid stock.',
              ),
            ),
          const SizedBox(height: 16),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (_saving) const Center(child: CircularProgressIndicator()),
          FilledButton(
            key: const Key('save-production-decision'),
            onPressed: _saving ? null : _save,
            child: Text(
              widget.revising ? 'Save Revision' : 'Confirm Production',
            ),
          ),
        ],
      ),
    ),
  );
}
