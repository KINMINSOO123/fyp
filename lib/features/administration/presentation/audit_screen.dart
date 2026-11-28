import 'package:flutter/material.dart';

import '../../../core/theme/bakery_theme.dart';
import '../../user_administration/data/user_administration_service.dart';
import '../data/administration_service.dart';
import 'kuala_lumpur_time.dart';

typedef _Filters = ({
  DateTimeRange? dates,
  String? activity,
  String? actor,
  String? result,
});

class AuditScreen extends StatefulWidget {
  const AuditScreen({this.gateway, this.loadPeople, this.now, super.key});
  final AdministrationGateway? gateway;
  final Future<Map<String, String>> Function()? loadPeople;
  final DateTime Function()? now;

  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> {
  late final AdministrationGateway _gateway;
  _Filters _filters = (dates: null, activity: null, actor: null, result: null);
  List<Map<String, dynamic>> _events = [];
  int _page = 1;
  int _total = 0;
  int _pageSize = 50;
  bool _loading = true;
  bool _failed = false;

  DateTime get _today =>
      DateUtils.dateOnly(kualaLumpurTime((widget.now ?? DateTime.now)()));

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? AdministrationService();
    _load();
  }

  @override
  void dispose() {
    if (widget.gateway == null) (_gateway as AdministrationService).close();
    super.dispose();
  }

  String _utcMidnight(DateTime date, {int days = 0}) => DateTime.utc(
    date.year,
    date.month,
    date.day + days,
  ).subtract(const Duration(hours: 8)).toIso8601String();

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final dates = _filters.dates;
      final data = await _gateway.audit({
        'page': '$_page',
        if (dates != null) 'fromUtc': _utcMidnight(dates.start),
        if (dates != null) 'toExclusiveUtc': _utcMidnight(dates.end, days: 1),
        'activityType': ?_filters.activity,
        'actorUserId': ?_filters.actor,
        'outcome': ?_filters.result,
      });
      if (!mounted) return;
      final events = (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .toList();
      setState(() {
        _events = events;
        _total = data['total'] as int;
        _pageSize = data['pageSize'] as int? ?? 50;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<Map<String, String>> _people() async {
    final service = UserAdministrationService();
    try {
      final people = <String, String>{};
      for (var page = 1; ; page++) {
        final result = await service.listUsers(page: page, pageSize: 50);
        for (final user in result.users) {
          final name = user.fullName?.trim();
          if (name != null && name.isNotEmpty) people[user.userId] = name;
        }
        if (page * result.pageSize >= result.total || result.users.isEmpty) {
          return people;
        }
      }
    } finally {
      service.close();
    }
  }

  Future<void> _showFilters() async {
    final result = await showModalBottomSheet<_Filters>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _AuditFilterSheet(
        initial: _filters,
        today: _today,
        loadPeople: widget.loadPeople ?? _people,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _filters = result;
      _page = 1;
    });
    await _load();
  }

  (String, IconData) _activity(String code) => switch (code) {
    'KL_HOLIDAYS_SYNCED' => (
      'KL public holidays updated',
      Icons.event_available_outlined,
    ),
    'CHARITY_PARTNER_CREATED' => (
      'Charity partner added',
      Icons.volunteer_activism_outlined,
    ),
    'CHARITY_PARTNER_UPDATED' => (
      'Charity partner updated',
      Icons.volunteer_activism_outlined,
    ),
    'MODEL_CANDIDATE_ACTIVATED' => (
      'Prediction model activated',
      Icons.model_training,
    ),
    'MODEL_EVALUATION_RECORDED' => (
      'Prediction model evaluated',
      Icons.model_training,
    ),
    'MODEL_VERSION_RESTORED' => (
      'Prediction model restored',
      Icons.model_training,
    ),
    'LEFTOVER_AUTO_DISPOSED' => (
      'Leftovers discarded at closing',
      Icons.delete_outline,
    ),
    _ => (
      code.isEmpty
          ? 'Activity recorded'
          : '${code[0]}${code.substring(1).toLowerCase().replaceAll('_', ' ')}',
      Icons.history_outlined,
    ),
  };

  Widget _entry(Map<String, dynamic> event) {
    final (title, icon) = _activity(event['eventType'] as String? ?? '');
    final instant = DateTime.tryParse(event['createdAt']?.toString() ?? '');
    final local = instant == null ? null : kualaLumpurTime(instant);
    final actor =
        event['actorName'] ??
        (event['automated'] == true ? 'System' : 'Unknown user');
    final item = event['itemName'] as String?;
    final result = event['outcome'];
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: BakeryColors.primary, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  [?item, 'by $actor'].join(' \u00b7 '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (result == 'FAILURE' || result == 'BLOCKED')
                  Chip(
                    label: Text(result == 'BLOCKED' ? 'Blocked' : 'Failed'),
                    backgroundColor: const Color(0xFFFFEDCF),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
          if (local != null) ...[
            const SizedBox(width: 8),
            Text(
              formatClockTime(local.hour, local.minute),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final days = <DateTime?, List<Map<String, dynamic>>>{};
    for (final event in _events) {
      final instant = DateTime.tryParse(event['createdAt']?.toString() ?? '');
      final day = instant == null
          ? null
          : DateUtils.dateOnly(kualaLumpurTime(instant));
      (days[day] ??= []).add(event);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Audit History')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _loading ? null : _showFilters,
                icon: const Icon(Icons.filter_list),
                label: const Text('Filters'),
              ),
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_failed) ...[
              const Text('Could not load activity.'),
              TextButton(onPressed: _load, child: const Text('Try again')),
            ] else if (!_loading && days.isEmpty)
              const Text('No activity matches these filters'),
            if (!_failed && !_loading)
              for (final group in days.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Text(
                    _dayLabel(group.key),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                Card(
                  color: BakeryColors.surface,
                  child: Column(
                    children: [
                      for (final (index, event) in group.value.indexed) ...[
                        if (index > 0)
                          const Divider(height: 1, indent: 12, endIndent: 12),
                        _entry(event),
                      ],
                    ],
                  ),
                ),
              ],
            if (_total > _pageSize && !_failed)
              Row(
                children: [
                  TextButton(
                    onPressed: _page > 1 && !_loading
                        ? () {
                            _page--;
                            _load();
                          }
                        : null,
                    child: const Text('Previous'),
                  ),
                  Expanded(
                    child: Text('Page $_page', textAlign: TextAlign.center),
                  ),
                  TextButton(
                    onPressed: _page * _pageSize < _total && !_loading
                        ? () {
                            _page++;
                            _load();
                          }
                        : null,
                    child: const Text('Next'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String _dayLabel(DateTime? day) {
    if (day == null) return 'Date unavailable';
    final date = '${day.day} ${calendarMonths[day.month - 1].substring(0, 3)}';
    if (day == _today) return 'Today \u00b7 $date';
    return day.year == _today.year ? date : '$date ${day.year}';
  }
}

class _AuditFilterSheet extends StatefulWidget {
  const _AuditFilterSheet({
    required this.initial,
    required this.today,
    required this.loadPeople,
  });
  final _Filters initial;
  final DateTime today;
  final Future<Map<String, String>> Function() loadPeople;

  @override
  State<_AuditFilterSheet> createState() => _AuditFilterSheetState();
}

class _AuditFilterSheetState extends State<_AuditFilterSheet> {
  late _Filters _draft = widget.initial;
  late final Future<Map<String, String>> _people = widget.loadPeople();

  Widget _options(
    String label,
    String? selected,
    Map<String, String> options,
    ValueChanged<String?> changed,
  ) => DropdownButtonFormField<String>(
    key: ValueKey((label, selected)),
    isExpanded: true,
    initialValue: selected != null && options.containsKey(selected)
        ? selected
        : '',
    decoration: InputDecoration(labelText: label),
    items: [
      const DropdownMenuItem(value: '', child: Text('Any')),
      for (final item in options.entries)
        DropdownMenuItem(value: item.key, child: Text(item.value)),
    ],
    onChanged: (value) => changed(value == '' ? null : value),
  );

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Filters', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          const Text('Date range'),
          OutlinedButton.icon(
            icon: const Icon(Icons.date_range),
            label: Text(
              _draft.dates == null
                  ? 'Any date'
                  : '${MaterialLocalizations.of(context).formatCompactDate(_draft.dates!.start)} \u2013 ${MaterialLocalizations.of(context).formatCompactDate(_draft.dates!.end)}',
            ),
            onPressed: () async {
              final range = await showDateRangePicker(
                context: context,
                firstDate: DateTime(2020),
                lastDate: widget.today,
                currentDate: widget.today,
                initialDateRange: _draft.dates,
                helpText: 'Select bakery dates',
              );
              if (mounted && range != null) {
                setState(
                  () => _draft = (
                    dates: range,
                    activity: _draft.activity,
                    actor: _draft.actor,
                    result: _draft.result,
                  ),
                );
              }
            },
          ),
          const SizedBox(height: 12),
          _options(
            'Activity type',
            _draft.activity,
            const {
              'charities': 'Charity partners',
              'models': 'Prediction models',
              'holidays': 'Public holidays',
            },
            (value) => setState(
              () => _draft = (
                dates: _draft.dates,
                activity: value,
                actor: _draft.actor,
                result: _draft.result,
              ),
            ),
          ),
          const SizedBox(height: 12),
          FutureBuilder(
            future: _people,
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return Text(
                  snapshot.hasError
                      ? 'Changed by: names unavailable'
                      : 'Loading names...',
                );
              }
              final names = snapshot.data!.entries.toList()
                ..sort(
                  (a, b) =>
                      a.value.toLowerCase().compareTo(b.value.toLowerCase()),
                );
              return _options(
                'Changed by',
                _draft.actor,
                Map.fromEntries(names),
                (value) => setState(
                  () => _draft = (
                    dates: _draft.dates,
                    activity: _draft.activity,
                    actor: value,
                    result: _draft.result,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          _options(
            'Result',
            _draft.result,
            const {'SUCCESS': 'Succeeded', 'FAILURE': 'Failed'},
            (value) => setState(
              () => _draft = (
                dates: _draft.dates,
                activity: _draft.activity,
                actor: _draft.actor,
                result: value,
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => setState(
              () => _draft = (
                dates: null,
                activity: null,
                actor: null,
                result: null,
              ),
            ),
            child: const Text('Clear filters'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _draft),
            child: const Text('Apply filters'),
          ),
        ],
      ),
    ),
  );
}
