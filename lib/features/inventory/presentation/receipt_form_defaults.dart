String receiptDateText(DateTime date) =>
    date.toIso8601String().substring(0, 10);

DateTime? parseReceiptDate(String value) {
  final date = DateTime.tryParse(value);
  return date == null || receiptDateText(date) != value ? null : date;
}

String suggestReceiptExpiry(DateTime received) {
  final endOfNextMonth = DateTime(received.year, received.month + 2, 0).day;
  final day = received.day > endOfNextMonth ? endOfNextMonth : received.day;
  return receiptDateText(DateTime(received.year, received.month + 1, day));
}

const receiptPackageReminder =
    'Check the quantity received and the expiry date on the package before saving.';

String receiptQuantityText(num grams) =>
    grams.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

String receiptCostText(Map<String, dynamic>? ingredient) {
  final reference = ingredient?['referenceUnitCost'];
  final unit = ingredient?['unit'];
  return reference is num && (unit == 'G' || unit == 'KG')
      ? (reference * (unit == 'G' ? 1000 : 1)).toStringAsFixed(2)
      : '';
}
