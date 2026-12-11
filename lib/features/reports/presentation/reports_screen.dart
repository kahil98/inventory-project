import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/export_service.dart';
import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../../expenses/data/expenses_repository.dart';
import '../../inventory/presentation/inventory_screen.dart';
import '../../purchasing/data/purchasing_repository.dart';
import '../../sales/data/sales_repository.dart';
import '../../settings/data/settings_repository.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});
  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  int _days = 30;

  @override
  Widget build(BuildContext context) {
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
              AppRole.accountant,
            }.contains(access)) {
          return const Scaffold(
            body: Center(
              child: Text(
                'Financial reports are limited to managers and accountants.',
              ),
            ),
          );
        }
        return AppShell(
          title: 'Reports & analytics',
          role: access,
          selectedRoute: '/reports',
          child: _content(context),
        );
      },
    );
  }

  Widget _content(BuildContext context) {
    final products = ref.watch(inventoryProductsProvider);
    final balances = ref.watch(inventoryBalancesProvider);
    final purchases = ref.watch(purchaseOrdersProvider);
    final invoices = ref.watch(salesInvoicesProvider);
    final customerPayments = ref.watch(customerPaymentsProvider);
    final supplierPayments = ref.watch(supplierPaymentsProvider);
    final expenses = ref.watch(expensesProvider);
    final globalThreshold =
        (ref
                    .watch(businessSettingsProvider)
                    .asData
                    ?.value
                    .data()?['lowStockThreshold']
                as num?)
            ?.toInt() ??
        0;
    if (products.isLoading ||
        balances.isLoading ||
        purchases.isLoading ||
        invoices.isLoading ||
        customerPayments.isLoading ||
        supplierPayments.isLoading ||
        expenses.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error =
        products.error ??
        balances.error ??
        purchases.error ??
        invoices.error ??
        customerPayments.error ??
        supplierPayments.error ??
        expenses.error;
    if (error != null) {
      return Center(child: Text('Could not load reports: $error'));
    }
    final productDocs = products.value ?? const [];
    final balanceDocs = balances.value ?? const [];
    final purchaseDocs = purchases.value ?? const [];
    final invoiceDocs = invoices.value ?? const [];
    final customerPaymentDocs = customerPayments.value ?? const [];
    final supplierPaymentDocs = supplierPayments.value ?? const [];
    final expenseDocs = expenses.value ?? const [];
    final from = _days == 0
        ? null
        : DateTime.now().subtract(Duration(days: _days));
    final filteredPurchases = purchaseDocs
        .where(
          (doc) => _within(
            _dateOf(doc.data(), 'orderDate') ??
                _dateOf(doc.data(), 'createdAt'),
            from,
          ),
        )
        .toList();
    final purchaseHistoryRows = <List<Object?>>[];
    for (final document in filteredPurchases) {
      final order = document.data();
      for (final rawLine in order['items'] as List<dynamic>? ?? const []) {
        if (rawLine is! Map) continue;
        purchaseHistoryRows.add([
          order['orderDate'] is Timestamp
              ? (order['orderDate'] as Timestamp).toDate()
              : _dateOf(order, 'createdAt') ?? '',
          order['number'] ?? document.id,
          order['supplierName'] ?? '',
          rawLine['sku'] ?? '',
          rawLine['productName'] ?? '',
          rawLine['quantity'] ?? 0,
          order['currency'] ?? 'USD',
          _int(rawLine['unitPriceMinor']) / 100,
          _int(rawLine['discountMinor']) / 100,
          _int(rawLine['taxMinor']) / 100,
          _int(rawLine['totalMinor']) / 100,
          order['status'] ?? '',
        ]);
      }
    }
    final filteredInvoices = invoiceDocs
        .where(
          (doc) => _within(
            _dateOf(doc.data(), 'invoiceDate') ??
                _dateOf(doc.data(), 'createdAt'),
            from,
          ),
        )
        .toList();
    final filteredExpenses = expenseDocs
        .where((doc) => _within(_dateOf(doc.data(), 'expenseDate'), from))
        .toList();
    final filteredCustomerPayments = customerPaymentDocs
        .where((doc) => _within(_dateOf(doc.data(), 'paymentDate'), from))
        .toList();
    final filteredSupplierPayments = supplierPaymentDocs
        .where((doc) => _within(_dateOf(doc.data(), 'paymentDate'), from))
        .toList();
    final customerPaymentRows = filteredCustomerPayments.map((doc) {
      final data = doc.data();
      return <Object?>[
        doc.id,
        _dateOf(data, 'paymentDate') ?? '',
        data['customerName'] ?? '',
        data['invoiceNumber'] ?? '',
        data['currency'] ?? 'USD',
        _int(data['amountMinor']) / 100,
        data['paymentMethod'] ?? '',
        data['reference'] ?? '',
      ];
    }).toList();
    final supplierPaymentRows = filteredSupplierPayments.map((doc) {
      final data = doc.data();
      return <Object?>[
        doc.id,
        _dateOf(data, 'paymentDate') ?? '',
        data['supplierName'] ?? '',
        data['orderNumber'] ?? '',
        data['currency'] ?? 'USD',
        _int(data['amountMinor']) / 100,
        data['paymentMethod'] ?? '',
        data['reference'] ?? '',
      ];
    }).toList();
    final activeProducts = productDocs
        .where((doc) => doc.data()['active'] != false)
        .toList();
    final stockByProduct = <String, ({int onHand, int reserved, int value})>{};
    for (final doc in balanceDocs) {
      final data = doc.data();
      final id = data['productId'];
      if (id is! String) continue;
      final previous = stockByProduct[id] ?? (onHand: 0, reserved: 0, value: 0);
      stockByProduct[id] = (
        onHand: previous.onHand + _int(data['onHand']),
        reserved: previous.reserved + _int(data['reserved']),
        value: previous.value + _int(data['inventoryValueMinor']),
      );
    }
    final lowStock = activeProducts.where((product) {
      final stock = stockByProduct[product.id]?.onHand ?? 0;
      final productMinimum = _int(product.data()['minimumStock']);
      final minimum = productMinimum > 0 ? productMinimum : globalThreshold;
      return stock > 0 && stock <= minimum;
    }).length;
    final outOfStock = activeProducts
        .where((product) => (stockByProduct[product.id]?.onHand ?? 0) <= 0)
        .length;
    final inventoryValue = stockByProduct.values.fold<int>(
      0,
      (total, value) => total + value.value,
    );
    final sales = filteredInvoices
        .where(
          (doc) =>
              doc.data()['stockConfirmed'] == true &&
              doc.data()['status'] != 'Cancelled',
        )
        .toList();
    final revenueUsd = sales.fold<int>(
      0,
      (total, doc) =>
          total + _convertToUsd(doc.data(), _int(doc.data()['totalMinor'])),
    );
    final grossProfit = sales.fold<int>(
      0,
      (total, doc) => total + _int(doc.data()['grossProfitMinor']),
    );
    final purchaseOrders = filteredPurchases
        .where((doc) => !{'Draft', 'Cancelled'}.contains(doc.data()['status']))
        .toList();
    final purchaseValueUsd = purchaseOrders.fold<int>(
      0,
      (total, doc) =>
          total + _convertToUsd(doc.data(), _int(doc.data()['totalMinor'])),
    );
    final operatingExpenses = filteredExpenses
        .where((doc) => doc.data()['alreadyIncludedInLandedCost'] != true)
        .fold<int>(
          0,
          (total, doc) => total + _int(doc.data()['amountUsdMinor']),
        );
    final receivableUsd = filteredInvoices
        .where(
          (doc) =>
              doc.data()['stockConfirmed'] == true &&
              doc.data()['status'] != 'Cancelled',
        )
        .fold<int>(
          0,
          (total, doc) =>
              total +
              _convertToUsd(doc.data(), _int(doc.data()['remainingMinor'])),
        );
    final payableUsd = filteredPurchases
        .where((doc) => !{'Draft', 'Cancelled'}.contains(doc.data()['status']))
        .fold<int>(
          0,
          (total, doc) =>
              total +
              _convertToUsd(doc.data(), _int(doc.data()['remainingMinor'])),
        );
    final receivedUsd = customerPaymentDocs
        .where((doc) => _within(_dateOf(doc.data(), 'paymentDate'), from))
        .fold<int>(
          0,
          (total, doc) =>
              total +
              _convertToUsd(doc.data(), _int(doc.data()['amountMinor'])),
        );
    final paidUsd = supplierPaymentDocs
        .where((doc) => _within(_dateOf(doc.data(), 'paymentDate'), from))
        .fold<int>(
          0,
          (total, doc) =>
              total +
              _convertToUsd(doc.data(), _int(doc.data()['amountMinor'])),
        );
    final includedCosts = filteredExpenses
        .where((doc) => doc.data()['alreadyIncludedInLandedCost'] == true)
        .fold<int>(
          0,
          (total, doc) => total + _int(doc.data()['amountUsdMinor']),
        );
    final netEstimate = grossProfit - operatingExpenses;
    final salesByCustomer = <String, int>{};
    for (final doc in sales) {
      final data = doc.data();
      final name = data['customerName'] as String? ?? 'Walk-in customer';
      salesByCustomer.update(
        name,
        (value) => value + _convertToUsd(data, _int(data['totalMinor'])),
        ifAbsent: () => _convertToUsd(data, _int(data['totalMinor'])),
      );
    }
    final purchasesBySupplier = <String, int>{};
    for (final doc in purchaseOrders) {
      final data = doc.data();
      final name = data['supplierName'] as String? ?? 'Supplier';
      purchasesBySupplier.update(
        name,
        (value) => value + _convertToUsd(data, _int(data['totalMinor'])),
        ifAbsent: () => _convertToUsd(data, _int(data['totalMinor'])),
      );
    }
    final expensesByCategory = <String, int>{};
    for (final doc in filteredExpenses) {
      final data = doc.data();
      final name = data['category'] as String? ?? 'Other';
      expensesByCategory.update(
        name,
        (value) => value + _int(data['amountUsdMinor']),
        ifAbsent: () => _int(data['amountUsdMinor']),
      );
    }
    final stockValueByCategory = <String, int>{};
    for (final product in activeProducts) {
      final data = product.data();
      final name = data['category'] as String? ?? 'Uncategorized';
      stockValueByCategory.update(
        name,
        (value) => value + (stockByProduct[product.id]?.value ?? 0),
        ifAbsent: () => stockByProduct[product.id]?.value ?? 0,
      );
    }
    final bestSellers = <String, ({int quantity, int revenue})>{};
    for (final doc in sales) {
      final data = doc.data();
      final rawLines = data['items'];
      if (rawLines is! List) continue;
      for (final item in rawLines.whereType<Map>()) {
        final name = '${item['sku'] ?? item['productName'] ?? 'Product'}';
        final old = bestSellers[name] ?? (quantity: 0, revenue: 0);
        bestSellers[name] = (
          quantity: old.quantity + _int(item['quantity']),
          revenue: old.revenue + _convertToUsd(data, _int(item['totalMinor'])),
        );
      }
    }
    final inventoryRows =
        activeProducts.map((product) {
          final data = product.data();
          final stock =
              stockByProduct[product.id] ?? (onHand: 0, reserved: 0, value: 0);
          final available = stock.onHand - stock.reserved;
          return <Object?>[
            data['sku'] ?? product.id,
            data['name'] ?? '',
            data['category'] ?? '',
            stock.onHand,
            stock.reserved,
            available,
            _int(data['minimumStock']),
            stock.value / 100,
          ];
        }).toList()..sort(
          (a, b) => (a[1] as String).toLowerCase().compareTo(
            (b[1] as String).toLowerCase(),
          ),
        );

    return ListView(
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
                  'Business performance',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Live totals from confirmed business records. Values below are converted to USD using each transaction’s saved rate.',
                ),
              ],
            ),
            DropdownButton<int>(
              value: _days,
              items: const [
                DropdownMenuItem(value: 30, child: Text('Last 30 days')),
                DropdownMenuItem(value: 90, child: Text('Last 90 days')),
                DropdownMenuItem(value: 365, child: Text('Last 12 months')),
                DropdownMenuItem(value: 0, child: Text('All time')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _days = value);
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _MetricCard(
              label: 'Sales revenue',
              value: _usd(revenueUsd),
              icon: Icons.trending_up,
            ),
            _MetricCard(
              label: 'Gross profit',
              value: _usd(grossProfit),
              icon: Icons.insights_outlined,
            ),
            _MetricCard(
              label: 'Operating expenses',
              value: _usd(operatingExpenses),
              icon: Icons.receipt_long_outlined,
            ),
            _MetricCard(
              label: 'Net profit estimate',
              value: _usd(netEstimate),
              icon: Icons.account_balance_outlined,
            ),
            _MetricCard(
              label: 'Purchases',
              value: _usd(purchaseValueUsd),
              icon: Icons.shopping_bag_outlined,
            ),
            _MetricCard(
              label: 'Inventory value',
              value: _usd(inventoryValue),
              icon: Icons.warehouse_outlined,
            ),
            _MetricCard(
              label: 'Low stock',
              value: '$lowStock',
              icon: Icons.warning_amber_outlined,
            ),
            _MetricCard(
              label: 'Out of stock',
              value: '$outOfStock',
              icon: Icons.remove_shopping_cart_outlined,
            ),
            _MetricCard(
              label: 'Customer receivables',
              value: _usd(receivableUsd),
              icon: Icons.call_received_outlined,
            ),
            _MetricCard(
              label: 'Supplier payables',
              value: _usd(payableUsd),
              icon: Icons.call_made_outlined,
            ),
            _MetricCard(
              label: 'Payments received',
              value: _usd(receivedUsd),
              icon: Icons.payments_outlined,
            ),
            _MetricCard(
              label: 'Supplier payments',
              value: _usd(paidUsd),
              icon: Icons.price_check_outlined,
            ),
          ],
        ),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Monthly performance',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                _MonthlyBars(
                  label: 'Sales',
                  documents: invoiceDocs,
                  dateField: 'invoiceDate',
                  valueField: 'totalMinor',
                  confirmedOnly: true,
                ),
                _MonthlyBars(
                  label: 'Purchases',
                  documents: purchaseDocs,
                  dateField: 'orderDate',
                  valueField: 'totalMinor',
                  excludeDrafts: true,
                ),
                _MonthlyBars(
                  label: 'Profit',
                  documents: invoiceDocs,
                  dateField: 'invoiceDate',
                  valueField: 'grossProfitMinor',
                  confirmedOnly: true,
                  valueIsUsd: true,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _BreakdownCard(
              title: 'Sales by customer',
              entries: salesByCustomer.entries
                  .map((entry) => (entry.key, entry.value))
                  .toList(),
            ),
            _BreakdownCard(
              title: 'Purchases by supplier',
              entries: purchasesBySupplier.entries
                  .map((entry) => (entry.key, entry.value))
                  .toList(),
            ),
            _BreakdownCard(
              title: 'Expenses by category',
              entries: expensesByCategory.entries
                  .map((entry) => (entry.key, entry.value))
                  .toList(),
            ),
            _BreakdownCard(
              title: 'Inventory value by category',
              entries: stockValueByCategory.entries
                  .map((entry) => (entry.key, entry.value))
                  .toList(),
            ),
            _BreakdownCard(
              title: 'Best-selling products',
              entries: bestSellers.entries
                  .map(
                    (entry) => (
                      '${entry.key} · ${entry.value.quantity} units',
                      entry.value.revenue,
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Current inventory',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => ExportService.sharePdf(
                    title: 'Inventory Report',
                    subtitle:
                        'Stock valuation ${_usd(inventoryValue)} · ${DateTime.now().toLocal().toString().substring(0, 10)}',
                    headers: const [
                      'SKU',
                      'Product',
                      'Category',
                      'On hand',
                      'Reserved',
                      'Available',
                      'Minimum',
                      'Value USD',
                    ],
                    rows: inventoryRows,
                  ),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('PDF'),
                ),
                OutlinedButton.icon(
                  onPressed: () => ExportService.shareExcel(
                    title: 'Inventory Report',
                    subtitle: 'Generated ${DateTime.now().toLocal()}',
                    headers: const [
                      'SKU',
                      'Product',
                      'Category',
                      'On hand',
                      'Reserved',
                      'Available',
                      'Minimum',
                      'Value USD',
                    ],
                    rows: inventoryRows,
                  ),
                  icon: const Icon(Icons.table_view_outlined),
                  label: const Text('Excel'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        Card(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const [
                DataColumn(label: Text('SKU')),
                DataColumn(label: Text('Product')),
                DataColumn(label: Text('Category')),
                DataColumn(label: Text('On hand'), numeric: true),
                DataColumn(label: Text('Reserved'), numeric: true),
                DataColumn(label: Text('Available'), numeric: true),
                DataColumn(label: Text('Minimum'), numeric: true),
                DataColumn(label: Text('Value USD'), numeric: true),
              ],
              rows: inventoryRows
                  .take(250)
                  .map(
                    (row) => DataRow(
                      cells: row
                          .map(
                            (value) => DataCell(
                              Text(
                                value is double
                                    ? value.toStringAsFixed(2)
                                    : '$value',
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  )
                  .toList(),
            ),
          ),
        ),
        if (inventoryRows.length > 250)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Showing 250 of ${inventoryRows.length} products. Exports include all active products.',
            ),
          ),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => ExportService.sharePdf(
                title: 'Financial Summary',
                subtitle:
                    '${_periodLabel(_days)} · Generated ${DateTime.now().toLocal().toString().substring(0, 10)}',
                headers: const ['Metric', 'USD'],
                rows: [
                  ['Sales revenue', revenueUsd / 100],
                  ['Gross profit', grossProfit / 100],
                  ['Operating expenses', operatingExpenses / 100],
                  ['Landed costs already included', includedCosts / 100],
                  ['Net profit estimate', netEstimate / 100],
                  ['Purchases', purchaseValueUsd / 100],
                  ['Inventory value', inventoryValue / 100],
                ],
              ),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Financial PDF'),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () => ExportService.shareExcel(
                title: 'Financial Summary',
                subtitle:
                    '${_periodLabel(_days)} · Generated ${DateTime.now().toLocal()}',
                headers: const ['Metric', 'USD'],
                rows: [
                  ['Sales revenue', revenueUsd / 100],
                  ['Gross profit', grossProfit / 100],
                  ['Operating expenses', operatingExpenses / 100],
                  ['Landed costs already included', includedCosts / 100],
                  ['Net profit estimate', netEstimate / 100],
                  ['Purchases', purchaseValueUsd / 100],
                  ['Inventory value', inventoryValue / 100],
                ],
              ),
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Financial Excel'),
            ),
            OutlinedButton.icon(
              onPressed: () => ExportService.sharePdf(
                title: 'Customer Payment History',
                subtitle: _periodLabel(_days),
                headers: const [
                  'Payment ID',
                  'Date',
                  'Customer',
                  'Invoice',
                  'Currency',
                  'Amount',
                  'Method',
                  'Reference',
                ],
                rows: customerPaymentRows,
              ),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Received payments PDF'),
            ),
            OutlinedButton.icon(
              onPressed: () => ExportService.shareExcel(
                title: 'Customer Payment History',
                subtitle: _periodLabel(_days),
                headers: const [
                  'Payment ID',
                  'Date',
                  'Customer',
                  'Invoice',
                  'Currency',
                  'Amount',
                  'Method',
                  'Reference',
                ],
                rows: customerPaymentRows,
              ),
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Received payments Excel'),
            ),
            OutlinedButton.icon(
              onPressed: () => ExportService.sharePdf(
                title: 'Supplier Payment History',
                subtitle: _periodLabel(_days),
                headers: const [
                  'Payment ID',
                  'Date',
                  'Supplier',
                  'Purchase order',
                  'Currency',
                  'Amount',
                  'Method',
                  'Reference',
                ],
                rows: supplierPaymentRows,
              ),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Supplier payments PDF'),
            ),
            OutlinedButton.icon(
              onPressed: () => ExportService.shareExcel(
                title: 'Supplier Payment History',
                subtitle: _periodLabel(_days),
                headers: const [
                  'Payment ID',
                  'Date',
                  'Supplier',
                  'Purchase order',
                  'Currency',
                  'Amount',
                  'Method',
                  'Reference',
                ],
                rows: supplierPaymentRows,
              ),
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Supplier payments Excel'),
            ),
            OutlinedButton.icon(
              onPressed: () => ExportService.sharePdf(
                title: 'Product Purchase History',
                subtitle: _periodLabel(_days),
                headers: const [
                  'Date',
                  'Purchase order',
                  'Supplier',
                  'SKU',
                  'Product',
                  'Qty',
                  'Currency',
                  'Unit price',
                  'Discount',
                  'Tax',
                  'Line total',
                  'Status',
                ],
                rows: purchaseHistoryRows,
              ),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Product purchases PDF'),
            ),
            OutlinedButton.icon(
              onPressed: () => ExportService.shareExcel(
                title: 'Product Purchase History',
                subtitle: _periodLabel(_days),
                headers: const [
                  'Date',
                  'Purchase order',
                  'Supplier',
                  'SKU',
                  'Product',
                  'Qty',
                  'Currency',
                  'Unit price',
                  'Discount',
                  'Tax',
                  'Line total',
                  'Status',
                ],
                rows: purchaseHistoryRows,
              ),
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Product purchases Excel'),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
  });
  final String label;
  final String value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 230,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 10),
            Text(label),
            const SizedBox(height: 4),
            Text(value, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
      ),
    ),
  );
}

class _MonthlyBars extends StatelessWidget {
  const _MonthlyBars({
    required this.label,
    required this.documents,
    required this.dateField,
    required this.valueField,
    this.confirmedOnly = false,
    this.excludeDrafts = false,
    this.valueIsUsd = false,
  });
  final String label;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> documents;
  final String dateField;
  final String valueField;
  final bool confirmedOnly;
  final bool excludeDrafts;
  final bool valueIsUsd;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final months = List.generate(
      6,
      (index) => DateTime(now.year, now.month - 5 + index),
    );
    final totals = <DateTime, int>{for (final month in months) month: 0};
    for (final doc in documents) {
      final data = doc.data();
      final date = _dateOf(data, dateField) ?? _dateOf(data, 'createdAt');
      if (date == null ||
          (confirmedOnly && data['stockConfirmed'] != true) ||
          data['status'] == 'Cancelled' ||
          (excludeDrafts && data['status'] == 'Draft')) {
        continue;
      }
      final month = DateTime(date.year, date.month);
      if (totals.containsKey(month)) {
        final amount = _int(data[valueField]);
        totals[month] =
            totals[month]! +
            (valueIsUsd ? amount : _convertToUsd(data, amount));
      }
    }
    final maxTotal = totals.values.fold<int>(
      0,
      (largest, value) => value > largest ? value : largest,
    );
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
        for (final month in months)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 76,
                  child: Text(
                    '${_monthName(month.month)} ${month.year.toString().substring(2)}',
                  ),
                ),
                Expanded(
                  child: LinearProgressIndicator(
                    value: maxTotal == 0 ? 0 : totals[month]! / maxTotal,
                    minHeight: 12,
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(width: 100, child: Text(_usd(totals[month]!))),
              ],
            ),
          ),
      ],
    );
  }
}

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({required this.title, required this.entries});
  final String title;
  final List<(String, int)> entries;

  @override
  Widget build(BuildContext context) {
    final sorted = entries..sort((a, b) => b.$2.compareTo(a.$2));
    final visible = sorted.take(6).toList();
    final largest = visible.fold<int>(
      0,
      (best, entry) => entry.$2 > best ? entry.$2 : best,
    );
    return SizedBox(
      width: 390,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              if (visible.isEmpty)
                const Text('No records in this period.')
              else
                for (final entry in visible)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        SizedBox(
                          width: 110,
                          child: LinearProgressIndicator(
                            value: largest == 0 ? 0 : entry.$2 / largest,
                            minHeight: 8,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(_usd(entry.$2)),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

int _int(Object? value) => (value as num?)?.toInt() ?? 0;
DateTime? _dateOf(Map<String, dynamic> data, String key) => switch (data[key]) {
  Timestamp value => value.toDate(),
  DateTime value => value,
  _ => null,
};
bool _within(DateTime? date, DateTime? from) =>
    date != null && (from == null || !date.isBefore(from));
int _convertToUsd(Map<String, dynamic> data, int amount) {
  final rate = _int(data['exchangeRateMicros']);
  if (rate <= 0) return amount;
  return ((BigInt.from(amount) * BigInt.from(rate) + BigInt.from(500000)) ~/
          BigInt.from(1000000))
      .toInt();
}

String _usd(int minor) => 'USD ${(minor / 100).toStringAsFixed(2)}';
String _periodLabel(int days) => days == 0 ? 'All time' : 'Last $days days';
String _monthName(int month) => const [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
][month - 1];
