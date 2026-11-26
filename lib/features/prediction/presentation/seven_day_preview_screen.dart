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
  return '$arrow${change > 0 && change < .1 ? '<0.1' : change.toStringAsFixed(1)}%';
}

class SevenDayPreviewScreen extends StatefulWidget {
  const SevenDayPreviewScreen({super.key});
  @override
  State<SevenDayPreviewScreen> createState() => _SevenDayPreviewScreenState();
}

class _SevenDayPreviewScreenState extends State<SevenDayPreviewScreen> {
  final _api = ApiClient();
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await _api.getJson(
        '/api/predictions/preview/seven-days',
      );
      final data = response['data'];
      if (data is! Map<String, dynamic> ||
          data['categories'] is! List ||
          data['unavailable'] is! List) {
        throw const FormatException('Invalid preview.');
      }
      if (mounted) setState(() => _data = data);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Preview unavailable. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('7-day preview')),
    body: SafeArea(
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null) ...[
              Text(_error!),
              TextButton(onPressed: _load, child: const Text('Retry')),
            ] else if (_data != null)
              SevenDayPreviewContent(data: _data!),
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
  int _category = -1;
  int _day = 0;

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
    final selected = _category < 0 ? categories : [categories[_category]];
    final scope = _category < 0
        ? 'All bread categories'
        : '${selected.first['breadCategoryName']}';
    final partial = _category < 0 && unavailable.isNotEmpty;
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
    final total = days.fold<int>(0, (sum, day) => sum + (day['units'] as int));
    final recordedDates = <String>{};
    var previous = 0;
    var salesOnly = false;
    for (final category in selected) {
      final history = category['previousWeek'] as Map?;
      for (final row in (history?['daily'] as List? ?? const []).cast<Map>()) {
        recordedDates.add(row['date'] as String);
        previous += row['units'] as int;
        salesOnly |= row['salesOnly'] == true;
      }
    }
    final recordedDays = recordedDates.length;
    final dailyComparison = recordedDays > 0 && recordedDays < 7;
    final change = recordedDays == 0 || partial
        ? null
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
        (_category < 0 ? widget.data['insight'] : selected.first['insight'])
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
        DropdownButtonFormField<int>(
          initialValue: _category,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Bread category'),
          items: [
            const DropdownMenuItem(
              value: -1,
              child: Text('All bread categories'),
            ),
            for (var i = 0; i < categories.length; i++)
              DropdownMenuItem(
                value: i,
                child: Text(
                  '${categories[i]['breadCategoryName']}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) {
            if (value != null) {
              setState(() {
                _category = value;
                _day = 0;
              });
            }
          },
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
                      ? 'Predicted next week • available categories only'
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
                Text('Daily demand', style: theme.textTheme.titleMedium),
                Text(range, style: theme.textTheme.bodySmall),
                const SizedBox(height: 16),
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
                                              alignment: Alignment.bottomCenter,
                                              child: Container(
                                                height:
                                                    130 *
                                                    (days[i]['units'] as int) /
                                                    maximum,
                                                width: 28,
                                                decoration: BoxDecoration(
                                                  color: i == _day
                                                      ? theme
                                                            .colorScheme
                                                            .primary
                                                      : const Color(0xFFFFBD59),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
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
                                            style: theme.textTheme.labelMedium,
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
                            'This week and next',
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
                                    'Daily average comparison',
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
                    if (dailyComparison || partial)
                      _comparisonRow(
                        dailyComparison
                            ? '$recordedDays ${recordedDays == 1 ? 'day' : 'days'} recorded'
                            : '',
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
        ExpansionTile(
          title: const Text('Details'),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          shape: const Border(),
          collapsedShape: const Border(),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            if (dailyComparison)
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
          ],
        ),
      ],
    );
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
