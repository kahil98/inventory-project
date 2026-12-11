import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/export_service.dart';
import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../../catalog/presentation/master_data_screen.dart';
import '../data/purchasing_repository.dart';
import '../domain/supplier_aging.dart';

class SupplierStatementsScreen extends ConsumerStatefulWidget {
  const SupplierStatementsScreen({super.key});
  @override
  ConsumerState<SupplierStatementsScreen> createState() =>
      _SupplierStatementsScreenState();
}

class _SupplierStatementsScreenState
    extends ConsumerState<SupplierStatementsScreen> {
  String? _supplierId;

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
              child: Text('You do not have access to supplier statements.'),
            ),
          );
        }
        final suppliers = ref.watch(masterRecordsProvider('suppliers'));
        final orders = ref.watch(purchaseOrdersProvider);
        final payments = ref.watch(supplierPaymentsProvider);
        final refunds = ref.watch(supplierRefundsProvider);
        if (suppliers.isLoading ||
            orders.isLoading ||
            payments.isLoading ||
            refunds.isLoading) {
          return AppShell(
            title: 'Supplier statements',
            role: access,
            selectedRoute: '/supplier-statements',
            child: const Center(child: CircularProgressIndicator()),
          );
        }
        final error =
            suppliers.error ?? orders.error ?? payments.error ?? refunds.error;
        if (error != null) {
          return AppShell(
            title: 'Supplier statements',
            role: access,
            selectedRoute: '/supplier-statements',
            child: Center(
              child: Text('Could not load supplier statement: $error'),
            ),
          );
        }
        final supplierDocs = suppliers.value ?? const [];
        final orderDocs = orders.value ?? const [];
        final paymentDocs = payments.value ?? const [];
        final refundDocs = refunds.value ?? const [];
        if (_supplierId == null && supplierDocs.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _supplierId = supplierDocs.first.id);
          });
        }
        final selected = supplierDocs
            .where((doc) => doc.id == _supplierId)
            .firstOrNull;
        final supplierOrders = orderDocs
            .where((doc) => doc.data()['supplierId'] == _supplierId)
            .toList();
        final orderIds = supplierOrders.map((doc) => doc.id).toSet();
        final supplierPayments = paymentDocs
            .where((doc) => orderIds.contains(doc.data()['purchaseOrderId']))
            .toList();
        final supplierRefunds = refundDocs
            .where((doc) => orderIds.contains(doc.data()['purchaseOrderId']))
            .toList();
        final totals = supplierOrders.fold<(int, int, int)>((0, 0, 0), (
          total,
          doc,
        ) {
          final data = doc.data();
          if (data['status'] == 'Cancelled') return total;
          return (
            total.$1 + _usd(data, _int(data['totalMinor'])),
            total.$2 + _usd(data, _int(data['amountPaidMinor'])),
            total.$3 + _usd(data, _int(data['remainingMinor'])),
          );
        });
        final agingUsd = <String, int>{
          'Not due': 0,
          '1–30 days overdue': 0,
          '31–60 days overdue': 0,
          '61–90 days overdue': 0,
          'Over 90 days overdue': 0,
          'No due date': 0,
        };
        final today = DateTime.now();
        final todayDate = DateTime(today.year, today.month, today.day);
        for (final doc in supplierOrders) {
          final data = doc.data();
          final remaining = _int(data['remainingMinor']);
          if (data['status'] == 'Cancelled' || remaining <= 0) continue;
          final dueDate = _date(data['paymentDueDate']);
          final bucket = dueDate == null
              ? 'No due date'
              : supplierAgingBucket(paymentDueDate: dueDate, asOf: todayDate);
          agingUsd[bucket] = agingUsd[bucket]! + _usd(data, remaining);
        }
        final agingRows = agingUsd.entries
            .map((entry) => <Object?>[entry.key, entry.value / 100])
            .toList();
        final events = <_SupplierLedgerEvent>[];
        for (final doc in supplierOrders) {
          final data = doc.data();
          final status = data['status'] as String? ?? '';
          events.add(
            _SupplierLedgerEvent(
              at: _date(data['orderDate']) ?? _date(data['createdAt']),
              type: status == 'Cancelled'
                  ? 'Purchase order · Cancelled'
                  : 'Purchase order · $status',
              reference: data['number'] ?? doc.id,
              details: data['notes'] ?? '',
              debitUsdMinor: _usd(data, _int(data['totalMinor'])),
              creditUsdMinor: 0,
            ),
          );
        }
        for (final doc in supplierPayments) {
          final data = doc.data();
          events.add(
            _SupplierLedgerEvent(
              at: _date(data['paymentDate']),
              type: 'Payment made',
              reference:
                  data['orderNumber'] ?? data['purchaseOrderId'] ?? doc.id,
              details:
                  '${data['paymentMethod'] ?? ''} ${data['reference'] ?? ''}'
                      .trim(),
              debitUsdMinor: 0,
              creditUsdMinor: _usd(data, _int(data['amountMinor'])),
            ),
          );
        }
        for (final doc in supplierRefunds) {
          final data = doc.data();
          events.add(
            _SupplierLedgerEvent(
              at: _date(data['refundedAt']),
              type: 'Supplier refund received',
              reference:
                  data['orderNumber'] ?? data['purchaseOrderId'] ?? doc.id,
              details:
                  '${data['paymentMethod'] ?? ''} ${data['reference'] ?? ''}'
                      .trim(),
              debitUsdMinor: _usd(data, _int(data['amountMinor'])),
              creditUsdMinor: 0,
            ),
          );
        }
        for (final doc in supplierOrders.where(
          (doc) =>
              doc.data()['status'] == 'Cancelled' &&
              _int(doc.data()['totalMinor']) > 0,
        )) {
          final data = doc.data();
          events.add(
            _SupplierLedgerEvent(
              at: _date(data['updatedAt']),
              type: 'Purchase order cancellation',
              reference: data['number'] ?? doc.id,
              details: 'Order cancelled',
              debitUsdMinor: 0,
              creditUsdMinor: _usd(data, _int(data['totalMinor'])),
            ),
          );
        }
        events.sort(
          (a, b) => (a.at ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(
            b.at ?? DateTime.fromMillisecondsSinceEpoch(0),
          ),
        );
        var runningBalanceUsdMinor = 0;
        final statementRows = <List<Object?>>[];
        for (final event in events) {
          runningBalanceUsdMinor += event.debitUsdMinor - event.creditUsdMinor;
          statementRows.add([
            _dateLabel(event.at),
            event.type,
            event.reference,
            event.details,
            event.debitUsdMinor / 100,
            event.creditUsdMinor / 100,
            runningBalanceUsdMinor / 100,
          ]);
        }
        final supplierCredit = runningBalanceUsdMinor < 0
            ? -runningBalanceUsdMinor
            : 0;
        return AppShell(
          title: 'Supplier statements',
          role: access,
          selectedRoute: '/supplier-statements',
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Supplier account ledger',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 4),
              const Text(
                'Purchase commitments and supplier payments are converted with each order’s saved exchange rate.',
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: selected?.id,
                decoration: const InputDecoration(labelText: 'Supplier'),
                items: supplierDocs
                    .map(
                      (doc) => DropdownMenuItem(
                        value: doc.id,
                        child: Text(doc.data()['name'] as String? ?? doc.id),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _supplierId = value),
              ),
              const SizedBox(height: 12),
              if (selected == null)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Add a supplier before creating a supplier statement.',
                    ),
                  ),
                )
              else ...[
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _SupplierMetric(label: 'Ordered', value: _money(totals.$1)),
                    _SupplierMetric(label: 'Paid', value: _money(totals.$2)),
                    _SupplierMetric(
                      label: 'Outstanding',
                      value: _money(totals.$3),
                    ),
                    _SupplierMetric(
                      label: 'Supplier credit',
                      value: _money(supplierCredit),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Payable aging by supplier due date',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final entry in agingUsd.entries)
                      _SupplierMetric(
                        label: entry.key,
                        value: _money(entry.value),
                      ),
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => ExportService.sharePdf(
                        title:
                            'Supplier aging · ${selected.data()['name'] ?? ''}',
                        subtitle: 'Outstanding balances grouped by saved payment due date · USD',
                        headers: const ['Age bucket', 'Outstanding USD'],
                        rows: agingRows,
                      ),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Aging PDF'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => ExportService.shareExcel(
                        title:
                            'Supplier aging · ${selected.data()['name'] ?? ''}',
                        headers: const ['Age bucket', 'Outstanding USD'],
                        rows: agingRows,
                      ),
                      icon: const Icon(Icons.table_view_outlined),
                      label: const Text('Aging Excel'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => ExportService.sharePdf(
                        title: 'Statement ${selected.data()['name'] ?? ''}',
                        subtitle:
                            'Amounts in USD · Outstanding ${_money(totals.$3)}',
                        headers: const [
                          'Date',
                          'Type',
                          'Reference',
                          'Details',
                          'Debit USD',
                          'Credit USD',
                          'Balance USD',
                        ],
                        rows: statementRows,
                      ),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('PDF statement'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => ExportService.shareExcel(
                        title: 'Statement ${selected.data()['name'] ?? ''}',
                        subtitle:
                            'Amounts in USD · Generated ${DateTime.now().toLocal()}',
                        headers: const [
                          'Date',
                          'Type',
                          'Reference',
                          'Details',
                          'Debit USD',
                          'Credit USD',
                          'Balance USD',
                        ],
                        rows: statementRows,
                      ),
                      icon: const Icon(Icons.table_view_outlined),
                      label: const Text('Excel statement'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (statementRows.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No purchase orders or payments are linked to this supplier yet.',
                      ),
                    ),
                  )
                else
                  Card(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Date')),
                          DataColumn(label: Text('Type')),
                          DataColumn(label: Text('Reference')),
                          DataColumn(label: Text('Details')),
                          DataColumn(label: Text('Ordered USD'), numeric: true),
                          DataColumn(label: Text('Paid USD'), numeric: true),
                          DataColumn(label: Text('Balance USD'), numeric: true),
                        ],
                        rows: statementRows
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
                if (supplierPayments.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Supplier payment receipts',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  ...supplierPayments.map((payment) {
                    final data = payment.data();
                    final amount = _int(data['amountMinor']);
                    final currency = data['currency'] as String? ?? 'USD';
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.receipt_outlined),
                        title: Text(
                          '${data['orderNumber'] ?? 'Purchase order'} · $currency ${(amount / 100).toStringAsFixed(2)}',
                        ),
                        subtitle: Text(
                          '${data['paymentMethod'] ?? ''} · ${_dateLabel(_date(data['paymentDate']))} · ${data['reference'] ?? ''}',
                        ),
                        trailing: IconButton(
                          tooltip: 'Export payment voucher PDF',
                          onPressed: () async {
                            try {
                              await ExportService.sharePaymentReceipt(
                                receiptNumber: payment.id,
                                title: 'Supplier payment voucher',
                                partyLabel: 'Paid to',
                                partyName:
                                    selected.data()['name'] as String? ?? '',
                                relatedDocument:
                                    data['orderNumber'] as String? ??
                                    data['purchaseOrderId'] as String? ??
                                    '',
                                currency: currency,
                                amountMinor: amount,
                                paymentMethod:
                                    data['paymentMethod'] as String? ?? '',
                                reference: data['reference'] as String? ?? '',
                                paymentDate: _date(data['paymentDate']),
                              );
                            } catch (error) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Could not export voucher: $error',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SupplierLedgerEvent {
  const _SupplierLedgerEvent({
    required this.at,
    required this.type,
    required this.reference,
    required this.details,
    required this.debitUsdMinor,
    required this.creditUsdMinor,
  });

  final DateTime? at;
  final String type;
  final Object reference;
  final Object details;
  final int debitUsdMinor;
  final int creditUsdMinor;
}

class _SupplierMetric extends StatelessWidget {
  const _SupplierMetric({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 220,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            const SizedBox(height: 4),
            Text(value, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
      ),
    ),
  );
}

int _int(Object? value) => (value as num?)?.toInt() ?? 0;
int _usd(Map<String, dynamic> data, int amount) {
  final rate = _int(data['exchangeRateMicros']);
  if (rate <= 0) return amount;
  return ((BigInt.from(amount) * BigInt.from(rate) + BigInt.from(500000)) ~/
          BigInt.from(1000000))
      .toInt();
}

DateTime? _date(Object? value) => switch (value) {
  Timestamp timestamp => timestamp.toDate(),
  DateTime date => date,
  _ => null,
};
String _dateLabel(DateTime? value) => value == null
    ? ''
    : '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
String _money(int minor) => 'USD ${(minor / 100).toStringAsFixed(2)}';
