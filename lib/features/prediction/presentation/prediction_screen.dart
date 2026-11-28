import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../../profile/domain/user_profile.dart';
import '../data/prediction_service.dart';
import '../domain/daily_prediction.dart';
import 'seven_day_preview_screen.dart';

enum _PredictionFilter { all, model, coldStart, lowConfidence }

class PredictionScreen extends StatefulWidget {
  const PredictionScreen({
    required this.role,
    this.gateway,
    this.initialDate,
    super.key,
  });

  final UserRole role;
  final PredictionGateway? gateway;
  final String? initialDate;

  @override
  State<PredictionScreen> createState() => _PredictionScreenState();
}

class _PredictionScreenState extends State<PredictionScreen> {
  late final PredictionGateway _gateway;
  String? _tomorrowDate;
  String? _selectedDate;
  List<DailyPrediction> _predictions = const [];
  String? _error;
  bool _loading = true;
  bool _generating = false;
  int _loadVersion = 0;
  final TextEditingController _categorySearch = TextEditingController();
  _PredictionFilter _filter = _PredictionFilter.all;
  String? get _todayDate {
    final tomorrow = DateTime.tryParse(_tomorrowDate ?? '');
    return tomorrow
        ?.subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
  }

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? PredictionService();
    _selectedDate = widget.initialDate;
    _load();
  }

  @override
  void dispose() {
    _categorySearch.dispose();
    if (widget.gateway == null) (_gateway as PredictionService).close();
    super.dispose();
  }

  Future<void> _load() async {
    final version = ++_loadVersion;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final next = await _gateway.getNextDayState();
      final date = _selectedDate ?? next.targetDate;
      final predictions = date == next.targetDate
          ? next.predictions
          : await _gateway.getByDate(date);
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _tomorrowDate = next.targetDate;
        _selectedDate = date;
        _predictions = predictions;
      });
    } catch (error) {
      if (!mounted || version != _loadVersion) return;
      setState(() => _error = _message(error));
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _chooseDate() async {
    final tomorrow = DateTime.tryParse(_tomorrowDate ?? '');
    final selected = DateTime.tryParse(_selectedDate ?? '');
    if (tomorrow == null || selected == null || _generating) return;
    final date = await showDatePicker(
      context: context,
      initialDate: selected,
      firstDate: DateTime(2000),
      lastDate: tomorrow,
      helpText: 'View saved predictions',
    );
    if (date == null || !mounted) return;
    final formatted =
        '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
    if (formatted == _selectedDate) return;
    setState(() {
      _selectedDate = formatted;
      _predictions = const [];
    });
    await _load();
  }

  Future<void> _generate() async {
    if (_generating ||
        _loading ||
        widget.role != UserRole.bakeryManager ||
        _selectedDate == null ||
        (_selectedDate != _tomorrowDate && _selectedDate != _todayDate) ||
        _predictions.isNotEmpty) {
      return;
    }
    setState(() {
      _generating = true;
      _error = null;
    });
    try {
      if (_selectedDate == _todayDate) {
        await _gateway.generateForDate(_selectedDate!);
      } else {
        await _gateway.generateNextDay();
      }
      if (mounted) await _load();
    } catch (error) {
      if (!mounted) return;
      if (error is ApiException && error.code == 'PREDICTION_ALREADY_EXISTS') {
        await _load();
      } else {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  String _message(Object error) {
    if (error is ApiException) return error.message;
    if (error is FormatException) return error.message;
    return 'Unable to load predictions. Please try again.';
  }

  @override
  Widget build(BuildContext context) {
    final query = _categorySearch.text.trim().toLowerCase();
    final visiblePredictions = _predictions.where((prediction) {
      if (!prediction.breadCategoryName.toLowerCase().contains(query)) {
        return false;
      }
      return switch (_filter) {
        _PredictionFilter.all => true,
        _PredictionFilter.model => prediction.mode == PredictionMode.model,
        _PredictionFilter.coldStart =>
          prediction.mode == PredictionMode.coldStart,
        _PredictionFilter.lowConfidence => prediction.isLowConfidence,
      };
    }).toList();
    final isTomorrow = _selectedDate != null && _selectedDate == _tomorrowDate;
    final isToday = _selectedDate != null && _selectedDate == _todayDate;
    final canGenerate =
        widget.role == UserRole.bakeryManager &&
        (isTomorrow || isToday) &&
        _predictions.isEmpty &&
        !_generating &&
        !_loading;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Demand Prediction'),
        actions: [
          if (widget.role == UserRole.bakeryManager)
            IconButton(
              tooltip: 'Demand preview',
              icon: const Icon(Icons.bar_chart),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SevenDayPreviewScreen(),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                isTomorrow
                    ? 'Next bakery date'
                    : isToday
                    ? 'Today · Same-day estimate'
                    : 'Selected bakery date',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              Text(
                _selectedDate ?? (_loading ? 'Loading...' : 'Unavailable'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _tomorrowDate == null || _generating
                    ? null
                    : _chooseDate,
                icon: const Icon(Icons.calendar_month_outlined),
                label: const Text('Choose date'),
              ),
              const SizedBox(height: 8),
              const SizedBox.shrink(),
              if (_error != null) ...[
                const SizedBox(height: 16),
                BakeryNotice(_error!, kind: BakeryNoticeKind.error),
                TextButton(onPressed: _load, child: const Text('Retry')),
              ],
              if (_loading || _generating) ...[
                const SizedBox(height: 16),
                const Center(child: CircularProgressIndicator()),
              ],
              if (!_loading &&
                  _error == null &&
                  _selectedDate != null &&
                  _predictions.isEmpty) ...[
                const SizedBox(height: 24),
                const BakeryNotice(
                  'No prediction has been saved for this date.',
                ),
                if (widget.role == UserRole.bakeryManager &&
                    (isTomorrow || isToday)) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: canGenerate ? _generate : null,
                    icon: const Icon(Icons.auto_graph),
                    label: Text(
                      isToday
                          ? 'Generate Same-day Estimate'
                          : 'Generate Prediction',
                    ),
                  ),
                ],
              ],
              if (!_loading && _predictions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  '${_predictions.length} saved categories',
                  style: Theme.of(context).textTheme.titleMedium,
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
                      (_PredictionFilter.all, 'All'),
                      (_PredictionFilter.model, 'Model-based'),
                      (_PredictionFilter.coldStart, 'Cold start'),
                      (_PredictionFilter.lowConfidence, 'Low confidence'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _filter == filter,
                        onSelected: (_) => setState(() => _filter = filter),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${visiblePredictions.length} of ${_predictions.length} categories',
                ),
                if (visiblePredictions.isEmpty) ...[
                  const SizedBox(height: 8),
                  const BakeryNotice(
                    'No bread categories match this search and filter.',
                  ),
                  TextButton.icon(
                    onPressed: () {
                      _categorySearch.clear();
                      setState(() => _filter = _PredictionFilter.all);
                    },
                    icon: const Icon(Icons.filter_alt_off_outlined),
                    label: const Text('Clear filters'),
                  ),
                ],
                for (final prediction in visiblePredictions)
                  _PredictionCard(prediction: prediction),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PredictionCard extends StatelessWidget {
  const _PredictionCard({required this.prediction});

  final DailyPrediction prediction;

  @override
  Widget build(BuildContext context) {
    final factors = prediction.factors;
    final factorText = factors == null
        ? null
        : [
                ('Weekday', factors['weekdayFactor']),
                ('Monsoon', factors['monsoonFactor']),
                ('Weather', factors['weatherFactor']),
                ('Holiday', factors['holidayFactor']),
              ]
              .where((item) => item.$2 is num)
              .map((item) => '${item.$1} ${item.$2}')
              .join(' · ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              prediction.breadCategoryName,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (prediction.isSameDayEstimate)
              const BakeryStatusChip(
                'Same-day estimate',
                icon: Icons.today_outlined,
              ),
            const SizedBox(height: 8),
            BakeryMetric(
              'Predicted sales',
              '${prediction.predictedUnitsSold} units',
              icon: Icons.auto_graph,
            ),
            const SizedBox(height: 4),
            BakeryStatusChip(
              prediction.mode == PredictionMode.model
                  ? 'Random Forest'
                  : prediction.contextSnapshot?['baseSource'] ==
                        'OBSERVATION_MEAN'
                  ? 'Estimated from sales history'
                  : 'Cold start',
              icon: Icons.model_training,
            ),
            Text(
              prediction.mode == PredictionMode.model
                  ? 'Tree agreement ${prediction.confidence!.toStringAsFixed(1)}% · ${prediction.confidenceLabel}'
                  : prediction.confidenceLabel,
            ),
            if (factorText != null && factorText.isNotEmpty) ...[
              const SizedBox(height: 8),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Prediction context'),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(factorText),
                  ),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Tree agreement is not forecast accuracy.'),
                  ),
                ],
              ),
            ],
            if (prediction.usedWeatherFallback ||
                prediction.usedCalendarFallback) ...[
              const SizedBox(height: 8),
              Text(
                [
                  if (prediction.usedWeatherFallback) 'Weather fallback used',
                  if (prediction.usedCalendarFallback) 'Calendar fallback used',
                ].join(' · '),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
