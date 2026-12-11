import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../../core/widgets/barcode_scanner_dialog.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../data/inventory_repository.dart';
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
            child: _InventoryContent(
              canWrite: {
                AppRole.administrator,
                AppRole.manager,
                AppRole.warehouse,
              }.contains(value),
            ),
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
  const _InventoryContent({required this.canWrite});
  final bool canWrite;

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
            sku: product['sku'] as String? ?? doc.id,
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
            if (canWrite)
              FilledButton.icon(
                onPressed: () => _openStockOperation(context, ref),
                icon: const Icon(Icons.tune),
                label: const Text('Stock operation'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Live stock balances by product and warehouse. Goods receipts and adjustments post through audited server workflows.',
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
                    DataColumn(label: Text('SKU')),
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
                          DataCell(Text(row.sku)),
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
                  subtitle: Text('${row.sku} · ${row.category}'),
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

  Future<void> _openStockOperation(BuildContext context, WidgetRef ref) async {
    final products =
        ref.read(inventoryProductsProvider).asData?.value ??
        <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a product before changing stock.')),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _StockOperationDialog(products: products),
    );
  }
}

class _StockOperationDialog extends ConsumerStatefulWidget {
  const _StockOperationDialog({required this.products});
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> products;
  @override
  ConsumerState<_StockOperationDialog> createState() =>
      _StockOperationDialogState();
}

class _StockOperationDialogState extends ConsumerState<_StockOperationDialog> {
  final _quantity = TextEditingController(text: '1');
  final _counted = TextEditingController(text: '0');
  final _unitCost = TextEditingController(text: '0');
  final _warehouse = TextEditingController(text: 'default');
  final _targetWarehouse = TextEditingController();
  final _reason = TextEditingController();
  final _notes = TextEditingController();
  late final String _operationId = _newOperationId();
  String? _productId;
  String _type = 'intake';
  bool _busy = false;

  @override
  void dispose() {
    _quantity.dispose();
    _counted.dispose();
    _unitCost.dispose();
    _warehouse.dispose();
    _targetWarehouse.dispose();
    _reason.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Stock operation'),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _productId,
                    decoration: const InputDecoration(labelText: 'Product'),
                    items: widget.products
                        .where((doc) => doc.data()['active'] != false)
                        .map(
                          (doc) => DropdownMenuItem(
                            value: doc.id,
                            child: Text(
                              '${doc.data()['sku'] ?? doc.id} · ${doc.data()['name'] ?? ''}',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setState(() => _productId = v),
                  ),
                ),
                IconButton(
                  tooltip: 'Scan product barcode',
                  onPressed: _busy ? null : _scanProduct,
                  icon: const Icon(Icons.qr_code_scanner_outlined),
                ),
              ],
            ),
            DropdownButtonFormField<String>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Operation'),
              items: const [
                DropdownMenuItem(value: 'intake', child: Text('Stock intake')),
                DropdownMenuItem(
                  value: 'deduction',
                  child: Text('Stock deduction'),
                ),
                DropdownMenuItem(
                  value: 'adjustment',
                  child: Text('Count adjustment'),
                ),
                DropdownMenuItem(value: 'damage', child: Text('Damaged stock')),
                DropdownMenuItem(value: 'loss', child: Text('Lost stock')),
                DropdownMenuItem(
                  value: 'reserve',
                  child: Text('Reserve stock'),
                ),
                DropdownMenuItem(
                  value: 'release',
                  child: Text('Release reserved stock'),
                ),
                DropdownMenuItem(
                  value: 'transfer',
                  child: Text('Transfer warehouse'),
                ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _type = v);
              },
            ),
            if (_type == 'adjustment')
              _input(_counted, 'Counted stock quantity')
            else
              _input(_quantity, 'Quantity', min: 1),
            if (_type == 'intake')
              _input(_unitCost, 'Unit cost in base currency minor units'),
            if (_type == 'transfer')
              _input(_targetWarehouse, 'Target warehouse ID', text: true),
            _input(_warehouse, 'Warehouse ID (default is main)', text: true),
            _input(_reason, 'Reason', text: true),
            _input(_notes, 'Notes', text: true),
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
        onPressed: _busy ? null : _submit,
        child: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Confirm'),
      ),
    ],
  );

  Widget _input(
    TextEditingController controller,
    String label, {
    bool text = false,
    int min = 0,
  }) => TextField(
    controller: controller,
    keyboardType: text ? TextInputType.text : TextInputType.number,
    decoration: InputDecoration(labelText: label),
  );

  Future<void> _submit() async {
    if (_productId == null || _reason.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a product and enter a reason.')),
      );
      return;
    }
    final quantity = int.tryParse(_quantity.text);
    final counted = int.tryParse(_counted.text);
    final cost = int.tryParse(_unitCost.text);
    if ((_type == 'adjustment' && (counted == null || counted < 0)) ||
        (_type != 'adjustment' && (quantity == null || quantity <= 0)) ||
        (_type == 'intake' && (cost == null || cost < 0)) ||
        (_type == 'transfer' && _targetWarehouse.text.trim().isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Check the quantity, unit cost, and warehouse fields.'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ref.read(inventoryRepositoryProvider).perform({
        'productId': _productId,
        'type': _type,
        'quantity': quantity ?? 1,
        'countedQuantity': counted,
        'unitCostMinor': cost ?? 0,
        'warehouseId': _warehouse.text.trim().isEmpty
            ? 'default'
            : _warehouse.text.trim(),
        'targetWarehouseId': _targetWarehouse.text.trim(),
        'reason': _reason.text.trim(),
        'notes': _notes.text,
        'idempotencyKey': _operationId,
      });
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result['duplicate'] == true
                ? 'This operation was already applied.'
                : 'Stock operation recorded.',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not update stock: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scanProduct() async {
    final code = await showBarcodeScanner(context);
    if (code == null || !mounted) return;
    final match = widget.products.where((doc) {
      final data = doc.data();
      return data['active'] != false &&
          (data['barcode'] == code || data['sku'] == code || doc.id == code);
    }).firstOrNull;
    if (match == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No active product matches that barcode.'),
        ),
      );
      return;
    }
    setState(() => _productId = match.id);
  }
}

String _newOperationId() {
  final random = Random.secure();
  return '${DateTime.now().microsecondsSinceEpoch}-${List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join()}';
}

class _InventoryRow {
  const _InventoryRow({
    required this.id,
    required this.name,
    required this.sku,
    required this.category,
    required this.quantity,
    required this.reserved,
    required this.minimum,
    required this.maximum,
    required this.currency,
    required this.valueMinor,
  });
  final String id, name, sku, category, currency;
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
