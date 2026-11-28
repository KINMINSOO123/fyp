import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../../profile/domain/user_profile.dart';
import '../data/leftover_service.dart';
import '../domain/leftover_models.dart';

enum _LeftoverFilter { all, toAllocate, donated, discarded }

class LeftoverManagementScreen extends StatefulWidget {
  const LeftoverManagementScreen({
    required this.role,
    this.gateway,
    this.initialDate,
    this.initialCategoryName,
    this.initialHistory = false,
    super.key,
  });
  final UserRole role;
  final LeftoverGateway? gateway;
  final String? initialDate;
  final String? initialCategoryName;
  final bool initialHistory;

  @override
  State<LeftoverManagementScreen> createState() =>
      _LeftoverManagementScreenState();
}

class _LeftoverManagementScreenState extends State<LeftoverManagementScreen>
    with WidgetsBindingObserver {
  late final LeftoverGateway _gateway;
  LeftoverDay? _day;
  bool _history = false;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  final _search = TextEditingController();
  _LeftoverFilter _filter = _LeftoverFilter.toAllocate;
  int _loadVersion = 0;
  Timer? _rolloverTimer;
  bool get _manager => widget.role == UserRole.bakeryManager;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _gateway = widget.gateway ?? LeftoverService();
    _search.text = widget.initialCategoryName ?? '';
    _history = widget.initialHistory && _manager;
    _load(widget.initialDate);
  }

  @override
  void dispose() {
    ++_loadVersion;
    _rolloverTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _search.dispose();
    if (widget.gateway == null) (_gateway as LeftoverService).close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(_day?.date);
  }

  String _message(Object error) {
    if (error is ApiException) return error.message;
    if (error is FormatException) return error.message;
    return 'Unable to load or save leftovers. Please try again.';
  }

  Future<void> _load([String? date]) async {
    final version = ++_loadVersion;
    _rolloverTimer?.cancel();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final day = await _gateway.list(date: date ?? _day?.date);
      if (!mounted || version != _loadVersion) return;
      final boundary = day.nextBoundaryAt;
      if (boundary != null) {
        final wait =
            boundary.difference(DateTime.now().toUtc()) +
            const Duration(seconds: 2);
        _rolloverTimer = Timer(
          wait.isNegative ? Duration.zero : wait,
          () => _load(_day?.date),
        );
      }
      setState(() {
        if (day.date != _day?.date) _filter = _LeftoverFilter.toAllocate;
        _day = day;
      });
    } catch (error) {
      if (mounted && version == _loadVersion) {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _chooseDate() async {
    final date = _day?.date;
    if (date == null || _busy || _loading) return;
    final chosen = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(date),
      firstDate: DateTime(2020),
      lastDate: DateTime.parse(date).isAfter(DateTime.now())
          ? DateTime.parse(date)
          : DateTime.now(),
    );
    if (chosen != null && mounted) {
      await _load(chosen.toIso8601String().substring(0, 10));
    }
  }

  Future<void> _allocate(LeftoverRow row, {required bool donation}) async {
    if (!_manager ||
        _busy ||
        _day?.allocationOpen != true ||
        row.remainingUnallocated == 0) {
      return;
    }
    setState(() => _busy = true);
    try {
      final charities = donation
          ? await _gateway.activeCharities()
          : <CharityPartner>[];
      if (!mounted) return;
      if (donation && charities.isEmpty) {
        setState(
          () => _error =
              'No active charity is available. An administrator must add one.',
        );
        return;
      }
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => _AllocationDialog(
          row: row,
          donation: donation,
          charities: charities,
          submit: (request) async {
            if (donation) {
              await _gateway.donate(
                row.dailyResultId,
                request.quantity,
                request.charityId!,
                request.detail.isEmpty ? null : request.detail,
              );
            } else {
              await _gateway.recordWaste(
                row.dailyResultId,
                request.quantity,
                request.detail,
                request.notes,
              );
            }
          },
        ),
      );
      if (saved != true || !mounted) return;
      setState(() => _error = null);
      if (mounted) await _load(_day?.date);
    } catch (error) {
      if (mounted) {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _advance(DonationRow donation) async {
    if (!_manager || _busy) return;
    if (donation.status != 'PENDING' && donation.status != 'COLLECTED') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm handover?'),
        content: Text(
          'Confirm that these bread units have been handed over to the selected charity. '
          '${donation.quantity} units for ${donation.charityPartnerName}. This does not allocate them again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm handover'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _gateway.advanceDonation(donation.id, 'COMPLETED');
      if (mounted) await _load(_day?.date);
    } catch (error) {
      if (mounted) await _load(_day?.date);
      if (mounted) {
        setState(
          () => _error =
              '${_message(error)} Review the current status before submitting again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _metric(String label, int value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('$value', style: Theme.of(context).textTheme.titleMedium),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final day = _day;
    final rows = [...?day?.items]
      ..sort((a, b) {
        final priority = b.remainingUnallocated.compareTo(
          a.remainingUnallocated,
        );
        return priority != 0
            ? priority
            : a.breadCategoryName.compareTo(b.breadCategoryName);
      });
    final query = _search.text.trim().toLowerCase();
    final visible = rows
        .where(
          (row) =>
              row.breadCategoryName.toLowerCase().contains(query) &&
              switch (_filter) {
                _LeftoverFilter.all => true,
                _LeftoverFilter.toAllocate => row.remainingUnallocated > 0,
                _LeftoverFilter.donated => row.donated > 0,
                _LeftoverFilter.discarded => row.wasted > 0,
              },
        )
        .toList();
    final unallocated = rows.fold<int>(
      0,
      (sum, row) => sum + row.remainingUnallocated,
    );
    final donated = rows.fold<int>(0, (sum, row) => sum + row.donated);
    final discarded = rows.fold<int>(0, (sum, row) => sum + row.wasted);
    return Scaffold(
      appBar: AppBar(title: const Text('Leftovers and Donations')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => _load(day?.date),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              24 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: _chooseDate,
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: Text(
                      day == null ? 'Loading...' : _dayLabel(day.date),
                    ),
                  ),
                  const Text('Simulated sales'),
                ],
              ),
              if (_manager)
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Allocation')),
                    ButtonSegment(value: true, label: Text('History')),
                  ],
                  selected: {_history},
                  onSelectionChanged: (value) =>
                      setState(() => _history = value.single),
                ),
              const SizedBox(height: 8),
              if (day != null) ...[
                if (!_history) ...[
                  if (!day.allocationOpen &&
                      day.items.any(
                        (item) => item.remainingUnallocated > 0,
                      )) ...[
                    const BakeryNotice(
                      'Historical unallocated balance. Bread is no longer available; no disposal is assumed without a recorded disposal.',
                      kind: BakeryNoticeKind.warning,
                    ),
                    const SizedBox(height: 12),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: _metric(
                          day.allocationOpen
                              ? 'To allocate'
                              : 'Unallocated (historical)',
                          unallocated,
                        ),
                      ),
                      Expanded(child: _metric('Donated', donated)),
                      Expanded(child: _metric('Discarded', discarded)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Search bread category',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _search.clear();
                                setState(() {});
                              },
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final (filter, label) in [
                        (_LeftoverFilter.all, 'All'),
                        (_LeftoverFilter.toAllocate, 'To allocate'),
                        (_LeftoverFilter.donated, 'Donated'),
                        (_LeftoverFilter.discarded, 'Discarded'),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: _filter == filter,
                          onSelected: (_) => setState(() {
                            _filter = filter;
                          }),
                        ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${visible.length} of ${rows.length} categories',
                        ),
                      ),
                      TextButton(
                        onPressed:
                            query.isEmpty && _filter == _LeftoverFilter.all
                            ? null
                            : () => setState(() {
                                _search.clear();
                                _filter = _LeftoverFilter.all;
                              }),
                        child: const Text('Clear filters'),
                      ),
                    ],
                  ),
                  if (visible.isEmpty && rows.isNotEmpty)
                    const Text('No matching bread categories.'),
                ],
              ],
              if (_loading || _busy) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (!_loading && day != null && day.items.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 20),
                  child: Text('No completed simulation results for this date.'),
                ),
              if (!_history)
                for (final row in visible)
                  Card(
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row.breadCategoryName,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            '${row.remainingUnallocated} ${row.remainingUnallocated == 1 ? "unit" : "units"} ${day?.allocationOpen == true ? "to allocate" : "unallocated"}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            '${row.leftover} left over \u00b7 ${row.donated} donated \u00b7 ${row.wasted} discarded',
                          ),
                          if (row.reserved > 0)
                            Text('${row.reserved} awaiting handover'),
                          if (_manager &&
                              day?.allocationOpen == true &&
                              row.remainingUnallocated > 0)
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                FilledButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _allocate(row, donation: true),
                                  child: const Text('Donate'),
                                ),
                                OutlinedButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _allocate(row, donation: false),
                                  child: const Text('Dispose'),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
              if (_history && day != null && !_loading)
                _History(
                  key: ValueKey((day.date, _loadVersion)),
                  day: day,
                  gateway: _gateway,
                  onHandover: _busy ? null : _advance,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _dayLabel(String value) {
  final date = DateTime.parse(value);
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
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
  return '${days[date.weekday - 1]}, ${date.day} ${months[date.month - 1]} ${date.year}';
}

class _History extends StatefulWidget {
  const _History({
    super.key,
    required this.day,
    required this.gateway,
    required this.onHandover,
  });
  final LeftoverDay day;
  final LeftoverGateway gateway;
  final ValueChanged<DonationRow>? onHandover;
  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  final _rows =
      <
        ({
          DateTime? at,
          String? result,
          int qty,
          String detail,
          DonationRow? donation,
          String? note,
        })
      >[];
  bool _moreDonations = true, _moreWaste = true, _loading = false;
  String? _error;
  int _page = 0;
  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final (donations, waste) = await (
        _moreDonations
            ? widget.gateway.donations(widget.day.date, page: _page + 1)
            : Future.value(<DonationRow>[]),
        _moreWaste
            ? widget.gateway.waste(widget.day.date, page: _page + 1)
            : Future.value(<WasteRow>[]),
      ).wait;
      if (!mounted) return;
      setState(() {
        _page++;
        _moreDonations = donations.length == 50;
        _moreWaste = waste.length == 50;
        _rows.addAll([
          for (final d in donations)
            (
              at: d.createdAt,
              result: d.dailyResultId,
              qty: d.quantity,
              detail: d.charityPartnerName,
              note: null,
              donation: d,
            ),
          for (final w in waste)
            (
              at: w.createdAt,
              result: w.dailyResultId,
              qty: w.quantity,
              detail: w.reason,
              note: w.notes?.trim(),
              donation: null,
            ),
        ]);
        _rows.sort(
          (a, b) => (b.at?.microsecondsSinceEpoch ?? 0).compareTo(
            a.at?.microsecondsSinceEpoch ?? 0,
          ),
        );
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not load allocation history.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _units(int quantity) =>
      '$quantity ${quantity == 1 ? 'unit' : 'units'}';

  String _statusLabel(String status) {
    final label = status.toLowerCase().replaceAll('_', ' ');
    return label.isEmpty
        ? 'Unknown'
        : '${label[0].toUpperCase()}${label.substring(1)}';
  }

  @override
  Widget build(BuildContext context) {
    final names = {
      for (final r in widget.day.items) r.dailyResultId: r.breadCategoryName,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('History for bread produced on ${_dayLabel(widget.day.date)}'),
        const SizedBox(height: 8),
        for (final isDonation in [true, false])
          Card(
            color: Colors.white,
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  color: isDonation
                      ? const Color(0xFFE6F1E7)
                      : const Color(0xFFF4E3D9),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(
                        isDonation
                            ? Icons.volunteer_activism_outlined
                            : Icons.delete_outline,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${isDonation ? 'Donations' : 'Disposals'} \u00b7 '
                          '${_units(widget.day.items.fold(0, (sum, row) => sum + (isDonation ? row.donated : row.wasted)))}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                for (final (index, record)
                    in _rows
                        .where((r) => (r.donation != null) == isDonation)
                        .indexed) ...[
                  if (index > 0)
                    const Divider(height: 1, indent: 12, endIndent: 12),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                names[record.result] ?? 'Bread',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _units(record.qty),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          record.detail,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (record.donation case final donation?) ...[
                          Chip(
                            label: Text(_statusLabel(donation.status)),
                            visualDensity: VisualDensity.compact,
                            labelStyle: Theme.of(context).textTheme.bodySmall,
                          ),
                          if ([
                            'PENDING',
                            'COLLECTED',
                          ].contains(donation.status))
                            TextButton(
                              onPressed: widget.onHandover == null
                                  ? null
                                  : () => widget.onHandover!(donation),
                              child: const Text('Confirm handover'),
                            ),
                        ],
                        if (record.note?.isNotEmpty == true)
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            expandedCrossAxisAlignment:
                                CrossAxisAlignment.stretch,
                            shape: const Border(),
                            dense: true,
                            title: const Text('View note'),
                            children: [Text(record.note!)],
                          ),
                      ],
                    ),
                  ),
                ],
                if (!_loading &&
                    _error == null &&
                    !_rows.any((r) => (r.donation != null) == isDonation))
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      isDonation
                          ? 'No donation records.'
                          : 'No disposal records.',
                    ),
                  ),
              ],
            ),
          ),
        if (_loading)
          const LinearProgressIndicator()
        else if (_error != null) ...[
          Text(_error!),
          TextButton(onPressed: _more, child: const Text('Retry')),
        ] else if (_moreWaste || _moreDonations)
          TextButton(onPressed: _more, child: const Text('Load more')),
      ],
    );
  }
}

class _AllocationRequest {
  const _AllocationRequest(
    this.quantity,
    this.charityId,
    this.detail,
    this.notes,
  );
  final int quantity;
  final String? charityId;
  final String detail;
  final String? notes;
}

class _AllocationDialog extends StatefulWidget {
  const _AllocationDialog({
    required this.row,
    required this.donation,
    required this.charities,
    required this.submit,
  });
  final LeftoverRow row;
  final bool donation;
  final List<CharityPartner> charities;
  final Future<void> Function(_AllocationRequest) submit;
  @override
  State<_AllocationDialog> createState() => _AllocationDialogState();
}

class _AllocationDialogState extends State<_AllocationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _quantity = TextEditingController();
  final _detail = TextEditingController();
  String? _charityId;
  String? _reason;
  bool _submitted = false;
  String? _saveError;
  @override
  void dispose() {
    _quantity.dispose();
    _detail.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.donation ? 'Confirm donation' : 'Confirm disposal'),
    content: Form(
      key: _formKey,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.row.breadCategoryName}: ${widget.row.remainingUnallocated} units available',
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _quantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Quantity'),
              validator: (value) {
                final number = int.tryParse(value?.trim() ?? '');
                if (number == null ||
                    number <= 0 ||
                    number > widget.row.remainingUnallocated) {
                  return 'Enter 1 to ${widget.row.remainingUnallocated} units.';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            if (widget.donation)
              DropdownButtonFormField<String>(
                initialValue: _charityId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Active charity'),
                items: widget.charities
                    .map(
                      (partner) => DropdownMenuItem(
                        value: partner.id,
                        child: Text(
                          partner.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _charityId = value),
                validator: (value) =>
                    value == null ? 'Choose a charity.' : null,
              ),
            if (widget.donation) const SizedBox(height: 16),
            if (!widget.donation)
              DropdownButtonFormField<String>(
                initialValue: _reason,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Reason'),
                items: const [
                  DropdownMenuItem(
                    value: 'OVERPRODUCTION',
                    child: Text('Overproduction'),
                  ),
                  DropdownMenuItem(value: 'EXPIRED', child: Text('Expired')),
                  DropdownMenuItem(
                    value: 'QUALITY_ISSUE',
                    child: Text('Quality issue'),
                  ),
                  DropdownMenuItem(value: 'DAMAGED', child: Text('Damaged')),
                  DropdownMenuItem(value: 'OTHER', child: Text('Other')),
                ],
                onChanged: (value) => setState(() => _reason = value),
                validator: (value) => value == null ? 'Choose a reason.' : null,
              ),
            if (!widget.donation) const SizedBox(height: 16),
            TextFormField(
              controller: _detail,
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'Notes (optional)'),
            ),
            if (widget.donation) ...[
              const SizedBox(height: 12),
              const Text(
                'Confirm that these bread units have been handed over to the selected charity.',
              ),
            ],
            if (_saveError != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _saveError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _submitted ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _submitted
            ? null
            : () async {
                if (_submitted) return;
                if (!_formKey.currentState!.validate()) return;
                final request = _AllocationRequest(
                  int.parse(_quantity.text.trim()),
                  _charityId,
                  widget.donation ? _detail.text.trim() : _reason!,
                  widget.donation
                      ? null
                      : (_detail.text.trim().isEmpty
                            ? null
                            : _detail.text.trim()),
                );
                setState(() {
                  _submitted = true;
                  _saveError = null;
                });
                try {
                  await widget.submit(request);
                  if (context.mounted) {
                    Navigator.pop(context, true);
                  }
                } catch (_) {
                  if (mounted) {
                    setState(() {
                      _submitted = false;
                      _saveError =
                          'Could not save. Check the balance and try again.';
                    });
                  }
                }
              },
        child: Text(
          _submitted
              ? 'Saving...'
              : (widget.donation ? 'Confirm Donation' : 'Confirm disposal'),
        ),
      ),
    ],
  );
}
