import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/reports/domain/report_models.dart';
import 'package:fyp/features/reports/presentation/waste_comparison.dart';

ReportFilters filters(String period, String from, String to) => ReportFilters(
  period: period,
  fromDate: from,
  toDate: to,
  breadCategoryId: null,
);

void main() {
  test(
    'completed months compare full calendar months across year boundary',
    () {
      final ranges = wasteComparisonRanges(
        'MONTH',
        filters('CUSTOM', '2026-01-01', '2026-01-31'),
        '2026-11-24',
      );
      expect(ranges.selected, (from: '2026-01-01', to: '2026-01-31'));
      expect(ranges.previous, (from: '2025-12-01', to: '2025-12-31'));
    },
  );
  test(
    'current month compares matching elapsed days capped at shorter month',
    () {
      final ranges = wasteComparisonRanges(
        'MONTH',
        filters('CUSTOM', '2026-03-01', '2026-03-31'),
        '2026-03-30',
      );
      expect(ranges.selected.to, '2026-03-28');
      expect(ranges.previous.to, '2026-02-28');
      final leap = wasteComparisonRanges(
        'MONTH',
        filters('CUSTOM', '2024-03-01', '2024-03-31'),
        '2024-03-30',
      );
      expect(leap.selected.to, '2024-03-29');
      expect(leap.previous.to, '2024-02-29');
    },
  );
  test('messages handle reduction, increase and zero denominators', () {
    expect(wasteChange(409, 274), '↓ 33.0% less waste');
    expect(wasteChange(100, 112), '↑ 12.0% more waste');
    expect(wasteChange(5, 5), 'No change');
    expect(wasteChange(0, 0), 'No change');
    expect(wasteChange(0, 7), '↑ 7 more units discarded');
  });
  test('day comparison uses the previous day across year boundaries', () {
    final ranges = wasteComparisonRanges(
      'DAY',
      filters('DAY', '2026-01-01', '2026-01-01'),
      '2026-01-01',
    );
    expect(ranges.selected, (from: '2026-01-01', to: '2026-01-01'));
    expect(ranges.previous, (from: '2025-12-31', to: '2025-12-31'));
  });
  test('ongoing week uses the same elapsed weekdays as the previous week', () {
    final week = filters('WEEK', '2026-11-23', '2026-11-29');
    final ranges = wasteComparisonRanges('WEEK', week, '2026-11-25');
    expect(ranges.selected, (from: '2026-11-23', to: '2026-11-25'));
    expect(ranges.previous, (from: '2026-11-16', to: '2026-11-18'));
    expect(wasteComparisonRanges('WEEK', week, '2026-11-30').previous, (
      from: '2026-11-16',
      to: '2026-11-22',
    ));
  });
}
