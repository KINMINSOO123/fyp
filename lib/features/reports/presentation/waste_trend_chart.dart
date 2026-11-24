import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/report_models.dart';

const _donatedColor = Color(0xFF73564B);
const _discardedColor = Color(0xFFB66A27);
const _unallocatedColor = Color(0xFFD8C7AE);

DateTime _calendarDate(String iso) {
  final parts = iso.split('-').map(int.parse).toList();
  return DateTime.utc(parts[0], parts[1], parts[2]);
}

class WasteTrendPoint {
  const WasteTrendPoint(
    this.start,
    this.end,
    this.hasCompleted,
    this.surplus,
    this.donated,
    this.discarded,
    this.toAllocate,
  );
  final String start, end;
  final bool hasCompleted;
  final int surplus, donated, discarded, toAllocate;
}

class WasteTrendData {
  const WasteTrendData(
    this.points,
    this.surplus,
    this.donated,
    this.discarded,
    this.toAllocate,
    this.unfinishedDonationUnits,
  );
  final List<WasteTrendPoint> points;
  final int surplus, donated, discarded, toAllocate, unfinishedDonationUnits;
}

// Report rows are completed daily results only. Dates are bakery-local DATEs,
// so calendar grouping uses UTC date arithmetic without device timezone shifts.
WasteTrendData buildWasteTrend(BakeryReport report, {required bool weekly}) {
  final first = _calendarDate(report.filters.fromDate);
  final last = _calendarDate(report.filters.toDate);
  final buckets = <String, List<ReportRow>>{};
  final bounds = <String, String>{};
  for (
    var day = first;
    !day.isAfter(last);
    day = day.add(const Duration(days: 1))
  ) {
    final date = day.toIso8601String().substring(0, 10);
    final monday = day.subtract(Duration(days: day.weekday - 1));
    final key = weekly ? monday.toIso8601String().substring(0, 10) : date;
    buckets.putIfAbsent(key, () => []);
    bounds[key] = date;
  }
  for (final row in report.rows) {
    final day = _calendarDate(row.date);
    final monday = day.subtract(Duration(days: day.weekday - 1));
    final key = weekly ? monday.toIso8601String().substring(0, 10) : row.date;
    final bucket = buckets[key];
    if (bucket == null) {
      throw const FormatException('Report date is outside its range.');
    }
    bucket.add(row);
  }
  int sum(Iterable<ReportRow> rows, num Function(ReportRow) field) =>
      rows.fold<int>(0, (value, row) => value + field(row).toInt());
  final points = <WasteTrendPoint>[];
  for (final entry in buckets.entries) {
    final rows = entry.value;
    final surplus = sum(rows, (row) => row.leftover);
    final donated = sum(rows, (row) => row.completedDonated);
    final discarded = sum(rows, (row) => row.wasted);
    final toAllocate = sum(rows, (row) => row.trendToAllocate);
    if (surplus != donated + discarded + toAllocate) {
      throw const FormatException('Waste trend quantities do not reconcile.');
    }
    points.add(
      WasteTrendPoint(
        weekly && entry.key.compareTo(report.filters.fromDate) < 0
            ? report.filters.fromDate
            : entry.key,
        bounds[entry.key]!,
        rows.isNotEmpty,
        surplus,
        donated,
        discarded,
        toAllocate,
      ),
    );
  }
  final surplus = sum(report.rows, (row) => row.leftover);
  final donated = sum(report.rows, (row) => row.completedDonated);
  final discarded = sum(report.rows, (row) => row.wasted);
  final toAllocate = sum(report.rows, (row) => row.trendToAllocate);
  if (surplus != donated + discarded + toAllocate) {
    throw const FormatException('Waste trend totals do not reconcile.');
  }
  return WasteTrendData(
    points,
    surplus,
    donated,
    discarded,
    toAllocate,
    sum(report.rows, (row) => row.unfinishedDonationUnits),
  );
}

class WasteTrendChart extends StatefulWidget {
  const WasteTrendChart({
    required this.report,
    required this.weekly,
    super.key,
  });
  final BakeryReport report;
  final bool weekly;

  @override
  State<WasteTrendChart> createState() => _WasteTrendChartState();
}

class _WasteTrendChartState extends State<WasteTrendChart> {
  int? _selected;

  @override
  void didUpdateWidget(covariant WasteTrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report != widget.report ||
        oldWidget.weekly != widget.weekly) {
      _selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = buildWasteTrend(widget.report, weekly: widget.weekly);
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Waste Trend', style: Theme.of(context).textTheme.titleMedium),
            if (widget.report.rows.isNotEmpty) ...[
              const SizedBox(height: 10),
              _summary(data),
            ],
            if (widget.report.rows.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 14),
                child: Text('No completed operations in this range.'),
              )
            else if (data.surplus == 0)
              const Padding(
                padding: EdgeInsets.only(top: 14),
                child: Text('No surplus in these completed results.'),
              )
            else ...[
              const SizedBox(height: 12),
              const Wrap(
                spacing: 12,
                runSpacing: 5,
                children: [
                  _Legend('Donated', _donatedColor),
                  _Legend('Discarded', _discardedColor),
                  _Legend('To allocate', _unallocatedColor),
                ],
              ),
              if (data.unfinishedDonationUnits > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${data.unfinishedDonationUnits} units in non-completed donation records are included in To allocate; some may remain reserved.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 12),
              _bars(data),
            ],
          ],
        ),
      ),
    );
  }

  Widget _summary(WasteTrendData data) => LayoutBuilder(
    builder: (context, constraints) {
      final cards = [
        _WasteTotal('Surplus', data.surplus, Icons.inventory_2_outlined),
        _WasteTotal('Donated', data.donated, Icons.volunteer_activism_outlined),
        _WasteTotal('Discarded', data.discarded, Icons.delete_outline),
      ];
      final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
      if (constraints.maxWidth < 310 || largeText) {
        return Column(
          children: [
            for (final card in cards)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SizedBox(width: double.infinity, child: card),
              ),
          ],
        );
      }
      return Row(
        children: [
          for (var index = 0; index < cards.length; index++) ...[
            if (index > 0) const SizedBox(width: 6),
            Expanded(child: cards[index]),
          ],
        ],
      );
    },
  );

  Widget _bars(WasteTrendData data) {
    final maximum = math.max(
      1,
      data.points.fold<int>(
        0,
        (value, point) => math.max(value, point.surplus),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(
          48.0,
          (constraints.maxWidth - 24) / math.max(1, data.points.length),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$maximum units',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var index = 0; index < data.points.length; index++)
                    SizedBox(
                      width: width,
                      child: _bar(data.points[index], index, maximum),
                    ),
                ],
              ),
            ),
            Text('0', style: Theme.of(context).textTheme.bodySmall),
            if (_selected != null && _selected! < data.points.length)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_details(data.points[_selected!])),
              ),
          ],
        );
      },
    );
  }

  Widget _bar(WasteTrendPoint point, int index, int maximum) {
    final barHeight = point.hasCompleted ? 130 * point.surplus / maximum : 0.0;
    final label = widget.weekly && point.start != point.end
        ? '${_short(point.start)}–${_short(point.end)}'
        : _short(point.start);
    return Tooltip(
      message: _details(point),
      child: InkWell(
        onTap: () => setState(() => _selected = index),
        child: Column(
          children: [
            SizedBox(
              height: 140,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: point.hasCompleted
                    ? Container(
                        width: 28,
                        height: math.max(2, barHeight),
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFE1D4C8)),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: point.surplus == 0
                            ? null
                            : Column(
                                children: [
                                  _segment(
                                    point.toAllocate / point.surplus,
                                    _unallocatedColor,
                                  ),
                                  _segment(
                                    point.discarded / point.surplus,
                                    _discardedColor,
                                  ),
                                  _segment(
                                    point.donated / point.surplus,
                                    _donatedColor,
                                  ),
                                ],
                              ),
                      )
                    : const Text('—'),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _segment(double fraction, Color color) => Expanded(
    flex: math.max(0, (fraction * 10000).round()),
    child: ColoredBox(color: color),
  );

  String _details(WasteTrendPoint point) {
    final date = point.start == point.end
        ? point.start
        : '${point.start} to ${point.end}';
    return point.hasCompleted
        ? '$date: ${point.surplus} surplus · ${point.donated} donated · '
              '${point.discarded} discarded · ${point.toAllocate} to allocate'
        : '$date: No completed operations';
  }

  String _short(String iso) {
    final date = DateTime.parse(iso);
    return '${date.day}/${date.month}';
  }
}

class _WasteTotal extends StatelessWidget {
  const _WasteTotal(this.label, this.value, this.icon);
  final String label;
  final int value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: const Color(0xFFFBF6EF),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFFE8DDD0)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: const Color(0xFF73564B)),
        const SizedBox(height: 4),
        Text('$value', style: Theme.of(context).textTheme.titleLarge),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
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
      Container(width: 12, height: 12, color: color),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}
