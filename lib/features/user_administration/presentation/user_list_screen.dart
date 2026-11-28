import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../profile/domain/user_profile.dart';
import '../../profile/presentation/profile_avatar.dart';
import '../data/user_administration_service.dart';
import '../domain/admin_user.dart';
import 'create_user_screen.dart';
import 'edit_user_screen.dart';

enum _AccountAction { edit, status }

class UserListScreen extends StatefulWidget {
  const UserListScreen({super.key});

  @override
  State<UserListScreen> createState() => _UserListScreenState();
}

class _UserListScreenState extends State<UserListScreen> {
  final UserAdministrationService _service = UserAdministrationService();

  AdminUserPage? _result;
  bool _isLoading = true;
  bool _changingStatus = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadPage(1);
  }

  Future<void> _loadPage(int page) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await _service.listUsers(page: page, pageSize: 20);

      if (!mounted) {
        return;
      }

      setState(() {
        _result = result;
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = error.message;
      });
    } on FormatException {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = 'The server returned invalid user information.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _openCreateUser() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const CreateUserScreen()),
    );

    if (!mounted || created != true) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('User account created successfully.')),
    );

    await _loadPage(1);
  }

  String _roleLabel(UserRole? role) {
    return switch (role) {
      UserRole.bakeryManager => 'Bakery Manager',
      UserRole.systemAdministrator => 'System Administrator',
      null => 'Profile missing',
    };
  }

  Future<void> _actOnUser(AdminUser user, _AccountAction action) async {
    if (_changingStatus || _isLoading) return;
    if (action == _AccountAction.edit) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => EditUserScreen(user: user, service: _service),
        ),
      );
      if (mounted) await _loadPage(_result?.page ?? 1);
      return;
    }
    final active = user.accountStatus == AccountStatus.active;
    final verb = active ? 'Deactivate' : 'Reactivate';
    final name = user.fullName ?? user.email ?? 'this account';
    setState(() => _changingStatus = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('$verb $name?'),
          content: Text(
            active
                ? 'This user will lose access. Their existing activity and audit history will be kept.'
                : 'This user will regain access with their current role.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('$verb account'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await _service.updateUser(
        userId: user.userId,
        accountStatus: active ? AccountStatus.inactive : AccountStatus.active,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            active ? 'Account deactivated.' : 'Account reactivated.',
          ),
        ),
      );
      await _loadPage(_result?.page ?? 1);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ApiException
                  ? error.message
                  : 'Could not update account access.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _changingStatus = false);
    }
  }

  String _statusLabel(AccountStatus? status) {
    return switch (status) {
      AccountStatus.active => 'Active',
      AccountStatus.inactive => 'Inactive',
      null => 'Unavailable',
    };
  }

  @override
  void dispose() {
    _service.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;

    return Scaffold(
      appBar: AppBar(title: const Text('Users and Roles')),
      body: SafeArea(child: _buildBody(result)),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Create user',
        onPressed: _openCreateUser,
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildBody(AdminUserPage? result) {
    if (_isLoading && result == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null && result == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 56),
              const SizedBox(height: 16),
              Text(_errorMessage!, textAlign: TextAlign.center),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => _loadPage(1),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (result == null) {
      return const SizedBox.shrink();
    }

    final hasPrevious = result.page > 1;
    final hasNext = result.page * result.pageSize < result.total;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${result.total} user account(s)',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: _isLoading ? null : () => _loadPage(result.page),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        if (_isLoading) const LinearProgressIndicator(),
        if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _errorMessage!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _loadPage(result.page),
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              itemCount: result.users.length,
              itemBuilder: (context, index) {
                return _UserCard(
                  user: result.users[index],
                  roleLabel: _roleLabel(result.users[index].role),
                  statusLabel: _statusLabel(result.users[index].accountStatus),
                  canManage: !_isLoading && !_changingStatus,
                  onAction: (action) => _actOnUser(result.users[index], action),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: hasPrevious && !_isLoading
                    ? () => _loadPage(result.page - 1)
                    : null,
                icon: const Icon(Icons.chevron_left),
                label: const Text('Previous'),
              ),
              Expanded(
                child: Text('Page ${result.page}', textAlign: TextAlign.center),
              ),
              OutlinedButton.icon(
                onPressed: hasNext && !_isLoading
                    ? () => _loadPage(result.page + 1)
                    : null,
                icon: const Icon(Icons.chevron_right),
                label: const Text('Next'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({
    required this.user,
    required this.roleLabel,
    required this.statusLabel,
    required this.canManage,
    required this.onAction,
  });

  final AdminUser user;
  final String roleLabel;
  final String statusLabel;
  final bool canManage;
  final ValueChanged<_AccountAction> onAction;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ProfileAvatar(
                  name: user.fullName ?? '',
                  photoUrl: user.photoUrl,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    user.fullName ?? 'Missing user profile',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (user.hasCompleteProfile)
                  PopupMenuButton<_AccountAction>(
                    tooltip: 'Account actions',
                    enabled: canManage,
                    onSelected: onAction,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: _AccountAction.edit,
                        child: Text('Edit account'),
                      ),
                      if (user.accountStatus != null)
                        PopupMenuItem(
                          value: _AccountAction.status,
                          child: Text(
                            user.accountStatus == AccountStatus.active
                                ? 'Deactivate account'
                                : 'Reactivate account',
                          ),
                        ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(user.email ?? 'No email available'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(
                  avatar: const Icon(Icons.badge_outlined, size: 18),
                  label: Text(roleLabel),
                ),
                Chip(
                  avatar: const Icon(Icons.circle, size: 12),
                  label: Text(statusLabel),
                ),
                if (!user.hasCompleteProfile)
                  Chip(
                    backgroundColor: colorScheme.errorContainer,
                    avatar: Icon(
                      Icons.warning_amber,
                      color: colorScheme.onErrorContainer,
                    ),
                    label: Text(
                      'Profile missing',
                      style: TextStyle(color: colorScheme.onErrorContainer),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
