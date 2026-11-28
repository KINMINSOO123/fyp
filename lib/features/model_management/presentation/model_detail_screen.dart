import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_theme.dart';
import '../data/model_management_service.dart';
import '../domain/model_review.dart';

class ModelDetailScreen extends StatefulWidget {
  const ModelDetailScreen({
    required this.modelId,
    required this.gateway,
    super.key,
  });
  final String modelId;
  final ModelManagementGateway gateway;

  @override
  State<ModelDetailScreen> createState() => _ModelDetailScreenState();
}

class _ModelDetailScreenState extends State<ModelDetailScreen> {
  ModelVersionReview? _model;
  List<ModelVersionReview> _categoryModels = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _message(Object error) {
    if (error is ApiException) return error.message;
    if (error is FormatException) return error.message;
    return 'Unable to load model details. Please try again.';
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _model = null;
      _categoryModels = [];
    });
    try {
      final model = await widget.gateway.getModel(widget.modelId);
      final versions = <ModelVersionReview>[];
      var pageNumber = 1;
      while (true) {
        final page = await widget.gateway.listModels(
          breadCategoryId: model.breadCategoryId,
          page: pageNumber,
        );
        versions.addAll(page.items);
        if (pageNumber * page.pageSize >= page.total) break;
        pageNumber++;
      }
      if (!mounted) return;
      setState(() {
        _model = model;
        _categoryModels = versions;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  ModelVersionReview? _matching(
    ModelVersionReview model,
    bool Function(ModelVersionReview) predicate,
  ) {
    final candidateEval = model.latestEvaluation;
    if (candidateEval == null) return null;
    for (final version in _categoryModels) {
      final evaluation = version.latestEvaluation;
      if (predicate(version) &&
          evaluation != null &&
          evaluation.targetDefinition == candidateEval.targetDefinition &&
          evaluation.holdoutFingerprint == candidateEval.holdoutFingerprint &&
          evaluation.holdoutStart == candidateEval.holdoutStart &&
          evaluation.holdoutEnd == candidateEval.holdoutEnd &&
          evaluation.sampleCount == candidateEval.sampleCount) {
        return version;
      }
    }
    return null;
  }

  ModelVersionReview? _activeFor(ModelVersionReview model) {
    for (final item in _categoryModels) {
      if (item.breadCategoryId == model.breadCategoryId && _inUse(item)) {
        return item;
      }
    }
    return null;
  }

  Future<bool> _confirm(String title, String description, String action) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: Text(description),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy || _loading) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _metric(double? value, {String suffix = ''}) =>
      value == null ? 'N/A' : '${value.toStringAsFixed(2)}$suffix';

  bool _inUse(ModelVersionReview model) =>
      model.lifecycleStatus == ModelStatus.active &&
      model.modelType == ModelType.randomForest &&
      !model.isHistoricalSimulationModel;

  String _modelName(ModelVersionReview model) =>
      model.modelType == ModelType.randomForest
      ? 'Random Forest'
      : 'Linear Regression';

  Widget _inUseBadge() => const Chip(
    label: Text('In use'),
    avatar: Icon(Icons.check_circle, color: BakeryColors.success, size: 16),
    backgroundColor: Color(0xFFE7F4E9),
    visualDensity: VisualDensity.compact,
  );

  String _period(String start, String end) {
    final first = DateTime.tryParse(start);
    final last = DateTime.tryParse(end);
    if (first == null || last == null) return '$start to $end';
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
    String dayMonth(DateTime date) => '${date.day} ${months[date.month - 1]}';
    final endLabel = '${dayMonth(last)} ${last.year}';
    if (first == last) return endLabel;
    final startLabel = first.year != last.year
        ? '${dayMonth(first)} ${first.year}'
        : first.month == last.month
        ? '${first.day}'
        : dayMonth(first);
    return '$startLabel\u2013$endLabel';
  }

  String? _testOrigin(ModelEvaluationReview evaluation) {
    final origins = evaluation.dataOrigins.toSet();
    if (origins.length > 1) return 'Mixed sales records';
    return switch (origins.firstOrNull) {
      'SIMULATION_GENERATED' => 'Simulated sales',
      'IMPORTED_HISTORICAL' => 'Imported sales history',
      'ACTUAL_TRANSACTION' => 'Actual sales',
      _ => null,
    };
  }

  Widget _performance(ModelEvaluationReview evaluation) {
    final text = Theme.of(context).textTheme;
    final origin = _testOrigin(evaluation);
    return Card(
      color: const Color(0xFFF3E7DD),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Prediction performance', style: text.titleMedium),
            const SizedBox(height: 8),
            Text(
              _metric(evaluation.mae, suffix: ' units'),
              style: text.headlineLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const Text('Average prediction error'),
            const SizedBox(height: 6),
            Text(
              'Average percentage error \u00b7 ${_metric(evaluation.mape, suffix: '%')}',
            ),
            const SizedBox(height: 10),
            Text(
              [
                _period(evaluation.holdoutStart, evaluation.holdoutEnd),
                '${evaluation.sampleCount} test ${evaluation.sampleCount == 1 ? 'record' : 'records'}',
                ?origin,
              ].join(' \u00b7 '),
              style: text.bodySmall,
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: const Text('More accuracy metrics'),
              children: [
                Text(
                  'RMSE \u00b7 ${_metric(evaluation.rmse, suffix: ' units')}',
                ),
                const Text(
                  'Gives more weight to larger errors. Lower is better.',
                ),
                const SizedBox(height: 8),
                Text('R\u00b2 \u00b7 ${_metric(evaluation.rSquared)}'),
                const Text(
                  'Shows how well the model explains variation in demand or sales. It can be negative.',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _comparisonRow(ModelVersionReview model, String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(label), if (_inUse(model)) _inUseBadge()],
          ),
        ),
        const SizedBox(width: 12),
        Text(
          _metric(model.latestEvaluation!.mae, suffix: ' units'),
          style: const TextStyle(fontWeight: FontWeight.w600),
          textAlign: TextAlign.right,
        ),
      ],
    ),
  );

  String _takeaway(ModelVersionReview model, ModelVersionReview peer) {
    final selected = model.latestEvaluation!.mae;
    final compared = peer.latestEvaluation!.mae;
    if (_metric(selected) == _metric(compared)) {
      return 'Both models averaged ${_metric(selected)} units of error on this test.';
    }
    final closer = selected < compared ? model : peer;
    final name = model.modelType == peer.modelType
        ? '${_modelName(closer)} (v${closer.version})'
        : _modelName(closer);
    final lower = closer == model ? selected : compared;
    final higher = closer == model ? compared : selected;
    return '$name was closer on this test: ${_metric(lower)} units average error compared with ${_metric(higher)} units.';
  }

  Widget _originRows(String label, Map<String, int>? counts) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    shape: const Border(),
    collapsedShape: const Border(),
    title: Text(label),
    children: counts == null
        ? [
            const SizedBox(
              width: double.infinity,
              child: Text('Origin counts unavailable.'),
            ),
          ]
        : [
            for (final (key, title) in const [
              ('ACTUAL_TRANSACTION', 'Actual transactions'),
              ('IMPORTED_HISTORICAL', 'Imported history'),
              ('SIMULATION_GENERATED', 'Simulated sales'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: Row(
                    children: [
                      Expanded(child: Text(title)),
                      Text(
                        counts.containsKey(key)
                            ? '${counts[key]} observations'
                            : 'N/A',
                      ),
                    ],
                  ),
                ),
              ),
          ],
  );

  @override
  Widget build(BuildContext context) {
    final model = _model;
    final active = model == null ? null : _activeFor(model);
    final comparableActive = model == null || active == null
        ? null
        : _matching(model, (item) => item.id == active.id);
    final baseline = model == null
        ? null
        : _matching(
            model,
            (item) =>
                item.id != model.id &&
                item.modelType != model.modelType &&
                item.trainingGroupId != null &&
                item.trainingGroupId == model.trainingGroupId,
          );
    final evaluation = model?.latestEvaluation;
    final canActivate =
        model != null &&
        model.isRandomForestCandidate &&
        model.targetDefinition == 'DEMAND_SOLD_PLUS_LOST_V2' &&
        evaluation != null &&
        evaluation.targetDefinition == 'DEMAND_SOLD_PLUS_LOST_V2' &&
        (active == null ||
            (comparableActive != null &&
                comparableActive.latestEvaluation?.targetDefinition ==
                    'DEMAND_SOLD_PLUS_LOST_V2' &&
                evaluation.mae <= comparableActive.latestEvaluation!.mae));
    return Scaffold(
      appBar: AppBar(title: const Text('Model Version')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (_loading || _busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                TextButton(
                  onPressed: _loading || _busy ? null : _load,
                  child: const Text('Retry'),
                ),
              ],
              if (model != null) ...[
                Text(
                  model.breadCategoryName,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('v${model.version} \u00b7 ${_modelName(model)}'),
                    if (_inUse(model))
                      _inUseBadge()
                    else
                      Chip(
                        label: Text(
                          model.isHistoricalSimulationModel &&
                                  model.lifecycleStatus == ModelStatus.active
                              ? 'Historical'
                              : model.lifecycleStatus == ModelStatus.candidate
                              ? 'Trial version'
                              : model.lifecycleStatus.name.toUpperCase(),
                        ),
                      ),
                  ],
                ),
                Text(
                  model.targetDefinition == 'DEMAND_SOLD_PLUS_LOST_V2'
                      ? 'Predicts demand (sold + lost sales)'
                      : 'Predicts units sold',
                ),
                const SizedBox(height: 12),
                if (evaluation == null)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Evaluation required'),
                    ),
                  )
                else ...[
                  _performance(evaluation),
                  Card(
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Model comparison',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          const Text('Average error \u00b7 Lower is better'),
                          const Divider(),
                          _comparisonRow(
                            model,
                            model.modelType == ModelType.linearRegression &&
                                    baseline != null
                                ? 'Linear Regression (baseline)'
                                : '${_modelName(model)} (v${model.version})',
                          ),
                          if (baseline != null) ...[
                            const Divider(),
                            _comparisonRow(
                              baseline,
                              baseline.modelType == ModelType.linearRegression
                                  ? 'Linear Regression (baseline)'
                                  : 'Random Forest (v${baseline.version})',
                            ),
                            const SizedBox(height: 8),
                            Text(_takeaway(model, baseline)),
                          ],
                          if (comparableActive != null &&
                              comparableActive.id != model.id &&
                              comparableActive.id != baseline?.id) ...[
                            const Divider(),
                            _comparisonRow(
                              comparableActive,
                              'Random Forest (v${comparableActive.version})',
                            ),
                            if (baseline == null)
                              Text(_takeaway(model, comparableActive)),
                          ],
                          if (baseline == null &&
                              (comparableActive == null ||
                                  comparableActive.id == model.id))
                            const Text(
                              'No other model has results on the same test records.',
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: const Text('Dates and data'),
                  children: [
                    Text(
                      'Training period: ${_period(model.trainingStart, model.trainingEnd)}',
                    ),
                    if (evaluation != null) ...[
                      Text(
                        'Testing period: ${_period(evaluation.holdoutStart, evaluation.holdoutEnd)}',
                      ),
                      Text('Test records: ${evaluation.sampleCount}'),
                      if (_testOrigin(evaluation) case final origin?)
                        Text('Tested on ${origin.toLowerCase()}'),
                    ] else if (model.holdoutStart case final start?)
                      Text('Testing start: ${_period(start, start)}'),
                    if (model.trainingOriginCounts != null)
                      _originRows('Training data', model.trainingOriginCounts),
                    if (model.holdoutOriginCounts != null)
                      _originRows(
                        'Testing data (initial split)',
                        model.holdoutOriginCounts,
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                if (model.isRandomForestCandidate) ...[
                  if (evaluation == null)
                    FilledButton.icon(
                      onPressed: _loading || _busy
                          ? null
                          : () => _run(
                              () => widget.gateway.evaluate(model.id),
                              'Evaluation saved. Review the common test set.',
                            ),
                      icon: const Icon(Icons.assessment_outlined),
                      label: const Text('Evaluate candidate'),
                    ),
                  if (evaluation != null)
                    FilledButton.icon(
                      onPressed: !_loading && !_busy && canActivate
                          ? () async {
                              final description = active == null
                                  ? 'Activate this first Random Forest model with MAE ${_metric(evaluation.mae)} on ${evaluation.holdoutStart} to ${evaluation.holdoutEnd}?'
                                  : 'Candidate MAE ${_metric(evaluation.mae)} versus active MAE ${_metric(comparableActive!.latestEvaluation!.mae)} on the same test set (${evaluation.holdoutStart} to ${evaluation.holdoutEnd}). Activate this candidate?';
                              if (!await _confirm(
                                    'Activate candidate?',
                                    description,
                                    'Activate',
                                  ) ||
                                  !mounted) {
                                return;
                              }
                              await _run(
                                () => widget.gateway.activate(
                                  model.id,
                                  evaluation.id,
                                ),
                                'Candidate activated.',
                              );
                            }
                          : null,
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Activate candidate'),
                    ),
                  if (evaluation != null)
                    OutlinedButton.icon(
                      onPressed: _loading || _busy
                          ? null
                          : () => _run(
                              () => widget.gateway.evaluate(model.id),
                              'Evaluation saved. Review the common test set.',
                            ),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Re-evaluate'),
                    ),
                  if (evaluation != null && canActivate)
                    const Text(
                      'Eligible for activation under the current MAE comparison.',
                    ),
                  if (evaluation != null &&
                      !canActivate &&
                      active != null &&
                      comparableActive == null)
                    const Text(
                      'Activation unavailable: no verified common-holdout active RF evaluation.',
                    ),
                  if (evaluation != null &&
                      active != null &&
                      comparableActive != null &&
                      evaluation.mae > comparableActive.latestEvaluation!.mae)
                    const Text(
                      'Activation blocked: candidate MAE is higher than the active model on the same test set.',
                    ),
                ],
                if (model.isRestorableType)
                  FilledButton.icon(
                    onPressed: _loading || _busy
                        ? null
                        : () async {
                            if (!await _confirm(
                                  'Restore model?',
                                  'Restore this retained Random Forest version? The server will recheck its artifact, evaluation and current active version.',
                                  'Restore',
                                ) ||
                                !mounted) {
                              return;
                            }
                            await _run(
                              () => widget.gateway.restore(model.id),
                              'Previous model restored.',
                            );
                          },
                    icon: const Icon(Icons.history),
                    label: const Text('Restore Previous Model'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
