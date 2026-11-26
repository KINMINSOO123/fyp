import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/report_models.dart';

const _producedColor = Color(0xFF73564B);
const _soldColor = Color(0xFFE39A24);

String shortReportDate(String iso) {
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
  final day = DateTime.parse(iso);
  return '${day.day} ${months[day.month - 1]} ${day.year}';
}

class ReportQuantityChart extends StatefulWidget {
  const ReportQuantityChart({
    required this.report,
    this.aggregateByCategory = false,
    super.key,
  });
  final BakeryReport report;
  final bool aggregateByCategory;

  @override
  State<ReportQuantityChart> createState() => _ReportQuantityChartState();
}

class _ReportQuantityChartState extends State<ReportQuantityChart> {
  int? _selected;

  @override
  void didUpdateWidget(covariant ReportQuantityChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report != widget.report ||
        oldWidget.aggregateByCategory != widget.aggregateByCategory) {
      _selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    if (report.rows.isEmpty) return const SizedBox.shrink();
    final singleDay = report.filters.fromDate == report.filters.toDate;
    final byCategory = singleDay || widget.aggregateByCategory;
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Produced vs sold',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              byCategory ? 'By bread category' : 'Daily completed results',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            const Wrap(
              spacing: 18,
              runSpacing: 4,
              children: [
                _Legend('Produced', _producedColor),
                _Legend('Sold', _soldColor),
              ],
            ),
            const SizedBox(height: 12),
            if (byCategory) _categoryBars(report.rows) else _trend(report),
          ],
        ),
      ),
    );
  }

  Widget _categoryBars(List<ReportRow> rows) {
    final totals = <String, (num, num)>{};
    for (final row in rows) {
      final (produced, sold) = totals[row.breadCategoryName] ?? (0, 0);
      totals[row.breadCategoryName] = (
        produced + row.produced,
        sold + row.unitsSold,
      );
    }
    final categories = totals.entries.toList();
    final maximum = categories.fold<double>(
      0,
      (value, category) => math.max(
        value,
        math.max(category.value.$1.toDouble(), category.value.$2.toDouble()),
      ),
    );
    final scale = math.max(1.0, maximum);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('0'),
            Text('${(scale / 2).round()}'),
            Text('${scale.ceil()}'),
          ],
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: math.min(310.0, categories.length * 65.0),
          child: ListView.builder(
            primary: false,
            itemCount: categories.length,
            itemBuilder: (context, index) {
              final category = categories[index];
              final (produced, sold) = category.value;
              return Tooltip(
                message: '${category.key}\nProduced $produced · Sold $sold',
                child: InkWell(
                  onTap: () => setState(() => _selected = index),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          category.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        _bar(produced / scale, _producedColor),
                        const SizedBox(height: 3),
                        _bar(sold / scale, _soldColor),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (_selected != null && _selected! < categories.length)
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(
              '${categories[_selected!].key}: '
              '${categories[_selected!].value.$1} produced, ${categories[_selected!].value.$2} sold',
            ),
          ),
      ],
    );
  }

  Widget _bar(double fraction, Color color) => LayoutBuilder(
    builder: (context, constraints) => Container(
      height: 8,
      width: constraints.maxWidth,
      decoration: BoxDecoration(
        color: Theme.of(context).dividerColor.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: constraints.maxWidth * fraction.clamp(0, 1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(5),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _trend(BakeryReport report) {
    final byDate = <String, (num, num)>{};
    for (final row in report.rows) {
      final previous = byDate[row.date] ?? (0, 0);
      byDate[row.date] = (
        previous.$1 + row.produced,
        previous.$2 + row.unitsSold,
      );
    }
    final start = DateTime.parse(report.filters.fromDate);
    final end = DateTime.parse(report.filters.toDate);
    final points = <_DayPoint>[];
    for (
      var day = start;
      !day.isAfter(end);
      day = day.add(const Duration(days: 1))
    ) {
      final date = day.toIso8601String().substring(0, 10);
      final value = byDate[date];
      points.add(_DayPoint(date, value?.$1, value?.$2));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) {
              final width = math.max(1.0, constraints.maxWidth - 54);
              final fraction = ((details.localPosition.dx - 42) / width).clamp(
                0.0,
                1.0,
              );
              setState(
                () => _selected = (fraction * (points.length - 1)).round(),
              );
            },
            child: SizedBox(
              height: 240,
              width: double.infinity,
              child: CustomPaint(
                painter: _TrendPainter(points),
                child: Semantics(
                  label:
                      'Daily produced and sold units; missing dates are gaps',
                ),
              ),
            ),
          ),
        ),
        if (_selected != null && _selected! < points.length)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${shortReportDate(points[_selected!].date)}: '
              '${points[_selected!].produced == null ? 'No completed results' : '${points[_selected!].produced} produced, ${points[_selected!].sold} sold'}',
            ),
          ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.label, this.color);
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 14,
        height: 8,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 5),
      Text(label),
    ],
  );
}

class _DayPoint {
  const _DayPoint(this.date, this.produced, this.sold);
  final String date;
  final num? produced, sold;
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.points);
  final List<_DayPoint> points;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    const left = 42.0, right = 12.0, top = 12.0, bottom = 32.0;
    final width = math.max(1.0, size.width - left - right);
    final height = math.max(1.0, size.height - top - bottom);
    final maxValue = points.fold<double>(
      0,
      (value, point) => math.max(
        value,
        math.max(point.produced?.toDouble() ?? 0, point.sold?.toDouble() ?? 0),
      ),
    );
    final ceiling = math.max(1.0, (maxValue / 4).ceil() * 4.0);
    final labelStyle = TextStyle(color: Colors.grey.shade700, fontSize: 11);
    for (var tick = 0; tick <= 4; tick++) {
      final y = top + height * (1 - tick / 4);
      canvas.drawLine(
        Offset(left, y),
        Offset(left + width, y),
        Paint()..color = const Color(0xFFE7DCD2),
      );
      _text(
        canvas,
        '${(ceiling * tick / 4).round()}',
        Offset(0, y - 7),
        labelStyle,
      );
    }
    double x(int index) =>
        left + width * (points.length == 1 ? 0.5 : index / (points.length - 1));
    double y(num value) => top + height * (1 - value / ceiling);
    for (final index in <int>{0, points.length ~/ 2, points.length - 1}) {
      final date = DateTime.parse(points[index].date);
      _text(
        canvas,
        '${date.day}/${date.month}',
        Offset(x(index) - 12, size.height - 20),
        labelStyle,
      );
    }
    _line(canvas, points.map((p) => p.produced).toList(), x, y, _producedColor);
    _line(canvas, points.map((p) => p.sold).toList(), x, y, _soldColor);
  }

  void _line(
    Canvas canvas,
    List<num?> values,
    double Function(int) x,
    double Function(num) y,
    Color color,
  ) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (var index = 0; index < values.length; index++) {
      final value = values[index];
      if (value == null) continue;
      final point = Offset(x(index), y(value));
      if (index > 0 && values[index - 1] != null) {
        canvas.drawLine(
          Offset(x(index - 1), y(values[index - 1]!)),
          point,
          paint,
        );
      }
      if (values.length <= 45) {
        canvas.drawCircle(point, 3, paint);
      }
    }
  }

  void _text(Canvas canvas, String value, Offset offset, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) =>
      oldDelegate.points != points;
}
