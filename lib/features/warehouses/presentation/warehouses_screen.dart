import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../data/warehouse_repository.dart';

class WarehousesScreen extends ConsumerWidget {
  const WarehousesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(body: Center(child: Text('$error'))),
      data: (access) {
        if (access == null ||
            !{
              AppRole.administrator,
              AppRole.manager,
              AppRole.warehouse,
            }.contains(access)) {
          return const Scaffold(
            body: Center(child: Text('You do not have access to warehouses.')),
          );
        }
        return AppShell(
          title: 'Warehouses',
          role: access,
          selectedRoute: '/warehouses',
          child: _WarehouseList(role: access),
        );
      },
    );
  }
}

class _WarehouseList extends ConsumerWidget {
  const _WarehouseList({required this.role});
  final AppRole role;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final warehouses = ref.watch(warehousesProvider);
    return warehouses.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) =>
          Center(child: Text('Could not load warehouses: $error')),
      data: (docs) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Warehouse locations',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Stock is tracked by warehouse ID. Keep existing IDs stable to preserve stock history.',
                  ),
                ],
              ),
              if (role == AppRole.administrator || role == AppRole.manager)
                FilledButton.icon(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const _WarehouseForm(),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Add warehouse'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Existing stock operations default to the ID “default”. Add a warehouse with ID “default” to label that existing location.',
              ),
            ),
          ),
          if (docs.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No warehouse profiles yet.'),
              ),
            )
          else
            ...docs.map((doc) => _WarehouseCard(doc: doc, role: role)),
        ],
      ),
    );
  }
}

class _WarehouseCard extends ConsumerWidget {
  const _WarehouseCard({required this.doc, required this.role});
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final AppRole role;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = doc.data();
    final active = data['active'] != false;
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(active ? Icons.warehouse_outlined : Icons.warehouse),
        ),
        title: Text('${data['name'] ?? 'Warehouse'} · ${data['code'] ?? ''}'),
        subtitle: Text(
          'ID: ${doc.id}${(data['address'] as String? ?? '').isEmpty ? '' : ' · ${data['address']}'}${active ? '' : ' · Archived'}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (role == AppRole.administrator || role == AppRole.manager)
              IconButton(
                tooltip: 'Edit',
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => _WarehouseForm(doc: doc),
                ),
                icon: const Icon(Icons.edit_outlined),
              ),
            if (role == AppRole.administrator || role == AppRole.manager)
              IconButton(
                tooltip: active ? 'Archive' : 'Reactivate',
                onPressed: () async {
                  try {
                    await ref.read(warehouseRepositoryProvider).save({
                      'warehouseId': doc.id,
                      'name': data['name'],
                      'code': data['code'],
                      'address': data['address'] ?? '',
                      'active': !active,
                    });
                  } catch (error) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('$error')));
                    }
                  }
                },
                icon: Icon(
                  active ? Icons.archive_outlined : Icons.unarchive_outlined,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WarehouseForm extends ConsumerStatefulWidget {
  const _WarehouseForm({this.doc});
  final QueryDocumentSnapshot<Map<String, dynamic>>? doc;
  @override
  ConsumerState<_WarehouseForm> createState() => _WarehouseFormState();
}

class _WarehouseFormState extends ConsumerState<_WarehouseForm> {
  final _form = GlobalKey<FormState>();
  late final _id = TextEditingController(text: widget.doc?.id ?? '');
  late final _name = TextEditingController(
    text: widget.doc?.data()['name'] as String? ?? '',
  );
  late final _code = TextEditingController(
    text: widget.doc?.data()['code'] as String? ?? '',
  );
  late final _address = TextEditingController(
    text: widget.doc?.data()['address'] as String? ?? '',
  );
  bool _busy = false;

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    _code.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await ref.read(warehouseRepositoryProvider).save({
        if (_id.text.trim().isNotEmpty) 'warehouseId': _id.text.trim(),
        'name': _name.text.trim(),
        'code': _code.text.trim().toUpperCase(),
        'address': _address.text.trim(),
        'active': true,
      });
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save warehouse: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.doc == null ? 'Add warehouse' : 'Edit warehouse'),
    content: SizedBox(
      width: 460,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _id,
              enabled: widget.doc == null,
              decoration: const InputDecoration(
                labelText: 'Warehouse ID (optional; use “default” for the primary location)',
              ),
              validator: (value) => value != null && value.contains('/')
                  ? 'ID cannot contain a slash.'
                  : null,
            ),
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Name is required.'
                  : null,
            ),
            TextFormField(
              controller: _code,
              decoration: const InputDecoration(labelText: 'Unique code'),
              validator: (value) =>
                  value == null ||
                      !RegExp(r'^[A-Za-z0-9_-]{1,24}$').hasMatch(value.trim())
                  ? 'Use up to 24 letters, numbers, hyphens, or underscores.'
                  : null,
            ),
            TextFormField(
              controller: _address,
              decoration: const InputDecoration(labelText: 'Address'),
              maxLines: 2,
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(_busy ? 'Saving…' : 'Save warehouse'),
      ),
    ],
  );
}
