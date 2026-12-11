import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../data/notifications_repository.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});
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
              AppRole.accountant,
            }.contains(access)) {
          return const Scaffold(
            body: Center(
              child: Text('You do not have access to stock alerts.'),
            ),
          );
        }
        final notifications = ref.watch(notificationsProvider);
        final uid = ref.watch(authStateProvider).value?.uid;
        return AppShell(
          title: 'Notifications',
          role: access,
          selectedRoute: '/notifications',
          child: notifications.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) =>
                Center(child: Text('Could not load notifications: $error')),
            data: (docs) => ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  'Inventory alerts',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Stock alerts appear when a threshold is crossed. Overdue invoices and shipment dates are checked daily at 08:00 Beirut time.',
                ),
                const SizedBox(height: 12),
                if (docs.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No alerts yet.'),
                    ),
                  )
                else
                  ...docs.map((doc) => _NotificationCard(doc: doc, uid: uid)),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _NotificationCard extends ConsumerWidget {
  const _NotificationCard({required this.doc, required this.uid});
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final String? uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = doc.data();
    final readBy = (data['readBy'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toSet();
    final isRead = uid != null && readBy.contains(uid);
    final type = data['type'] as String? ?? 'low_stock';
    final created = (data['createdAt'] as Timestamp?)?.toDate();
    final title = switch (type) {
      'out_of_stock' =>
        'Out of stock · ${data['productName'] ?? data['sku'] ?? ''}',
      'overdue_invoice' => 'Overdue invoice · ${data['invoiceNumber'] ?? ''}',
      'delayed_shipment' =>
        'Delayed shipment · ${data['trackingNumber'] ?? data['shipmentId'] ?? ''}',
      'upcoming_shipment' =>
        'Shipment arriving soon · ${data['trackingNumber'] ?? data['shipmentId'] ?? ''}',
      'shipment_arrived' =>
        'Shipment arrived · ${data['trackingNumber'] ?? data['shipmentId'] ?? ''}',
      _ => 'Low stock · ${data['productName'] ?? data['sku'] ?? ''}',
    };
    final subtitle = switch (type) {
      'out_of_stock' || 'low_stock' =>
        'SKU ${data['sku'] ?? ''} · ${data['onHand'] ?? 0} on hand · minimum ${data['minimumStock'] ?? 0} · warehouse ${data['warehouseId'] ?? 'default'}',
      'overdue_invoice' =>
        '${data['customerName'] ?? ''} · Due ${_dateValue(data['dueDate'])} · Balance ${data['currency'] ?? 'USD'} ${(((data['remainingMinor'] as num?)?.toInt() ?? 0) / 100).toStringAsFixed(2)}',
      _ =>
        '${data['supplierName'] ?? ''} · ${data['shippingCompany'] ?? ''} · Expected ${_dateValue(data['expectedArrivalDate'])}',
    };
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(switch (type) {
            'out_of_stock' => Icons.remove_shopping_cart_outlined,
            'overdue_invoice' => Icons.event_busy_outlined,
            'delayed_shipment' => Icons.local_shipping_outlined,
            'upcoming_shipment' ||
            'shipment_arrived' => Icons.inventory_2_outlined,
            _ => Icons.warning_amber_outlined,
          }),
        ),
        title: Text(title),
        subtitle: Text(
          '$subtitle${created == null ? '' : ' · ${_date(created)}'}',
        ),
        trailing: isRead || uid == null
            ? const Icon(Icons.done, color: Colors.green)
            : IconButton(
                tooltip: 'Mark as read',
                onPressed: () async {
                  try {
                    await ref
                        .read(notificationsRepositoryProvider)
                        .markRead(doc.id);
                  } catch (error) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Could not mark alert read: $error'),
                        ),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.mark_email_read_outlined),
              ),
      ),
    );
  }
}

String _date(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String _dateValue(Object? value) => switch (value) {
  Timestamp stamp => _date(stamp.toDate()),
  DateTime date => _date(date),
  _ => '—',
};
