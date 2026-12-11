import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../data/user_repository.dart';

class UsersScreen extends ConsumerWidget {
  const UsersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(body: Center(child: Text('$error'))),
      data: (value) {
        if (value != AppRole.administrator) {
          return const Scaffold(
            body: Center(child: Text('Administrator access required.')),
          );
        }
        return AppShell(
          title: 'Users',
          role: value!,
          selectedRoute: '/users',
          child: _UsersContent(
            currentUid: ref.watch(authStateProvider).value?.uid,
          ),
        );
      },
    );
  }
}

class _UsersContent extends ConsumerWidget {
  const _UsersContent({required this.currentUid});
  final String? currentUid;

  Future<void> _addExistingAccount(BuildContext context, WidgetRef ref) async {
    final email = TextEditingController();
    final formKey = GlobalKey<FormState>();
    var selectedRole = AppRole.sales;
    final result = await showDialog<(String, AppRole)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add existing account'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Account email'),
                  validator: (value) =>
                      value == null ||
                          !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                              .hasMatch(value.trim())
                      ? 'Enter a valid email address'
                      : null,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<AppRole>(
                  initialValue: selectedRole,
                  decoration: const InputDecoration(labelText: 'Role'),
                  items: AppRole.values
                      .map(
                        (role) => DropdownMenuItem(
                          value: role,
                          child: Text(role.label),
                        ),
                      )
                      .toList(),
                  onChanged: (role) {
                    if (role != null) setDialogState(() => selectedRole = role);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(dialogContext, (
                    email.text.trim(),
                    selectedRole,
                  ));
                }
              },
              child: const Text('Assign role'),
            ),
          ],
        ),
      ),
    );
    email.dispose();
    if (result == null) return;
    try {
      await ref
          .read(userRepositoryProvider)
          .assignExistingAccount(result.$1, result.$2);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Account added. The user must sign in again.'),
          ),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add account: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final users = ref.watch(usersProvider);
    return users.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Could not load users: $error'),
        ),
      ),
      data: (list) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Team access',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'Accounts are created in Firebase Authentication. '
            'Assign their access role here after they are registered.',
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () => _addExistingAccount(context, ref),
              icon: const Icon(Icons.person_add_outlined),
              label: const Text('Add existing account'),
            ),
          ),
          const SizedBox(height: 24),
          if (list.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No user profiles yet. Run the administrator bootstrap script.',
                ),
              ),
            )
          else
            ...list.map(
              (user) => _UserTile(user: user, isSelf: user.id == currentUid),
            ),
        ],
      ),
    );
  }
}

class _UserTile extends ConsumerStatefulWidget {
  const _UserTile({required this.user, required this.isSelf});
  final ManagedUser user;
  final bool isSelf;

  @override
  ConsumerState<_UserTile> createState() => _UserTileState();
}

class _UserTileState extends ConsumerState<_UserTile> {
  bool _busy = false;

  Future<void> _changeRole(AppRole role) async {
    if (role == widget.user.role) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Change access role?'),
        content: Text('Assign ${widget.user.email} the ${role.label} role?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Assign role'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(userRepositoryProvider).setRole(widget.user.id, role);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Role updated. The user must sign in again.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update role: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          children: [
            SizedBox(
              width: 260,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  child: Text(
                    user.email.isEmpty ? '?' : user.email[0].toUpperCase(),
                  ),
                ),
                title: Text(user.name.isEmpty ? user.email : user.name),
                subtitle: Text(user.name.isEmpty ? user.id : user.email),
              ),
            ),
            if (!user.active) const Chip(label: Text('Disabled')),
            DropdownButton<AppRole>(
              value: user.role,
              hint: const Text('Assign role'),
              onChanged: _busy
                  ? null
                  : (value) {
                      if (value != null) _changeRole(value);
                    },
              items: AppRole.values
                  .where(
                    (role) => !widget.isSelf || role == AppRole.administrator,
                  )
                  .map(
                    (role) =>
                        DropdownMenuItem(value: role, child: Text(role.label)),
                  )
                  .toList(),
            ),
            if (_busy)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
      ),
    );
  }
}
