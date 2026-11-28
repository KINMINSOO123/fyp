import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';

String previewQuantity(num value) => value
    .toStringAsFixed(0)
    .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');

String previewDate(String value, {bool short = false}) {
  final date = DateTime.parse(value);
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
  return '${date.day} ${months[date.month - 1]}${short ? '' : ' ${date.year}'}';
}

String previewComparison(num previous, num predicted, {int recordedDays = 7}) {
  final forecast = recordedDays == 7 ? predicted : predicted / 7;
  final recorded = recordedDays == 7 ? previous : previous / recordedDays;
  final difference = forecast - recorded;
  final arrow = difference > 0
      ? '↑ '
      : difference < 0
      ? '↓ '
      : '';
  if (recorded == 0) {
    final units = recordedDays == 7
        ? previewQuantity(forecast)
        : forecast.toStringAsFixed(1);
    return '$arrow$units ${recordedDays == 7 ? 'units' : 'units/day'}';
  }
  final change = difference.abs() / recorded * 100;
  final percentage = change > 0 && change < .1
      ? '<0.1'
      : change.toStringAsFixed(1);
  if (recordedDays < 7) {
    if (difference == 0) return 'Daily demand unchanged';
    return 'Daily demand ${difference > 0 ? 'up' : 'down'} $percentage%';
  }
  return '$arrow$percentage%';
}

class SevenDayPreviewScreen extends StatefulWidget {
  const SevenDayPreviewScreen({super.key, this.api});
  final ApiClient? api;
  @override
  State<SevenDayPreviewScreen> createState() => _SevenDayPreviewScreenState();
}

class _SevenDayPreviewScreenState extends State<SevenDayPreviewScreen> {
  late final _api = widget.api ?? ApiClient();
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;
  bool _wasCurrent = false;
  bool _requestInFlight = false;
  bool _refreshPending = false;
  int _horizon = 7;
  int? _loadedHorizon;

  void _selectHorizon(Set<int> selection) {
    final horizon = selection.single;
    if (horizon == _horizon) return;
    setState(() {
      _horizon = horizon;
      _loading = true;
      _error = null;
    });
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && !_wasCurrent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    _wasCurrent = current;
  }

  @override
  void dispose() {
    if (widget.api == null) _api.close();
    super.dispose();
  }

  Future<void> _load() async {
    if (_requestInFlight) {
      _refreshPending = true;
      return;
    }
    _requestInFlight = true;
    final horizon = _horizon;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = horizon == 7
          ? await _api.getJson('/api/predictions/preview/seven-days')
          : await _api.getJson(
              '/api/predictions/preview/thirty-days',
              timeout: const Duration(seconds: 45),
            );
      final data = response['data'];
      if (data is! Map<String, dynamic> ||
          data['categories'] is! List ||
          data['unavailable'] is! List) {
        throw const FormatException('Invalid preview.');
      }
      if (mounted && _horizon == horizon) {
        setState(() {
          _data = data;
          _loadedHorizon = horizon;
        });
      }
    } catch (_) {
      if (mounted && _horizon == horizon) {
        setState(() => _error = 'Preview unavailable. Please try again.');
      }
    } finally {
      _requestInFlight = false;
      if (mounted) {
        setState(() => _loading = false);
        if (_refreshPending) {
          _refreshPending = false;
          await _load();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Demand preview')),
    body: SafeArea(
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 7, label: Text('7 days')),
                  ButtonSegment(value: 30, label: Text('30 days')),
                ],
                selected: {_horizon},
                onSelectionChanged: _selectHorizon,
              ),
            ),
            const SizedBox(height: 12),
            if (_loading && _loadedHorizon == _horizon)
              const LinearProgressIndicator(),
            if (_loading && _loadedHorizon != _horizon)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null) ...[
              Text(_error!),
              TextButton(onPressed: _load, child: const Text('Retry')),
            ],
            if (_data != null)
              Visibility(
                visible: _loadedHorizon == _horizon && _error == null,
                maintainState: true,
                child: SevenDayPreviewContent(data: _data!),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Presentation only: changing the selection never generates operational records.
class SevenDayPreviewContent extends StatefulWidget {
  const SevenDayPreviewContent({super.key, required this.data});
  final Map<String, dynamic> data;
  @override
  State<SevenDayPreviewContent> createState() => _SevenDayPreviewContentState();
}

class _SevenDayPreviewContentState extends State<SevenDayPreviewContent> {
  String? _categoryId;
  String? _unavailableCategory;
  int _day = 0;

  @override
  void didUpdateWidget(covariant SevenDayPreviewContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data['horizon'] != widget.data['horizon']) _day = 0;
    final id = _categoryId;
    if (id == null) return;
    final categories = (widget.data['categories'] as List).cast<Map>();
    if (categories.any((category) => category['breadCategoryId'] == id)) return;
    final oldCategory = (oldWidget.data['categories'] as List)
        .cast<Map>()
        .firstWhere((category) => category['breadCategoryId'] == id);
    _unavailableCategory = oldCategory['breadCategoryName'] as String;
    _categoryId = null;
    _day = 0;
  }

  void _selectCategory(String? id) {
    setState(() {
      _categoryId = id;
      _unavailableCategory = null;
      _day = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categories = (widget.data['categories'] as List)
        .cast<Map<String, dynamic>>();
    final unavailable = widget.data['unavailable'] as List;
    if (categories.isEmpty) {
      return const Text(
        'No bread forecasts available. Please try again later.',
      );
    }
    final allCategories = _categoryId == null;
    final selected = allCategories
        ? categories
        : [
            categories.firstWhere(
              (row) => row['breadCategoryId'] == _categoryId,
            ),
          ];
    final scope = allCategories
        ? 'All bread categories'
        : '${selected.first['breadCategoryName']}';
    final partial = allCategories && unavailable.isNotEmpty;
    final days = (selected.first['days'] as List).map((value) {
      final date = (value as Map)['targetDate'];
      return <String, dynamic>{
        'targetDate': date,
        'units': selected.fold<int>(0, (total, category) {
          final match = (category['days'] as List).cast<Map>().where(
            (day) => day['targetDate'] == date,
          );
          return total + (match.single['predictedUnitsSold'] as int);
        }),
      };
    }).toList();
    final horizon = days.length;
    final monthly = horizon == 30;
    final total = days.fold<int>(0, (sum, day) => sum + (day['units'] as int));
    final leftovers = <_LeftoversDay>[];
    for (var i = 0; i < horizon; i++) {
      var units = 0;
      var confirmed = 0;
      var recent = 0;
      for (final category in selected) {
        final day = (category['days'] as List)[i] as Map;
        final estimate = day['projectedLeftovers'];
        if (estimate is! int) continue;
        if (day['productionSource'] == 'CONFIRMED_PLAN') {
          confirmed++;
        } else if (day['productionSource'] == 'RECENT_PRODUCTION') {
          recent++;
        } else {
          continue;
        }
        units += estimate;
      }
      leftovers.add((
        date: days[i]['targetDate'] as String,
        units: units,
        confirmed: confirmed,
        recent: recent,
        missing: selected.length - confirmed - recent,
      ));
    }
    final recordedByDate = <String, int>{};
    var salesOnly = false;
    for (final category in selected) {
      final history = category['previousWeek'] as Map?;
      for (final row in (history?['daily'] as List? ?? const []).cast<Map>()) {
        final date = row['date'] as String;
        recordedByDate.update(
          date,
          (units) => units + (row['units'] as int),
          ifAbsent: () => row['units'] as int,
        );
        salesOnly |= row['salesOnly'] == true;
      }
    }
    final previous = recordedByDate.values.fold(0, (sum, units) => sum + units);
    final recordedDays = recordedByDate.length;
    final recordedWindow = (widget.data['recordedWindow'] as List? ?? const [])
        .cast<Map>();
    final dailyComparison =
        recordedDays > 0 && (monthly || recordedDays < horizon);
    final recordedAverage = recordedDays == 0 ? null : previous / recordedDays;
    final forecastAverage = total / horizon;
    final change = recordedDays == 0 || partial
        ? null
        : monthly
        ? _dailyChange(forecastAverage - recordedAverage!)
        : previewComparison(previous, total, recordedDays: recordedDays);
    final maximum = days.fold<int>(
      1,
      (max, day) => math.max(max, day['units'] as int),
    );
    final range =
        '${previewDate(widget.data['startDate'])} – ${previewDate(widget.data['endDate'])}';
    final previousRange = widget.data['previousStartDate'] == null
        ? ''
        : _shortRange(
            widget.data['previousStartDate'],
            widget.data['previousEndDate'],
          );
    final nextRange = _shortRange(
      widget.data['startDate'],
      widget.data['endDate'],
    );
    final insight =
        (allCategories ? widget.data['insight'] : selected.first['insight'])
            as Map?;
    final peak = days.reduce(
      (best, day) =>
          (day['units'] as int) > (best['units'] as int) ? day : best,
    );
    final reason =
        insight?['text'] as String? ??
        'Predicted demand is highest on ${previewDate(peak['targetDate'], short: true)}.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.auto_graph, size: 18),
            const SizedBox(width: 8),
            Text(
              'Forecast',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Updated ${widget.data['updatedAtBakery']}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 20),
        MenuAnchor(
          menuChildren: [
            MenuItemButton(
              onPressed: () => _selectCategory(null),
              child: const Text('All bread categories'),
            ),
            for (final category in categories)
              MenuItemButton(
                onPressed: () =>
                    _selectCategory(category['breadCategoryId'] as String),
                child: Text(category['breadCategoryName'] as String),
              ),
          ],
          builder: (context, controller, _) => InkWell(
            key: const Key('preview-category-picker'),
            onTap: () =>
                controller.isOpen ? controller.close() : controller.open(),
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Bread category',
                suffixIcon: Icon(Icons.arrow_drop_down),
              ),
              child: Text(scope),
            ),
          ),
        ),
        if (_unavailableCategory case final name?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'No forecast for $name in this period. Showing all bread categories.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 16),
        Card(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(scope, style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  '${previewQuantity(total)} units',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  partial
                      ? '${monthly ? 'Predicted in 30 days' : 'Predicted next week'} • available categories only'
                      : monthly
                      ? 'Predicted in 30 days'
                      : 'Predicted next week',
                ),
                if (partial)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '${unavailable.length} bread forecasts unavailable. This total is incomplete.',
                    ),
                  ),
                const SizedBox(height: 24),
                Text(
                  monthly ? 'Weekly forecast totals' : 'Daily demand',
                  style: theme.textTheme.titleMedium,
                ),
                Text(range, style: theme.textTheme.bodySmall),
                const SizedBox(height: 16),
                if (monthly)
                  _WeeklyForecastChart(days: days)
                else ...[
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final scale = MediaQuery.textScalerOf(context).scale(1);
                      final width = math.max(
                        constraints.maxWidth,
                        7 * 48.0 * scale,
                      );
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: width,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (var i = 0; i < days.length; i++)
                                Expanded(
                                  child: Semantics(
                                    selected: i == _day,
                                    button: true,
                                    label:
                                        '${previewDate(days[i]['targetDate'])}, ${days[i]['units']} units',
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () => setState(() => _day = i),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 3,
                                          vertical: 8,
                                        ),
                                        child: Column(
                                          children: [
                                            Text(
                                              previewQuantity(days[i]['units']),
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                            ),
                                            const SizedBox(height: 8),
                                            SizedBox(
                                              height: 130,
                                              child: Align(
                                                alignment:
                                                    Alignment.bottomCenter,
                                                child: Container(
                                                  height:
                                                      130 *
                                                      (days[i]['units']
                                                          as int) /
                                                      maximum,
                                                  width: 28,
                                                  decoration: BoxDecoration(
                                                    color: i == _day
                                                        ? theme
                                                              .colorScheme
                                                              .primary
                                                        : const Color(
                                                            0xFFFFBD59,
                                                          ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              const [
                                                'Mon',
                                                'Tue',
                                                'Wed',
                                                'Thu',
                                                'Fri',
                                                'Sat',
                                                'Sun',
                                              ][DateTime.parse(
                                                    days[i]['targetDate'],
                                                  ).weekday -
                                                  1],
                                              style:
                                                  theme.textTheme.labelMedium,
                                            ),
                                            Text(
                                              previewDate(
                                                days[i]['targetDate'],
                                                short: true,
                                              ),
                                              style: theme.textTheme.labelSmall,
                                            ),
                                            Icon(
                                              i == _day
                                                  ? Icons.arrow_drop_up
                                                  : null,
                                              size: 20,
                                              color: theme.colorScheme.primary,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${previewDate(days[_day]['targetDate'])} · ${previewQuantity(days[_day]['units'])} units',
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            monthly
                                ? '30-day comparison'
                                : 'This week and next',
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(scope, style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                    if (change != null) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  change,
                                  textAlign: TextAlign.end,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: theme.colorScheme.onPrimaryContainer,
                                  ),
                                ),
                                if (dailyComparison)
                                  Text(
                                    '${recordedAverage!.toStringAsFixed(1)} \u2192 ${forecastAverage.toStringAsFixed(1)} units/day',
                                    textAlign: TextAlign.end,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color:
                                          theme.colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 16),
                Table(
                  columnWidths: const {1: FixedColumnWidth(12)},
                  children: [
                    _comparisonRow(
                      'Recorded',
                      'Predicted',
                      theme.textTheme.titleSmall,
                    ),
                    _comparisonRow(
                      previousRange,
                      nextRange,
                      theme.textTheme.bodySmall,
                    ),
                    _comparisonRow(
                      recordedDays == 0
                          ? 'No sales recorded yet'
                          : '${previewQuantity(previous)} units',
                      '${previewQuantity(total)} units',
                      theme.textTheme.titleMedium,
                      top: 6,
                    ),
                    if (widget.data['previousStartDate'] != null || partial)
                      _comparisonRow(
                        '$recordedDays of $horizon days recorded',
                        partial ? 'Incomplete forecast' : '',
                        theme.textTheme.bodySmall,
                      ),
                  ],
                ),
                if (partial) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Change unavailable because some forecasts are missing.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            insight?['label'] == 'Reason'
                                ? 'Reason'
                                : 'Forecast insight',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            reason,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _ProjectedLeftoversCard(
          days: leftovers,
          someForecastsUnavailable: partial,
          productionUnavailable:
              widget.data['productionEstimatesUnavailable'] == true,
        ),
        ExpansionTile(
          title: const Text('Details'),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          shape: const Border(),
          collapsedShape: const Border(),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            if (monthly)
              const Text('Daily averages use only dates with eligible records.')
            else if (dailyComparison)
              const Text(
                'We compare daily averages when fewer than 7 days are recorded.',
              ),
            if (salesOnly)
              const Text(
                'When missed sales were not recorded, the total uses units sold.',
              )
            else if (!dailyComparison)
              const Text(
                'Recorded demand includes bread sold and missed sales.',
              ),
            if (monthly && widget.data['weatherLimited'] == true)
              const Text(
                'The forecast uses standard weather settings when a forecast is unavailable.',
              ),
            const SizedBox(height: 12),
            for (final day in recordedWindow)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  "${previewDate(day['date'], short: true)} · ${_recordedDayValue(day, recordedByDate)}",
                ),
              ),
          ],
        ),
      ],
    );
  }

  String _dailyChange(double difference) {
    final rounded = difference.toStringAsFixed(1);
    if (double.parse(rounded) == 0) return '0.0 units/day change';
    return '${difference > 0 ? '+' : ''}$rounded units/day';
  }

  String _recordedDayValue(Map day, Map<String, int> recordedByDate) {
    final units = recordedByDate[day['date']];
    if (units != null) return '${previewQuantity(units)} units';
    if (day['posCompleted'] == false) return 'POS simulation not completed';
    return 'No eligible sales record';
  }

  String _shortRange(String start, String end) {
    final sameYear = start.substring(0, 4) == end.substring(0, 4);
    return '${previewDate(start, short: sameYear)} – ${previewDate(end, short: sameYear)}';
  }

  TableRow _comparisonRow(
    String left,
    String right,
    TextStyle? style, {
    double top = 0,
  }) {
    return TableRow(
      children: [
        Padding(
          padding: EdgeInsets.only(top: top),
          child: Text(left, style: style),
        ),
        const SizedBox.shrink(),
        Padding(
          padding: EdgeInsets.only(top: top),
          child: Text(right, style: style),
        ),
      ],
    );
  }
}

List<List<T>> _forecastWeeks<T>(List<T> days) => [
  for (var i = 0; i < days.length; i += 7)
    days.sublist(i, math.min(i + 7, days.length)),
];

typedef _LeftoversDay = ({
  String date,
  int units,
  int confirmed,
  int recent,
  int missing,
});

class _ProjectedLeftoversCard extends StatelessWidget {
  const _ProjectedLeftoversCard({
    required this.days,
    required this.someForecastsUnavailable,
    required this.productionUnavailable,
  });

  final List<_LeftoversDay> days;
  final bool someForecastsUnavailable;
  final bool productionUnavailable;

  String _total(List<_LeftoversDay> group) {
    if (!group.any((day) => day.confirmed + day.recent > 0)) {
      return 'No production estimate';
    }
    final units = group.fold(0, (sum, day) => sum + day.units);
    return '${previewQuantity(units)} units';
  }

  bool _isPartial(List<_LeftoversDay> group) =>
      group.any((day) => day.confirmed + day.recent > 0) &&
      (someForecastsUnavailable || group.any((day) => day.missing > 0));

  Widget _dayRow(_LeftoversDay day, ThemeData theme) {
    final hasEstimate = day.confirmed + day.recent > 0;
    final hasMixedSources = day.confirmed > 0 && day.recent > 0;
    final sources = [
      if (day.confirmed > 0)
        hasMixedSources
            ? 'Confirmed plan (${day.confirmed})'
            : 'Confirmed plan',
      if (day.recent > 0)
        hasMixedSources
            ? 'Based on recent production (${day.recent})'
            : 'Based on recent production',
      if (!hasEstimate)
        'No production estimate'
      else if (day.missing > 0)
        'No production estimate for ${day.missing} ${day.missing == 1 ? 'category' : 'categories'}',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(previewDate(day.date, short: true)),
                Text(sources.join(' · '), style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          if (hasEstimate) ...[
            const SizedBox(width: 8),
            Text(
              '${previewQuantity(day.units)} units',
              style: theme.textTheme.titleSmall,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Projected leftovers', style: theme.textTheme.titleMedium),
            Text('Planning estimate', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            if (productionUnavailable)
              const Text(
                'Couldn’t load production estimates. Refresh to retry.',
              )
            else ...[
              Text(_total(days), style: theme.textTheme.titleLarge),
              if (_isPartial(days))
                const Text('Partial total · Some estimates are missing'),
              const SizedBox(height: 8),
              if (days.length == 7)
                for (final day in days) _dayRow(day, theme)
              else
                for (final group in _forecastWeeks(days))
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                    shape: const Border(),
                    collapsedShape: const Border(),
                    title: Text(
                      'Leftovers · ${previewDate(group.first.date)} – '
                      '${previewDate(group.last.date)}',
                    ),
                    subtitle: Text(
                      '${_total(group)}${_isPartial(group) ? ' · Partial' : ''}',
                    ),
                    children: [for (final day in group) _dayRow(day, theme)],
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WeeklyForecastChart extends StatelessWidget {
  const _WeeklyForecastChart({required this.days});

  final List<Map<String, dynamic>> days;

  @override
  Widget build(BuildContext context) {
    final groups = _forecastWeeks(days);
    final totals = [
      for (final group in groups)
        group.fold<int>(0, (sum, day) => sum + (day['units'] as int)),
    ];
    final maximum = totals.fold(1, math.max);
    final theme = Theme.of(context);
    return Column(
      children: [
        for (var index = 0; index < groups.length; index++)
          ExpansionTile(
            key: ValueKey(groups[index].first['targetDate']),
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              '${previewDate(groups[index].first['targetDate'])} – '
              '${previewDate(groups[index].last['targetDate'])}',
              style: theme.textTheme.titleSmall,
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${previewQuantity(totals[index])} units'),
                  const SizedBox(height: 6),
                  ExcludeSemantics(
                    child: LinearProgressIndicator(
                      value: totals[index] / maximum,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(4),
                      color: const Color(0xFFFFBD59),
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                    ),
                  ),
                ],
              ),
            ),
            children: [
              for (final day in groups[index])
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4, bottom: 8),
                  child: Text(
                    "${previewDate(day['targetDate'])} · ${previewQuantity(day['units'])} units",
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
