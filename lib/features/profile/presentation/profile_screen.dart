import 'package:flutter/material.dart';

import '../../auth/application/session_controller.dart';
import '../domain/user_profile.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({required this.sessionController, super.key});

  final SessionController sessionController;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  final _nameFocus = FocusNode();

  @override
  void initState() {
    super.initState();

    _nameController = TextEditingController(
      text: widget.sessionController.profile?.fullName ?? '',
    );
    _nameController.addListener(_refreshNameState);
    _nameFocus.addListener(_refreshNameState);
  }

  void _refreshNameState() {
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final profile = widget.sessionController.profile;
    if (profile == null ||
        widget.sessionController.isUpdatingProfile ||
        _nameController.text.trim() == profile.fullName.trim()) {
      return;
    }
    FocusScope.of(context).unfocus();

    if (!_formKey.currentState!.validate()) {
      return;
    }

    final succeeded = await widget.sessionController.updateFullName(
      _nameController.text.trim(),
    );

    if (!mounted) {
      return;
    }

    if (widget.sessionController.status == SessionStatus.signedOut) {
      Navigator.of(context).pop();
      return;
    }

    if (succeeded) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile updated successfully.')),
      );
    }
  }

  @override
  void dispose() {
    _nameController.removeListener(_refreshNameState);
    _nameFocus.removeListener(_refreshNameState);
    _nameController.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.sessionController,
      builder: (context, _) {
        final profile = widget.sessionController.profile;

        if (profile == null) {
          return const Scaffold(
            body: Center(child: Text('Profile is unavailable.')),
          );
        }

        final roleLabel = switch (profile.role) {
          UserRole.bakeryManager => 'Bakery Manager',
          UserRole.systemAdministrator => 'System Administrator',
        };

        final statusLabel = switch (profile.accountStatus) {
          AccountStatus.active => 'Active',
          AccountStatus.inactive => 'Inactive',
        };

        final isSaving = widget.sessionController.isUpdatingProfile;
        final hasChanges =
            _nameController.text.trim() != profile.fullName.trim();

        return Scaffold(
          appBar: AppBar(title: const Text('My Profile')),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _nameController,
                      focusNode: _nameFocus,
                      enabled: !isSaving,
                      maxLength: 100,
                      decoration: InputDecoration(
                        labelText: 'Full name',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.person_outline),
                        counterText: _nameFocus.hasFocus ? null : '',
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Full name is required.';
                        }

                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    Card(
                      color: Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Account information',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 14),
                            _accountRow(
                              icon: Icons.admin_panel_settings_outlined,
                              label: 'Role',
                              value: Text(roleLabel),
                            ),
                            const SizedBox(height: 14),
                            _accountRow(
                              icon: Icons.verified_user_outlined,
                              label: 'Account status',
                              value: Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(statusLabel),
                                backgroundColor:
                                    profile.accountStatus ==
                                        AccountStatus.active
                                    ? const Color(0xFFE7F4E9)
                                    : Theme.of(
                                        context,
                                      ).colorScheme.surfaceContainerHighest,
                                labelStyle: TextStyle(
                                  color:
                                      profile.accountStatus ==
                                          AccountStatus.active
                                      ? const Color(0xFF205C35)
                                      : Theme.of(context).colorScheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                                side: BorderSide.none,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.sessionController.profileUpdateError !=
                        null) ...[
                      const SizedBox(height: 16),
                      Text(
                        widget.sessionController.profileUpdateError!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: isSaving || !hasChanges ? null : _save,
                      icon: isSaving
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: const Text('Save Profile'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _accountRow({
    required IconData icon,
    required String label,
    required Widget value,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 22),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 4),
            value,
          ],
        ),
      ),
    ],
  );
}
