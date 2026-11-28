import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../profile/domain/user_profile.dart';
import '../../profile/presentation/profile_avatar.dart';
import '../data/user_administration_service.dart';
import '../domain/admin_user.dart';

class EditUserScreen extends StatefulWidget {
  const EditUserScreen({required this.user, required this.service, super.key});

  final AdminUser user;
  final UserAdministrationService service;

  @override
  State<EditUserScreen> createState() => _EditUserScreenState();
}

class _EditUserScreenState extends State<EditUserScreen> {
  late String _savedName = widget.user.fullName ?? '';
  late final _name = TextEditingController(text: _savedName);
  bool _saving = false;
  bool _error = false;
  String? _message;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Widget _accountSummary(BuildContext context) {
    final user = widget.user;
    final theme = Theme.of(context);
    final role = switch (user.role) {
      UserRole.bakeryManager => 'Bakery Manager',
      UserRole.systemAdministrator => 'System Administrator',
      null => 'Role unavailable',
    };
    final status = switch (user.accountStatus) {
      AccountStatus.active => 'Active',
      AccountStatus.inactive => 'Inactive',
      null => 'Status unavailable',
    };
    final active = user.accountStatus == AccountStatus.active;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProfileAvatar(
              name: _savedName,
              photoUrl: user.photoUrl,
              radius: 26,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_savedName, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(role, style: theme.textTheme.bodyMedium),
                  if (user.email case final email?)
                    Text(email, style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Chip(
                    avatar: Icon(
                      active ? Icons.check_circle_outline : Icons.info_outline,
                      size: 16,
                    ),
                    label: Text(status),
                    visualDensity: VisualDensity.compact,
                    backgroundColor: active ? const Color(0xFFE7F4E9) : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_saving) return;
    final value = _name.text.trim();
    setState(() {
      _saving = true;
      _message = null;
      _error = false;
    });
    try {
      await widget.service.updateUser(
        userId: widget.user.userId,
        fullName: value,
      );
      _savedName = value;
      if (mounted) setState(() => _message = 'Name updated.');
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = true;
          _message = error is ApiException
              ? error.message
              : 'Could not save. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit account')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _accountSummary(context),
          const SizedBox(height: 20),
          TextField(
            controller: _name,
            enabled: !_saving,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Full name',
              prefixIcon: Icon(Icons.person_outline),
              helperText: 'Shown on the user’s Home screen.',
              helperMaxLines: 2,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed:
                _saving ||
                    _name.text.trim().isEmpty ||
                    _name.text.trim() == _savedName
                ? null
                : _submit,
            child: const Text('Save name'),
          ),
          if (_saving) const LinearProgressIndicator(),
          if (_message case final message?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                message,
                style: _error
                    ? TextStyle(color: Theme.of(context).colorScheme.error)
                    : null,
              ),
            ),
        ],
      ),
    ),
  );
}
