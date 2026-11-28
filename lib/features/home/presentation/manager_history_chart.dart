import 'dart:math' as math;

import 'package:flutter/material.dart';

class ManagerChartPoint {
  const ManagerChartPoint(this.date, this.predicted, this.sold);
  final String date;
  final num predicted;
  final num sold;
}

class ManagerHistoryChart extends StatefulWidget {
  const ManagerHistoryChart({
    required this.points,
    required this.onViewDetails,
    super.key,
  });
  final List<ManagerChartPoint> points;
  final VoidCallback onViewDetails;

  @override
  State<ManagerHistoryChart> createState() => _ManagerHistoryChartState();
}

class _ManagerHistoryChartState extends State<ManagerHistoryChart> {
  int? _selected;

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
    return '${date.day} ${months[date.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.points;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(child: Text('Simulated sales')),
                IconButton(
                  tooltip: 'About this chart',
                  icon: const Icon(Icons.info_outline, size: 20),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Predicted versus sold'),
                      content: const Text(
                        'Sold units can be limited by production and stock. This chart is not a measure of prediction accuracy.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 18,
              runSpacing: 6,
              children: const [
                _Legend(label: 'Sold', color: Color(0xFFE69C28)),
                _Legend(
                  label: 'Predicted',
                  color: Color(0xFF7F6B63),
                  dashed: true,
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, box) {
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (event) {
                    final plotWidth = math.max(1.0, box.maxWidth - 54);
                    final x = (event.localPosition.dx - 42).clamp(
                      0.0,
                      plotWidth,
                    );
                    final index = points.length == 1
                        ? 0
                        : (x / plotWidth * (points.length - 1)).round().clamp(
                            0,
                            points.length - 1,
                          );
                    setState(() => _selected = index);
                  },
                  child: SizedBox(
                    height: 190,
                    width: double.infinity,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _HistoryPainter(points, _selected),
                            child: Semantics(
                              label:
                                  'Predicted versus sold units across ${points.length} completed dates',
                            ),
                          ),
                        ),
                        if (_selected != null && _selected! < points.length)
                          Positioned(
                            top: 2,
                            right: 2,
                            child: Material(
                              elevation: 2,
                              borderRadius: BorderRadius.circular(8),
                              color: Theme.of(context).colorScheme.surface,
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Text(
                                  '${_shortDate(points[_selected!].date)}\n'
                                  'Predicted ${points[_selected!].predicted} · Sold ${points[_selected!].sold}',
                                  style: Theme.of(context).textTheme.bodySmall,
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
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: widget.onViewDetails,
                icon: const Icon(Icons.open_in_new, size: 17),
                label: const Text('View details'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({
    required this.label,
    required this.color,
    this.dashed = false,
  });
  final String label;
  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        width: 22,
        height: 12,
        child: CustomPaint(painter: _LegendPainter(color, dashed)),
      ),
      const SizedBox(width: 5),
      Text(label),
    ],
  );
}

class _LegendPainter extends CustomPainter {
  const _LegendPainter(this.color, this.dashed);
  final Color color;
  final bool dashed;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5;
    if (dashed) {
      for (var x = 0.0; x < size.width; x += 7) {
        canvas.drawLine(
          Offset(x, size.height / 2),
          Offset(math.min(x + 4, size.width), size.height / 2),
          paint,
        );
      }
    } else {
      canvas.drawLine(
        Offset(0, size.height / 2),
        Offset(size.width, size.height / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LegendPainter old) =>
      old.color != color || old.dashed != dashed;
}

class _HistoryPainter extends CustomPainter {
  const _HistoryPainter(this.points, this.selected);
  final List<ManagerChartPoint> points;
  final int? selected;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    const left = 42.0, right = 12.0, top = 14.0, bottom = 32.0;
    final width = math.max(1.0, size.width - left - right);
    final height = math.max(1.0, size.height - top - bottom);
    final maxValue = points
        .fold<num>(
          0,
          (max, point) => math.max(max, math.max(point.predicted, point.sold)),
        )
        .toDouble();
    final step = _niceStep(maxValue / 4);
    final yMax = math.max(step, (maxValue / step).ceil() * step);
    final labelStyle = TextStyle(color: Colors.grey.shade700, fontSize: 11);
    for (var tick = 0; tick <= 4; tick++) {
      final value = yMax * tick / 4;
      final y = top + height * (1 - tick / 4);
      canvas.drawLine(
        Offset(left, y),
        Offset(left + width, y),
        Paint()
          ..color = const Color(0xFFE8DED5)
          ..strokeWidth = 1,
      );
      _text(
        canvas,
        value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1),
        Offset(0, y - 7),
        labelStyle,
      );
    }
    double xAt(int index) =>
        left + width * (points.length == 1 ? 0.5 : index / (points.length - 1));
    double yAt(num value) => top + height * (1 - value / yMax);
    final tickIndexes = <int>{0, points.length ~/ 2, points.length - 1};
    for (final index in tickIndexes.toList()..sort()) {
      final date = DateTime.parse(points[index].date);
      _text(
        canvas,
        '${date.day}/${date.month}',
        Offset(xAt(index) - 12, size.height - 20),
        labelStyle,
      );
    }
    _series(
      canvas,
      points.map((p) => p.predicted).toList(),
      xAt,
      yAt,
      const Color(0xFF7F6B63),
      dashed: true,
    );
    _series(
      canvas,
      points.map((p) => p.sold).toList(),
      xAt,
      yAt,
      const Color(0xFFE69C28),
    );
    if (selected != null && selected! < points.length) {
      final x = xAt(selected!);
      canvas.drawLine(
        Offset(x, top),
        Offset(x, top + height),
        Paint()
          ..color = const Color(0xFF8D6E63)
          ..strokeWidth = 1,
      );
    }
  }

  double _niceStep(double raw) {
    if (raw <= 0) return 1;
    final magnitude = math
        .pow(10, (math.log(raw) / math.ln10).floor())
        .toDouble();
    final scaled = raw / magnitude;
    final nice = scaled <= 1
        ? 1
        : scaled <= 2
        ? 2
        : scaled <= 5
        ? 5
        : 10;
    return nice * magnitude;
  }

  void _series(
    Canvas canvas,
    List<num> values,
    double Function(int) xAt,
    double Function(num) yAt,
    Color color, {
    bool dashed = false,
  }) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i < values.length; i++) {
      final a = Offset(xAt(i - 1), yAt(values[i - 1]));
      final b = Offset(xAt(i), yAt(values[i]));
      if (dashed) {
        final delta = b - a;
        final length = delta.distance;
        for (var distance = 0.0; distance < length; distance += 10) {
          final start = a + delta * (distance / length);
          final end = a + delta * (math.min(distance + 6, length) / length);
          canvas.drawLine(start, end, paint);
        }
      } else {
        canvas.drawLine(a, b, paint);
      }
    }
    for (var i = 0; i < values.length; i++) {
      canvas.drawCircle(
        Offset(xAt(i), yAt(values[i])),
        dashed ? 6 : 4,
        Paint()
          ..color = color
          ..style = dashed ? PaintingStyle.stroke : PaintingStyle.fill
          ..strokeWidth = 2,
      );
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
  bool shouldRepaint(covariant _HistoryPainter old) =>
      old.points != points || old.selected != selected;
}
