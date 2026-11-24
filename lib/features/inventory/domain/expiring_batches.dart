DateTime? _calendarDate(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    return null;
  }
  final date = DateTime.tryParse(value);
  return date?.toIso8601String().substring(0, 10) == value ? date : null;
}

int? expiryDaysRemaining(
  Map<String, dynamic> batch,
  String bakeryToday,
  bool ingredientActive,
) {
  final today = _calendarDate(bakeryToday);
  final expiry = _calendarDate(batch['expiryDate']);
  final received = _calendarDate(batch['receivedDate']);
  if (today == null ||
      expiry == null ||
      received == null ||
      batch['status'] != 'ACTIVE' ||
      !ingredientActive ||
      batch['remainingQuantityGrams'] is! num ||
      (batch['remainingQuantityGrams'] as num) <= 0 ||
      received.isAfter(today)) {
    return null;
  }
  final days = expiry.difference(today).inDays;
  return days >= 0 && days <= 3 ? days : null;
}

bool batchUsableToday(
  Map<String, dynamic> batch,
  String bakeryToday,
  bool ingredientActive,
) {
  final today = _calendarDate(bakeryToday);
  final expiry = _calendarDate(batch['expiryDate']);
  final received = _calendarDate(batch['receivedDate']);
  return today != null &&
      expiry != null &&
      received != null &&
      batch['status'] == 'ACTIVE' &&
      ingredientActive &&
      batch['remainingQuantityGrams'] is num &&
      (batch['remainingQuantityGrams'] as num) > 0 &&
      !received.isAfter(today) &&
      !expiry.isBefore(today);
}

int compareFefoBatches(Map<String, dynamic> a, Map<String, dynamic> b) {
  for (final key in ['expiryDate', 'receivedDate', 'id']) {
    final order = (a[key] as String).compareTo(b[key] as String);
    if (order != 0) return order;
  }
  return 0;
}

String expiryUrgency(int days) => switch (days) {
  0 => 'Expires today',
  1 => 'Expires tomorrow',
  _ => 'Expires in $days days',
};
