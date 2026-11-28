import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../leftovers/presentation/charity_partners_screen.dart';
import '../data/administration_service.dart';
import 'audit_screen.dart';
import 'calendar_screen.dart';
import 'kuala_lumpur_time.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({this.gateway, super.key});
  final AdministrationGateway? gateway;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final AdministrationGateway _gateway;
  final _name = TextEditingController();
  final _location = TextEditingController();
  TimeOfDay? _opens, _closes;
  String? _timezone;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _updatedAt;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? AdministrationService();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _location.dispose();
    if (widget.gateway == null) (_gateway as AdministrationService).close();
    super.dispose();
  }

  String _message(Object error) => error is ApiException
      ? error.message
      : error is FormatException
      ? error.message
      : 'Unable to load or save settings.';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _gateway.settings();
      final bakery = data['bakery'];
      if (bakery is! Map<String, dynamic>) {
        throw const FormatException('Invalid settings data.');
      }
      if (!mounted) return;
      setState(() {
        _name.text = bakery['name']?.toString() ?? '';
        _location.text = bakery['locationType']?.toString() ?? '';
        _opens = _parseTime(bakery['opensAt']);
        _closes = _parseTime(bakery['closesAt']);
        _timezone = bakery['timezone'] as String?;
        _updatedAt = formatKualaLumpurTimestamp(bakery['updatedAt']);
      });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(Future<void> Function() action) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Settings saved and audited.')),
      );
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveBakery() => _save(() async {
    await _gateway.saveBakery({
      'name': _name.text.trim(),
      'locationType': _location.text.trim(),
      'opensAt': _wireTime(_opens!),
      'closesAt': _wireTime(_closes!),
      'timezone': _timezone,
    });
  });

  TimeOfDay? _parseTime(Object? value) {
    final match = value is String
        ? RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(value)
        : null;
    if (match == null) return null;
    return TimeOfDay(hour: int.parse(match[1]!), minute: int.parse(match[2]!));
  }

  String _wireTime(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  Widget _timeRow(
    String label,
    TimeOfDay? value,
    ValueChanged<TimeOfDay> setValue,
  ) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.schedule),
    title: Text(label),
    subtitle: Text(
      value == null
          ? 'Choose a time'
          : formatClockTime(value.hour, value.minute),
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: _loading || _saving
        ? null
        : () async {
            final selected = await showTimePicker(
              context: context,
              initialTime: value ?? const TimeOfDay(hour: 6, minute: 0),
            );
            if (mounted && selected != null) setState(() => setValue(selected));
          },
  );

  Widget _field(String label, TextEditingController controller) => TextField(
    controller: controller,
    enabled: !_saving && !_loading,
    decoration: InputDecoration(labelText: label),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Bakery Settings'),
      actions: [
        IconButton(
          tooltip: 'Reload settings',
          onPressed: _loading || _saving ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_loading || _saving) const LinearProgressIndicator(),
          if (_error case final error?)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_updatedAt case final saved?) ...[
                    Text('Last saved $saved'),
                    const SizedBox(height: 12),
                  ],
                  _field('Bakery name', _name),
                  const SizedBox(height: 12),
                  _field('Location type', _location),
                  const SizedBox(height: 16),
                  Text(
                    'Business hours',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  _timeRow('Opens at', _opens, (value) => _opens = value),
                  _timeRow('Closes at', _closes, (value) => _closes = value),
                  const Divider(),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.public),
                    title: const Text('Time zone'),
                    subtitle: Text(
                      _timezone == 'Asia/Kuala_Lumpur'
                          ? 'Kuala Lumpur (MYT)'
                          : _timezone ?? 'Unavailable',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed:
                _loading ||
                    _saving ||
                    _opens == null ||
                    _closes == null ||
                    _timezone == null
                ? null
                : _saveBakery,
            child: const Text('Save changes'),
          ),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                for (final (index, (title, icon, page)) in const [
                  ('Audit History', Icons.history, AuditScreen()),
                  (
                    'Charity Partners',
                    Icons.handshake_outlined,
                    CharityPartnersScreen(),
                  ),
                  (
                    'KL Public Holidays',
                    Icons.event_available_outlined,
                    CalendarScreen(),
                  ),
                ].indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  ListTile(
                    dense: true,
                    leading: Icon(icon),
                    title: Text(title),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(
                      context,
                    ).push(MaterialPageRoute<void>(builder: (_) => page)),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
