import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_theme.dart';
import '../data/leftover_service.dart';
import '../domain/leftover_models.dart';

class CharityPartnersScreen extends StatefulWidget {
  const CharityPartnersScreen({this.gateway, super.key});
  final CharityAdminGateway? gateway;
  @override
  State<CharityPartnersScreen> createState() => _CharityPartnersScreenState();
}

class _CharityPartnersScreenState extends State<CharityPartnersScreen> {
  late final CharityAdminGateway _gateway;
  List<CharityPartner> _partners = [];
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? CharityAdminService();
    _load();
  }

  @override
  void dispose() {
    if (widget.gateway == null) (_gateway as CharityAdminService).close();
    super.dispose();
  }

  String _message(Object error) {
    if (error is ApiException) return error.message;
    if (error is FormatException) return error.message;
    return 'Unable to save or load charity partners.';
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final partners = [...await _gateway.list()]
        ..sort((a, b) {
          if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
          final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          return byName != 0 ? byName : a.id.compareTo(b.id);
        });
      if (mounted) setState(() => _partners = partners);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit([CharityPartner? partner]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => _CharityEditor(
        partner: partner,
        save: (input) => _gateway.save(
          id: partner?.id,
          name: input.name,
          contactInfo: input.contactInfo,
          isActive: input.isActive,
        ),
      ),
    );
    if (saved != true || !mounted) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Partner updated')));
  }

  Widget _addPartner() => FilledButton.icon(
    onPressed: _loading ? null : () => _edit(),
    icon: const Icon(Icons.add),
    label: const Text('Add partner'),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Charity Partners')),
    body: SafeArea(
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_partners.isNotEmpty)
              Align(alignment: Alignment.centerLeft, child: _addPartner()),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (!_loading && _error == null && _partners.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  children: [
                    const Text('No charity partners yet'),
                    const SizedBox(height: 8),
                    _addPartner(),
                  ],
                ),
              ),
            for (final partner in _partners)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Card(
                  color: BakeryColors.surface,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF3E7DD),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.volunteer_activism_outlined,
                        color: BakeryColors.primary,
                      ),
                    ),
                    title: Text(
                      partner.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (partner.contactInfo case final contact?)
                          Text(
                            contact,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        Chip(
                          label: Text(partner.isActive ? 'Active' : 'Inactive'),
                          backgroundColor: partner.isActive
                              ? const Color(0xFFE7F4E9)
                              : const Color(0xFFEFEBE9),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _loading ? null : () => _edit(partner),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _CharityInput {
  const _CharityInput(this.name, this.contactInfo, this.isActive);
  final String name;
  final String? contactInfo;
  final bool isActive;
}

class _CharityEditor extends StatefulWidget {
  const _CharityEditor({this.partner, required this.save});
  final Future<void> Function(_CharityInput) save;
  final CharityPartner? partner;
  @override
  State<_CharityEditor> createState() => _CharityEditorState();
}

class _CharityEditorState extends State<_CharityEditor> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _contact;
  late bool _active;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.partner?.name ?? '');
    _contact = TextEditingController(text: widget.partner?.contactInfo ?? '');
    _active = widget.partner?.isActive ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final contact = _contact.text.trim();
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(
        _CharityInput(
          _name.text.trim(),
          contact.isEmpty ? null : contact,
          _active,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is ApiException
            ? error.message
            : 'Could not save the partner. Try again.';
      });
    }
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required int limit,
    bool optional = false,
  }) => TextFormField(
    controller: controller,
    enabled: !_saving,
    maxLength: limit,
    minLines: 1,
    maxLines: optional ? 3 : 1,
    textInputAction: optional ? TextInputAction.newline : TextInputAction.next,
    decoration: InputDecoration(labelText: label, helperText: ' '),
    buildCounter:
        (context, {required currentLength, required isFocused, maxLength}) =>
            currentLength >= limit * 0.9 ? Text('$currentLength/$limit') : null,
    validator: (value) {
      final text = value?.trim() ?? '';
      if (!optional && text.isEmpty) return 'Enter a partner name.';
      if (text.length > limit) return 'Use $limit characters or fewer.';
      return null;
    },
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.partner == null
                            ? 'Add charity partner'
                            : 'Edit charity partner',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 16),
                      _field(
                        controller: _name,
                        label: 'Partner name',
                        limit: 120,
                      ),
                      const SizedBox(height: 8),
                      _field(
                        controller: _contact,
                        label: 'Contact details (optional)',
                        limit: 500,
                        optional: true,
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Available for donations'),
                        subtitle: const Text(
                          'Active partners appear when recording a donation',
                        ),
                        value: _active,
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _active = value),
                      ),
                      if (_error case final error?)
                        Text(
                          error,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving?' : 'Save changes'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
