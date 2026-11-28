import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/calendar_service.dart';
import 'kuala_lumpur_time.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({this.gateway, this.now, super.key});
  final CalendarGateway? gateway;
  final DateTime Function()? now;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late final CalendarGateway _gateway;
  late final int _currentYear;
  late int _year;
  bool _loading = true;
  bool _refreshing = false;
  bool _failed = false;
  bool _failedRefresh = false;
  Map<String, dynamic>? _summary;

  bool get _busy => _loading || _refreshing;
  bool get _hasSavedCalendar =>
      _summary?['coverage'] is Map ||
      (_summary?['events'] as List?)?.isNotEmpty == true;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? CalendarService();
    _currentYear = kualaLumpurTime((widget.now ?? DateTime.now)()).year;
    _year = _currentYear.clamp(2000, 2100);
    _run();
  }

  @override
  void dispose() {
    if (widget.gateway == null) (_gateway as CalendarService).close();
    super.dispose();
  }

  Future<void> _run({bool refresh = false}) async {
    final year = _year;
    setState(() {
      _loading = !refresh;
      _refreshing = refresh;
      _failed = false;
    });
    try {
      final data = refresh
          ? await _gateway.refresh(year)
          : await _gateway.year(year);
      if (data['year'] != year || data['events'] is! List) {
        throw const FormatException('Invalid holiday calendar.');
      }
      if (mounted) setState(() => _summary = data);
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _failedRefresh = refresh;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _chooseYear() async {
    final selected = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Choose a year'),
        content: SizedBox(
          width: 340,
          height: 260,
          child: YearPicker(
            firstDate: DateTime(2000),
            lastDate: DateTime(2100, 12, 31),
            currentDate: DateTime(_currentYear),
            selectedDate: DateTime(_year),
            onChanged: (date) => Navigator.pop(context, date.year),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (!mounted || selected == null || selected == _year) return;
    setState(() {
      _year = selected;
      _summary = null;
    });
    await _run();
  }

  Future<void> _openSource(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Report failures with the same message when the browser is unavailable.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the official calendar.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final coverage = _summary?['coverage'];
    final updated = formatKualaLumpurTimestamp(
      coverage is Map ? coverage['lastSuccessfulAt'] : null,
    );
    final months = <int, List<(DateTime, String)>>{};
    final sources = <Uri>{};
    void addSource(Object? value) {
      final uri = value is String ? Uri.tryParse(value) : null;
      if (uri != null &&
          ['http', 'https'].contains(uri.scheme) &&
          uri.host.isNotEmpty) {
        sources.add(uri);
      }
    }

    if (coverage is Map) addSource(coverage['sourceUrl']);
    for (final raw
        in (_summary?['events'] as List? ?? const []).whereType<Map>()) {
      final date = DateTime.tryParse(raw['eventDate']?.toString() ?? '');
      if (date == null || date.year != _year) continue;
      (months[date.month] ??= []).add((
        date,
        raw['eventName']?.toString() ?? 'Holiday',
      ));
      addSource(raw['sourceReference']);
    }
    final count = months.values.fold(0, (sum, rows) => sum + rows.length);
    final status = switch (_summary?['status']) {
      'READY' => 'Calendar ready',
      'REFRESH_DUE' => 'Calendar refresh due',
      'INCOMPLETE' => 'Calendar incomplete',
      _ when _busy && !_hasSavedCalendar => 'Loading calendar\u2026',
      _ when _failed && _loading == false && _summary == null =>
        'Calendar unavailable',
      _ => 'Calendar hasn\u2019t been loaded yet',
    };

    return Scaffold(
      appBar: AppBar(title: const Text('KL Public Holidays')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'This calendar helps the app account for public holidays in predictions and sales simulations.',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : _chooseYear,
                  icon: const Icon(Icons.calendar_month_outlined),
                  label: Text('Year: $_year'),
                ),
                FilledButton(
                  onPressed: _busy ? null : () => _run(refresh: true),
                  child: const Text('Refresh holidays'),
                ),
                if (_refreshing) const Text('Updating holidays\u2026'),
              ],
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '$_year \u00b7 Kuala Lumpur',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(status),
                    if (_hasSavedCalendar)
                      Text('$count ${count == 1 ? 'holiday' : 'holidays'}'),
                    if (updated != null) Text('Last updated $updated'),
                  ],
                ),
              ),
            ),
            if (_failed) ...[
              Text(
                _hasSavedCalendar
                    ? 'Couldn\u2019t update holidays. Showing the last saved calendar.'
                    : 'Couldn\u2019t load holidays.',
              ),
              if (!_hasSavedCalendar)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => _run(refresh: _failedRefresh),
                    child: const Text('Try again'),
                  ),
                ),
            ],
            if (_busy && !_hasSavedCalendar)
              for (var index = 0; index < 5; index++)
                Card(
                  child: Container(
                    height: 44,
                    margin: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
            for (final month in (months.keys.toList()..sort())) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Text(
                  calendarMonths[month - 1],
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              for (final (date, name) in months[month]!)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 64,
                        child: Text(
                          '${date.day} ${calendarMonths[month - 1].substring(0, 3)}',
                        ),
                      ),
                      Expanded(child: Text(name)),
                    ],
                  ),
                ),
            ],
            for (final source in sources)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _openSource(source),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(
                    sources.length == 1
                        ? 'View official calendar'
                        : 'View official calendar (${source.host})',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
