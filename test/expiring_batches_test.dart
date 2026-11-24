import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/inventory/domain/expiring_batches.dart';

void main() {
  const today = '2026-11-21';
  Map<String, dynamic> batch(String expiry, {
    String received = '2026-11-20', num remaining = 5,
    String status = 'ACTIVE',
  }) => {
    'receivedDate': received, 'expiryDate': expiry,
    'remainingQuantityGrams': remaining, 'status': status,
  };

  test('calendar expiry boundaries and urgency', () {
    expect(expiryDaysRemaining(batch(today), today, true), 0);
    expect(expiryDaysRemaining(batch('2026-11-22'), today, true), 1);
    expect(expiryDaysRemaining(batch('2026-11-24'), today, true), 3);
    expect(expiryDaysRemaining(batch('2026-11-25'), today, true), isNull);
    expect(expiryUrgency(0), 'Expires today');
    expect(expiryUrgency(1), 'Expires tomorrow');
    expect(expiryUrgency(3), 'Expires in 3 days');
  });

  test('excludes expired, depleted, inactive and not yet received stock', () {
    expect(expiryDaysRemaining(batch('2026-11-20'), today, true), isNull);
    expect(expiryDaysRemaining(batch(today, remaining: 0), today, true), isNull);
    expect(expiryDaysRemaining(batch(today, status: 'INACTIVE'), today, true), isNull);
    expect(expiryDaysRemaining(batch(today), today, false), isNull);
    expect(expiryDaysRemaining(batch(today, received: '2026-11-22'), today, true), isNull);
  });

  test('FEFO sorts expiry, then receipt, then batch ID', () {
    final rows = [
      {...batch('2026-11-23', received: '2026-11-19'), 'id': 'c'},
      {...batch('2026-11-22', received: '2026-11-20'), 'id': 'b'},
      {...batch('2026-11-23', received: '2026-11-18'), 'id': 'a'},
    ]..sort(compareFefoBatches);
    expect(rows.map((row) => row['id']).toList(), ['b', 'a', 'c']);
    expect(rows.where((row) => batchUsableToday(row, today, true))
        .fold<num>(0, (sum, row) => sum + (row['remainingQuantityGrams'] as num)), 15);
  });
}
