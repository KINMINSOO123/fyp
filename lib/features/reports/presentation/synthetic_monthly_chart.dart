import 'dart:math' as math;

import 'package:flutter/material.dart';

class SyntheticMonthlyChart extends StatefulWidget {
  const SyntheticMonthlyChart({
    required this.monthly,
    required this.partialMonth,
    super.key,
  });
  final List<Map<String, dynamic>> monthly;
  final String? partialMonth;

  @override
  State<SyntheticMonthlyChart> createState() => _SyntheticMonthlyChartState();
}

class _SyntheticMonthlyChartState extends State<SyntheticMonthlyChart> {
  String _metric = 'MAE';
  int? _selected;
  static const _rf = Color(0xFF795548);
  static const _mean = Color(0xFFE39A24);

  num? _value(Map<String, dynamic> item, bool baseline) {
    final key = baseline
        ? (_metric == 'MAE'
              ? 'historicalMeanDemandMae'
              : 'historicalMeanDemandRmse')
        : (_metric == 'MAE' ? 'demandMae' : 'demandRmse');
    final value = item[key];
    return value is num && value.isFinite && value >= 0 ? value : null;
  }

  String _month(String raw) {
    const names = [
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
    final date = DateTime.tryParse('$raw-01');
    return date == null ? raw : names[date.month - 1];
  }

  @override
  Widget build(BuildContext context) {
    final monthly = widget.monthly;
    if (monthly.isEmpty) {
      return const Card(
        color: Colors.white,
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('No monthly replay metrics yet.'),
        ),
      );
    }
    final maxValue = monthly.fold<double>(
      0,
      (maximum, item) => math.max(
        maximum,
        math.max(
          _value(item, false)?.toDouble() ?? 0,
          _value(item, true)?.toDouble() ?? 0,
        ),
      ),
    );
    final ceiling = math.max(1.0, maxValue.ceilToDouble());
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'MAE', label: Text('MAE')),
                    ButtonSegment(value: 'RMSE', label: Text('RMSE')),
                  ],
                  selected: {_metric},
                  onSelectionChanged: (value) => setState(() {
                    _metric = value.first;
                    _selected = null;
                  }),
                ),
                const Text('Units - lower is better'),
              ],
            ),
            const SizedBox(height: 8),
            const Wrap(
              spacing: 16,
              children: [_Legend('RF', _rf), _Legend('Historical mean', _mean)],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 35,
                  height: 190,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(ceiling.toStringAsFixed(0)),
                      Text((ceiling / 2).toStringAsFixed(0)),
                      const Text('0'),
                    ],
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: SizedBox(
                    height: 210,
                    child: Stack(
                      children: [
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: Divider(
                            height: 1,
                            color: Theme.of(context).dividerColor,
                          ),
                        ),
                        Positioned(
                          top: 95,
                          left: 0,
                          right: 0,
                          child: Divider(
                            height: 1,
                            color: Theme.of(context).dividerColor,
                          ),
                        ),
                        Positioned(
                          top: 190,
                          left: 0,
                          right: 0,
                          child: Divider(
                            height: 1,
                            color: Theme.of(context).dividerColor,
                          ),
                        ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < monthly.length; i++)
                              Expanded(child: _group(monthly[i], i, ceiling)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (_selected != null && _selected! < monthly.length)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_tooltip(monthly[_selected!])),
              ),
            if (widget.partialMonth != null &&
                monthly.any((row) => row['month'] == widget.partialMonth))
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('* Partial month'),
              ),
          ],
        ),
      ),
    );
  }

  String _tooltip(Map<String, dynamic> item) {
    final rf = _value(item, false);
    final mean = _value(item, true);
    return '${item['month']} - RF: '
        '${rf == null ? 'Unavailable' : rf.toStringAsFixed(2)}; '
        'historical mean: '
        '${mean == null ? 'Unavailable' : mean.toStringAsFixed(2)} '
        '$_metric units';
  }

  Widget _group(Map<String, dynamic> item, int index, double ceiling) {
    final raw = item['month']?.toString() ?? '';
    final partial = raw == widget.partialMonth;
    return Tooltip(
      message: _tooltip(item),
      child: InkWell(
        onTap: () => setState(() => _selected = index),
        child: Column(
          children: [
            SizedBox(
              height: 190,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _bar(_value(item, false), ceiling, _rf),
                  const SizedBox(width: 2),
                  _bar(_value(item, true), ceiling, _mean),
                ],
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _month(raw) + (partial ? '*' : ''),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _bar(num? value, double ceiling, Color color) => Container(
    width: 10,
    height: value == null ? 0 : 190 * value / ceiling,
    decoration: BoxDecoration(
      color: color,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
    ),
  );
}

class _Legend extends StatelessWidget {
  const _Legend(this.label, this.color);
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 12, height: 9, color: color),
      const SizedBox(width: 4),
      Text(label),
    ],
  );
}
