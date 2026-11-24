import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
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
      if (item.breadCategoryId == model.breadCategoryId &&
          item.modelType == ModelType.randomForest &&
          item.lifecycleStatus == ModelStatus.active) {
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

  Widget _metricTile(String label, String value) => Card(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Text(value, style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    ),
  );

  Widget _metricTiles(ModelEvaluationReview evaluation) => Column(
    children: [
      Row(
        children: [
          Expanded(child: _metricTile('MAE', _metric(evaluation.mae))),
          Expanded(child: _metricTile('RMSE', _metric(evaluation.rmse))),
        ],
      ),
      Row(
        children: [
          Expanded(
            child: _metricTile('MAPE', _metric(evaluation.mape, suffix: '%')),
          ),
          Expanded(child: _metricTile('RÂ²', _metric(evaluation.rSquared))),
        ],
      ),
    ],
  );

  Widget _comparisonRow(String label, ModelEvaluationReview evaluation) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 50, child: Text(label)),
            Expanded(
              flex: 25,
              child: Text(_metric(evaluation.mae), textAlign: TextAlign.right),
            ),
            Expanded(
              flex: 25,
              child: Text(_metric(evaluation.rmse), textAlign: TextAlign.right),
            ),
          ],
        ),
      );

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
                item.modelType == ModelType.linearRegression &&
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
                  '${model.breadCategoryName} Â· v${model.version}',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      model.modelType == ModelType.randomForest
                          ? 'Random Forest'
                          : 'Linear Regression',
                    ),
                    Chip(
                      label: Text(model.lifecycleStatus.name.toUpperCase()),
                      avatar: Icon(
                        model.lifecycleStatus == ModelStatus.active
                            ? Icons.check_circle
                            : Icons.circle_outlined,
                        size: 16,
                      ),
                      backgroundColor:
                          model.lifecycleStatus == ModelStatus.active
                          ? const Color(0xFFE7F4E9)
                          : null,
                    ),
                  ],
                ),
                if (model.isHistoricalSimulationModel)
                  Text(
                    model.historicalSelectedFromDate == null
                        ? 'Historical simulation candidate; simulated sales provenance is retained.'
                        : 'Used for saved simulated operations from ${model.historicalSelectedFromDate}. This is not the current active model.',
                  ),
                Text(
                  model.targetDefinition == 'DEMAND_SOLD_PLUS_LOST_V2'
                      ? 'Target: Sold + lost sales'
                      : 'Target: Sold units (legacy)',
                ),
                if ((model.trainingOriginCounts?['IMPORTED_HISTORICAL'] ?? 0) >
                        0 ||
                    (model.trainingOriginCounts?['SIMULATION_GENERATED'] ?? 0) >
                        0)
                  Wrap(
                    spacing: 6,
                    children: [
                      if ((model.trainingOriginCounts?['IMPORTED_HISTORICAL'] ??
                              0) >
                          0)
                        const Chip(label: Text('Imported history')),
                      if ((model.trainingOriginCounts?['SIMULATION_GENERATED'] ??
                              0) >
                          0)
                        const Chip(label: Text('Synthetic history')),
                    ],
                  ),
                const SizedBox(height: 12),
                if (evaluation == null)
                  const Card(
                    color: Colors.white,
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Evaluation required'),
                    ),
                  )
                else ...[
                  Text(
                    evaluation.targetDefinition == 'DEMAND_SOLD_PLUS_LOST_V2'
                        ? 'Demand evaluation (sold + lost sales)'
                        : 'Sales evaluation (legacy)',
                  ),
                  _metricTiles(evaluation),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Tooltip(
                      message:
                          'MAE and RMSE: lower is better. RÂ² can be negative and is not percentage accuracy.',
                      child: Icon(
                        Icons.info_outline,
                        semanticLabel: 'Metric guidance',
                      ),
                    ),
                  ),
                  Text(
                    'Common test: ${evaluation.holdoutStart} to ${evaluation.holdoutEnd} Â· ${evaluation.sampleCount} observations',
                  ),
                  Card(
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Model comparison',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Text(
                            'Shown comparisons share the saved holdout fingerprint, dates and sample count.',
                          ),
                          const SizedBox(height: 8),
                          const Row(
                            children: [
                              Expanded(flex: 50, child: Text('Model')),
                              Expanded(
                                flex: 25,
                                child: Text('MAE', textAlign: TextAlign.right),
                              ),
                              Expanded(
                                flex: 25,
                                child: Text('RMSE', textAlign: TextAlign.right),
                              ),
                            ],
                          ),
                          _comparisonRow(
                            model.modelType == ModelType.randomForest
                                ? 'Selected RF'
                                : 'Selected LR',
                            evaluation,
                          ),
                          if (baseline?.latestEvaluation != null &&
                              baseline!.id != model.id)
                            _comparisonRow(
                              'Paired LR',
                              baseline.latestEvaluation!,
                            ),
                          if (comparableActive?.latestEvaluation != null &&
                              comparableActive!.id != model.id)
                            _comparisonRow(
                              'Current active RF',
                              comparableActive.latestEvaluation!,
                            ),
                          if (active != null &&
                              comparableActive == null &&
                              model.isRandomForestCandidate)
                            const Text(
                              'Current active RF has no evaluation on this common holdout.',
                            ),
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            shape: const Border(),
                            collapsedShape: const Border(),
                            title: const Text('More comparison details'),
                            children: [
                              SizedBox(
                                width: double.infinity,
                                child: Text(
                                  'Selected MAPE: ${_metric(evaluation.mape, suffix: '%')} Â· RÂ²: ${_metric(evaluation.rSquared)}',
                                ),
                              ),
                              if (baseline?.latestEvaluation != null &&
                                  baseline!.id != model.id)
                                SizedBox(
                                  width: double.infinity,
                                  child: Text(
                                    'Paired LR MAPE: ${_metric(baseline.latestEvaluation!.mape, suffix: '%')} Â· RÂ²: ${_metric(baseline.latestEvaluation!.rSquared)}',
                                  ),
                                ),
                              if (comparableActive?.latestEvaluation != null &&
                                  comparableActive!.id != model.id)
                                SizedBox(
                                  width: double.infinity,
                                  child: Text(
                                    'Current active RF MAPE: ${_metric(comparableActive.latestEvaluation!.mape, suffix: '%')} Â· RÂ²: ${_metric(comparableActive.latestEvaluation!.rSquared)}',
                                  ),
                                ),
                            ],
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
                  title: const Text('Data and technical details'),
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Text(
                        'Training: ${model.trainingStart} to ${model.trainingEnd}',
                      ),
                    ),
                    if (model.holdoutStart != null)
                      SizedBox(
                        width: double.infinity,
                        child: Text(
                          'Reserved holdout starts ${model.holdoutStart}',
                        ),
                      ),
                    if (model.isHistoricalSimulationModel) ...[
                      SizedBox(
                        width: double.infinity,
                        child: Text('Historical source: ${model.historicalSourceReference}'),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: Text('Planning date: ${model.historicalPlanningDate ?? 'Unavailable'}'),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: Text('Historical selection: ${model.historicalSelectionReason ?? 'Comparison baseline'}'),
                      ),
                    ],
                    if (evaluation != null) ...[
                      SizedBox(
                        width: double.infinity,
                        child: Text(
                          'MAPE sample: ${evaluation.mapeSampleCount} nonzero actuals',
                        ),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: Text(
                          'Evaluation source: ${evaluation.evaluationLabel}',
                        ),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: Text(
                          'Holdout fingerprint: ${evaluation.holdoutFingerprint}',
                        ),
                      ),
                    ],
                    _originRows(
                      'Training observations',
                      model.trainingOriginCounts,
                    ),
                    _originRows(
                      'Initial holdout observations',
                      model.holdoutOriginCounts,
                    ),
                    const SizedBox(
                      width: double.infinity,
                      child: Text(
                        'Fit-sample count is not provided by this API.',
                      ),
                    ),
                    const SizedBox(
                      width: double.infinity,
                      child: Text(
                        'Historical comparator model ID is not provided by this API.',
                      ),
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
