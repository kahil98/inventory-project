import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../../settings/data/settings_repository.dart';

final inventoryProductsProvider = StreamProvider(
  (ref) => FirebaseFirestore.instance
      .collection('products')
      .orderBy('name')
      .snapshots()
      .map((s) => s.docs),
);

final inventoryBalancesProvider = StreamProvider(
  (ref) => FirebaseFirestore.instance
      .collection('inventory_balances')
      .snapshots()
      .map((s) => s.docs),
);

class InventoryScreen extends ConsumerWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(body: Center(child: Text('$error'))),
      data: (value) {
        if (value == null) {
          return const Scaffold(
            body: Center(child: Text('Your account needs an assigned role.')),
          );
        }
        if (value == AppRole.warehouse ||
            {
              AppRole.administrator,
              AppRole.manager,
              AppRole.sales,
              AppRole.accountant,
            }.contains(value)) {
          return AppShell(
            title: 'Inventory',
            role: value,
            selectedRoute: '/inventory',
            child: const _InventoryContent(),
          );
        }
        return const Scaffold(
          body: Center(child: Text('You do not have access to inventory.')),
        );
      },
    );
  }
}

class _InventoryContent extends ConsumerWidget {
  const _InventoryContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(inventoryProductsProvider);
    final balances = ref.watch(inventoryBalancesProvider);
    final globalThreshold =
        (ref
                    .watch(businessSettingsProvider)
                    .asData
                    ?.value
                    .data()?['lowStockThreshold']
                as num?)
            ?.toInt() ??
        0;
    if (products.isLoading || balances.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = products.error ?? balances.error;
    if (error != null) {
      return Center(child: Text('Could not load inventory: $error'));
    }
    final balanceByProduct =
        <String, ({int quantity, int reserved, int costMinor})>{};
    for (final doc in balances.value ?? const []) {
      final data = doc.data();
      final productId = data['productId'];
      if (productId is! String) continue;
      final previous =
          balanceByProduct[productId] ??
          (quantity: 0, reserved: 0, costMinor: 0);
      balanceByProduct[productId] = (
        quantity: previous.quantity + ((data['onHand'] as num?)?.toInt() ?? 0),
        reserved:
            previous.reserved + ((data['reserved'] as num?)?.toInt() ?? 0),
        costMinor:
            previous.costMinor +
            ((data['inventoryValueMinor'] as num?)?.toInt() ?? 0),
      );
    }
    final rows = (products.value ?? const [])
        .where((doc) => doc.data()['active'] != false)
        .map((doc) {
          final product = doc.data();
          final balance =
              balanceByProduct[doc.id] ??
              (quantity: 0, reserved: 0, costMinor: 0);
          return _InventoryRow(
            id: doc.id,
            name: product['name'] as String? ?? doc.id,
            category: product['category'] as String? ?? '',
            quantity: balance.quantity,
            reserved: balance.reserved,
            minimum: ((product['minimumStock'] as num?)?.toInt() ?? 0) > 0
                ? (product['minimumStock'] as num).toInt()
                : globalThreshold,
            maximum: (product['maximumStock'] as num?)?.toInt() ?? 0,
            currency: 'USD',
            valueMinor: balance.costMinor,
          );
        })
        .toList();
    final low = rows
        .where((row) => row.quantity > 0 && row.quantity <= row.minimum)
        .length;
    final out = rows.where((row) => row.quantity <= 0).length;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Inventory',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Live stock balances. Purchases add stock when recorded, and confirmed sales deduct stock automatically.',
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _SummaryCard(
              label: 'Active products',
              value: '${rows.length}',
              icon: Icons.inventory_2_outlined,
            ),
            _SummaryCard(
              label: 'Low stock',
              value: '$low',
              icon: Icons.warning_amber_outlined,
            ),
            _SummaryCard(
              label: 'Out of stock',
              value: '$out',
              icon: Icons.remove_shopping_cart_outlined,
            ),
            _SummaryCard(
              label: 'Units on hand',
              value:
                  '${rows.fold<int>(0, (total, row) => total + row.quantity)}',
              icon: Icons.warehouse_outlined,
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (rows.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(28),
              child: Text('Create products to begin tracking inventory.'),
            ),
          )
        else ...[
          if (MediaQuery.sizeOf(context).width >= 760)
            Card(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const [
                    DataColumn(label: Text('Product')),
                    DataColumn(label: Text('Category')),
                    DataColumn(label: Text('On hand'), numeric: true),
                    DataColumn(label: Text('Reserved'), numeric: true),
                    DataColumn(label: Text('Available'), numeric: true),
                    DataColumn(label: Text('Minimum'), numeric: true),
                    DataColumn(label: Text('Stock status')),
                    DataColumn(label: Text('Inventory value')),
                  ],
                  rows: [
                    for (final row in rows)
                      DataRow(
                        cells: [
                          DataCell(Text(row.name)),
                          DataCell(Text(row.category)),
                          DataCell(Text('${row.quantity}')),
                          DataCell(Text('${row.reserved}')),
                          DataCell(Text('${row.quantity - row.reserved}')),
                          DataCell(Text('${row.minimum}')),
                          DataCell(_StockStatus(row: row)),
                          DataCell(
                            Text(
                              '${row.currency} ${(row.valueMinor / 100).toStringAsFixed(2)}',
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            )
          else
            ...rows.map(
              (row) => Card(
                child: ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: Text(row.name),
                  subtitle: Text(row.category),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('${row.quantity} on hand'),
                      _StockStatus(row: row),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _InventoryRow {
  const _InventoryRow({
    required this.id,
    required this.name,
    required this.category,
    required this.quantity,
    required this.reserved,
    required this.minimum,
    required this.maximum,
    required this.currency,
    required this.valueMinor,
  });
  final String id, name, category, currency;
  final int quantity, reserved, minimum, maximum, valueMinor;
}

class _StockStatus extends StatelessWidget {
  const _StockStatus({required this.row});
  final _InventoryRow row;
  @override
  Widget build(BuildContext context) {
    final (label, color) = row.quantity <= 0
        ? ('Out of stock', Theme.of(context).colorScheme.error)
        : row.maximum > 0 && row.quantity > row.maximum
        ? ('Overstocked', Theme.of(context).colorScheme.tertiary)
        : row.quantity <= row.minimum
        ? ('Low stock', Theme.of(context).colorScheme.error)
        : ('In stock', Theme.of(context).colorScheme.primary);
    return Text(
      label,
      style: TextStyle(color: color, fontWeight: FontWeight.w600),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.label,
    required this.value,
    required this.icon,
  });
  final String label, value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 205,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(label),
            Text(value, style: Theme.of(context).textTheme.headlineSmall),
          ],
        ),
      ),
    ),
  );
}
