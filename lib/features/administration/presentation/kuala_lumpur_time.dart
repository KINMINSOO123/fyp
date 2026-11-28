const calendarMonths = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

DateTime kualaLumpurTime(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 8));

String formatClockTime(int hour, int minute) =>
    '${(hour + 11) % 12 + 1}:${minute.toString().padLeft(2, '0')} '
    '${hour < 12 ? 'AM' : 'PM'}';

String? formatKualaLumpurTimestamp(Object? raw) {
  final instant = raw is String ? DateTime.tryParse(raw) : null;
  if (instant == null) return null;
  final local = kualaLumpurTime(instant);
  final month = calendarMonths[local.month - 1].substring(0, 3);
  return '${local.day} $month ${local.year} at '
      '${formatClockTime(local.hour, local.minute)}';
}
