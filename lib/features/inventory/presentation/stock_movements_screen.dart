import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/export_service.dart';
import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../../catalog/presentation/master_data_screen.dart';
import '../data/inventory_repository.dart';

class StockMovementsScreen extends ConsumerStatefulWidget {
  const StockMovementsScreen({super.key});

  @override
  ConsumerState<StockMovementsScreen> createState() =>
      _StockMovementsScreenState();
}

class _StockMovementsScreenState extends ConsumerState<StockMovementsScreen> {
  final _search = TextEditingController();
  String _range = '90';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(body: Center(child: Text('$error'))),
      data: (access) {
        if (access == null || access == AppRole.sales) {
          return const Scaffold(
            body: Center(
              child: Text('You do not have access to stock movements.'),
            ),
          );
        }
        final movements = ref.watch(stockMovementsProvider);
        final products = ref.watch(masterRecordsProvider('products'));
        return AppShell(
          title: 'Stock movements',
          role: access,
          selectedRoute: '/movements',
          child: movements.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) =>
                Center(child: Text('Could not load movements: $error')),
            data: (movementDocs) => products.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) =>
                  Center(child: Text('Could not load products: $error')),
              data: (productDocs) =>
                  _buildLedger(context, movementDocs, productDocs),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLedger(
    BuildContext context,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> movementDocs,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> productDocs,
  ) {
    final products = {
      for (final doc in productDocs)
        doc.id: (
          name: doc.data()['name'] as String? ?? doc.id,
          sku: doc.data()['sku'] as String? ?? doc.id,
        ),
    };
    final cutoff = _range == 'all'
        ? null
        : DateTime.now().subtract(Duration(days: int.parse(_range)));
    final rows = movementDocs.where((doc) {
      final data = doc.data();
      final created = (data['createdAt'] as Timestamp?)?.toDate();
      if (cutoff != null && (created == null || created.isBefore(cutoff))) {
        return false;
      }
      final product = products[data['productId']];
      final query = _search.text.trim().toLowerCase();
      if (query.isEmpty) return true;
      return [
        product?.name ?? data['productId'] ?? '',
        product?.sku ?? '',
        data['type'] ?? '',
        data['reason'] ?? '',
        data['notes'] ?? '',
        data['warehouseId'] ?? '',
      ].any((value) => '$value'.toLowerCase().contains(query));
    }).toList();
    final exportRows = rows.map((doc) {
      final data = doc.data();
      final product = products[data['productId']];
      return <Object?>[
        _date((data['createdAt'] as Timestamp?)?.toDate()),
        product?.name ?? data['productId'] ?? '',
        product?.sku ?? '',
        data['type'] ?? '',
        data['previousQuantity'] ?? 0,
        data['quantityChanged'] ?? 0,
        data['newQuantity'] ?? 0,
        data['warehouseId'] ?? '',
        _reference(data),
        data['reason'] ?? data['notes'] ?? '',
      ];
    }).toList();
    const headers = [
      'Date',
      'Product',
      'SKU',
      'Movement',
      'Previous',
      'Change',
      'New quantity',
      'Warehouse',
      'Reference',
      'Reason',
    ];
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          'Stock movement history',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 4),
        const Text(
          'Every stock operation, receipt, transfer, sale, and reversal is recorded here.',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 340,
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Search product, SKU, type, warehouse, or reason',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            SizedBox(
              width: 170,
              child: DropdownButtonFormField<String>(
                initialValue: _range,
                decoration: const InputDecoration(labelText: 'Date range'),
                items: const [
                  DropdownMenuItem(value: '30', child: Text('Last 30 days')),
                  DropdownMenuItem(value: '90', child: Text('Last 90 days')),
                  DropdownMenuItem(value: '365', child: Text('Last year')),
                  DropdownMenuItem(value: 'all', child: Text('Loaded history')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _range = value);
                },
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => ExportService.sharePdf(
                title: 'Stock movement history',
                subtitle: '${rows.length} entries · ${_rangeLabel(_range)}',
                headers: headers,
                rows: exportRows,
              ),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('PDF'),
            ),
            OutlinedButton.icon(
              onPressed: () => ExportService.shareExcel(
                title: 'Stock movement history',
                subtitle: '${rows.length} entries · ${_rangeLabel(_range)}',
                headers: headers,
                rows: exportRows,
              ),
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Excel'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('No stock movements match these filters.'),
            ),
          )
        else
          Card(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('Date')),
                  DataColumn(label: Text('Product')),
                  DataColumn(label: Text('SKU')),
                  DataColumn(label: Text('Movement')),
                  DataColumn(label: Text('Previous'), numeric: true),
                  DataColumn(label: Text('Change'), numeric: true),
                  DataColumn(label: Text('New quantity'), numeric: true),
                  DataColumn(label: Text('Warehouse')),
                  DataColumn(label: Text('Reference')),
                  DataColumn(label: Text('Reason')),
                ],
                rows: rows.map((doc) {
                  final data = doc.data();
                  final product = products[data['productId']];
                  final values = [
                    _date((data['createdAt'] as Timestamp?)?.toDate()),
                    product?.name ?? data['productId'] ?? '',
                    product?.sku ?? '',
                    data['type'] ?? '',
                    data['previousQuantity'] ?? 0,
                    data['quantityChanged'] ?? 0,
                    data['newQuantity'] ?? 0,
                    data['warehouseId'] ?? '',
                    _reference(data),
                    data['reason'] ?? data['notes'] ?? '',
                  ];
                  return DataRow(
                    cells: values
                        .map((value) => DataCell(Text('$value')))
                        .toList(),
                  );
                }).toList(),
              ),
            ),
          ),
        if (movementDocs.length == 500)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
              'Showing the latest 500 movements. Large histories require paginated server queries.',
            ),
          ),
      ],
    );
  }
}

String _reference(Map<String, dynamic> data) =>
    data['invoiceId'] ??
    data['purchaseOrderId'] ??
    data['receiptId'] ??
    data['shipmentId'] ??
    data['operationId'] ??
    '';

String _date(DateTime? value) => value == null
    ? '—'
    : '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

String _rangeLabel(String range) => switch (range) {
  '30' => 'Last 30 days',
  '90' => 'Last 90 days',
  '365' => 'Last year',
  _ => 'Loaded history',
};
