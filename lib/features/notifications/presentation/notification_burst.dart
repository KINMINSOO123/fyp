import 'dart:async';

class NotificationBurst {
  NotificationBurst(this.onReady);
  final void Function(List<Map<String, dynamic>>) onReady;
  final _seen = <String>{};
  final _events = <String>{};
  final _pending = <Map<String, dynamic>>[];
  Timer? _timer;
  bool _disposed = false;

  void add(Map<String, dynamic> record) {
    final id = record['id'];
    if (_disposed || id is! String || !_seen.add(id)) return;
    final event = record['event_key'];
    if (event is String && !_events.add(event)) return;
    _pending.add(record);
    _timer ??= Timer(const Duration(milliseconds: 500), () {
      _timer = null;
      final records = [..._pending];
      _pending.clear();
      if (records.isNotEmpty) onReady(records);
    });
  }

  void suppress(String id) {
    _seen.add(id);
    _pending.removeWhere((record) => record['id'] == id);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _pending.clear();
    _seen.clear();
    _events.clear();
  }
}
