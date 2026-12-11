import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/export_service.dart';
import '../../../core/utils/money_amount.dart';
import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../../catalog/presentation/master_data_screen.dart';
import '../data/sales_repository.dart';

class CustomerStatementsScreen extends ConsumerStatefulWidget {
  const CustomerStatementsScreen({super.key});
  @override
  ConsumerState<CustomerStatementsScreen> createState() =>
      _CustomerStatementsScreenState();
}

class _CustomerStatementsScreenState
    extends ConsumerState<CustomerStatementsScreen> {
  String? _customerId;

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(body: Center(child: Text('$error'))),
      data: (access) {
        if (access == null || access == AppRole.warehouse) {
          return const Scaffold(
            body: Center(
              child: Text('You do not have access to customer statements.'),
            ),
          );
        }
        final customers = ref.watch(masterRecordsProvider('customers'));
        final invoices = ref.watch(salesInvoicesProvider);
        final payments = ref.watch(customerPaymentsProvider);
        final refunds = access == AppRole.sales
            ? null
            : ref.watch(customerRefundsProvider);
        if (customers.isLoading ||
            invoices.isLoading ||
            payments.isLoading ||
            (refunds?.isLoading ?? false)) {
          return AppShell(
            title: 'Customer statements',
            role: access,
            selectedRoute: '/statements',
            child: const Center(child: CircularProgressIndicator()),
          );
        }
        final error =
            customers.error ??
            invoices.error ??
            payments.error ??
            refunds?.error;
        if (error != null) {
          return AppShell(
            title: 'Customer statements',
            role: access,
            selectedRoute: '/statements',
            child: Center(child: Text('Could not load statements: $error')),
          );
        }
        final customerDocs = customers.value ?? const [];
        final invoiceDocs = invoices.value ?? const [];
        final paymentDocs = payments.value ?? const [];
        final refundDocs = refunds?.value ?? const [];
        if (_customerId == null && customerDocs.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _customerId = customerDocs.first.id);
          });
        }
        final selected = customerDocs
            .where((doc) => doc.id == _customerId)
            .firstOrNull;
        final customerInvoices = invoiceDocs
            .where((doc) => doc.data()['customerId'] == _customerId)
            .toList();
        final invoiceIds = customerInvoices.map((doc) => doc.id).toSet();
        final customerPayments = paymentDocs
            .where((doc) => invoiceIds.contains(doc.data()['invoiceId']))
            .toList();
        final customerRefunds = refundDocs
            .where((doc) => doc.data()['customerId'] == _customerId)
            .toList();
        final currency = selected?.data()['currency'] as String? ?? 'USD';
        final invoiced = customerInvoices.fold<int>(0, (total, doc) {
          final data = doc.data();
          return data['status'] == 'Cancelled' || data['stockConfirmed'] != true
              ? total
              : total + _int(data['totalMinor']);
        });
        final paid = customerPayments.fold<int>(
          0,
          (total, doc) => total + _int(doc.data()['amountMinor']),
        );
        final outstanding = _int(selected?.data()['accountsReceivableMinor']);
        final credit = _int(selected?.data()['creditBalanceMinor']);
        final events = <_LedgerEvent>[];
        for (final doc in customerInvoices) {
          final data = doc.data();
          if (data['stockConfirmed'] != true) continue;
          final invoiceDate =
              _date(data['invoiceDate']) ?? _date(data['createdAt']);
          events.add(
            _LedgerEvent(
              at: invoiceDate,
              type: 'Invoice · ${data['status'] ?? ''}',
              reference: data['number'] ?? doc.id,
              details: data['notes'] ?? '',
              debitMinor: _int(data['totalMinor']),
              creditMinor: 0,
            ),
          );
          if (data['status'] == 'Cancelled') {
            events.add(
              _LedgerEvent(
                at: _date(data['cancelledAt']),
                type: 'Invoice reversal',
                reference: data['number'] ?? doc.id,
                details: data['cancellationReason'] ?? '',
                debitMinor: 0,
                creditMinor: _int(data['totalMinor']),
              ),
            );
          }
        }
        for (final doc in customerPayments) {
          final data = doc.data();
          events.add(
            _LedgerEvent(
              at: _date(data['paymentDate']),
              type: 'Payment received',
              reference: data['invoiceNumber'] ?? data['invoiceId'] ?? doc.id,
              details:
                  '${data['paymentMethod'] ?? ''} ${data['reference'] ?? ''}'
                      .trim(),
              debitMinor: 0,
              creditMinor: _int(data['amountMinor']),
            ),
          );
        }
        for (final doc in customerRefunds) {
          final data = doc.data();
          events.add(
            _LedgerEvent(
              at: _date(data['refundedAt']),
              type: 'Credit refunded',
              reference: doc.id,
              details:
                  '${data['paymentMethod'] ?? ''} ${data['reference'] ?? ''}'
                      .trim(),
              debitMinor: _int(data['amountMinor']),
              creditMinor: 0,
            ),
          );
        }
        events.sort(
          (a, b) => (a.at ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(
            b.at ?? DateTime.fromMillisecondsSinceEpoch(0),
          ),
        );
        final statementRows = <List<Object?>>[];
        var runningBalance = 0;
        for (final event in events) {
          runningBalance += event.debitMinor - event.creditMinor;
          statementRows.add([
            _dateLabel(event.at),
            event.type,
            event.reference,
            event.details,
            event.debitMinor / 100,
            event.creditMinor / 100,
            runningBalance / 100,
          ]);
        }
        return AppShell(
          title: 'Customer statements',
          role: access,
          selectedRoute: '/statements',
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Customer account ledger',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 4),
              const Text(
                'Review invoice balances and payments, then export the selected customer’s statement.',
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: selected?.id,
                decoration: const InputDecoration(labelText: 'Customer'),
                items: customerDocs
                    .map(
                      (doc) => DropdownMenuItem(
                        value: doc.id,
                        child: Text(doc.data()['name'] as String? ?? doc.id),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _customerId = value),
              ),
              const SizedBox(height: 12),
              if (selected == null)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Add a customer before creating a customer statement.',
                    ),
                  ),
                )
              else ...[
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _StatementMetric(
                      label: 'Invoiced',
                      value: _money(currency, invoiced),
                    ),
                    _StatementMetric(
                      label: 'Payments received',
                      value: _money(currency, paid),
                    ),
                    _StatementMetric(
                      label: 'Outstanding',
                      value: _money(currency, outstanding),
                    ),
                    _StatementMetric(
                      label: 'Customer credit',
                      value: _money(currency, credit),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    if (credit > 0 &&
                        {
                          AppRole.administrator,
                          AppRole.manager,
                          AppRole.accountant,
                        }.contains(access))
                      FilledButton.icon(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => _CustomerRefundDialog(
                            customerId: selected.id,
                            customerName:
                                selected.data()['name'] as String? ?? '',
                            currency: currency,
                            availableCredit: credit,
                          ),
                        ),
                        icon: const Icon(Icons.currency_exchange_outlined),
                        label: const Text('Refund customer credit'),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => ExportService.sharePdf(
                        title: 'Statement ${selected.data()['name'] ?? ''}',
                        subtitle:
                            'Currency $currency · Outstanding ${_money(currency, outstanding)} · Credit ${_money(currency, credit)}',
                        headers: const [
                          'Date',
                          'Type',
                          'Reference',
                          'Details',
                          'Debit',
                          'Credit',
                          'Balance',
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
                            'Currency $currency · Generated ${DateTime.now().toLocal()}',
                        headers: const [
                          'Date',
                          'Type',
                          'Reference',
                          'Details',
                          'Debit',
                          'Credit',
                          'Balance',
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
                        'No account activity is linked to this customer yet.',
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
                          DataColumn(label: Text('Debit'), numeric: true),
                          DataColumn(label: Text('Credit'), numeric: true),
                          DataColumn(
                            label: Text('Invoice balance'),
                            numeric: true,
                          ),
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
                if (customerPayments.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Payment receipts',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  ...customerPayments.map((payment) {
                    final data = payment.data();
                    final amount = _int(data['amountMinor']);
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.receipt_outlined),
                        title: Text(
                          '${data['invoiceNumber'] ?? 'Invoice'} · ${_money(currency, amount)}',
                        ),
                        subtitle: Text(
                          '${data['paymentMethod'] ?? ''} · ${_dateLabel(_date(data['paymentDate']))} · ${data['reference'] ?? ''}',
                        ),
                        trailing: IconButton(
                          tooltip: 'Export payment receipt PDF',
                          onPressed: () async {
                            try {
                              await ExportService.sharePaymentReceipt(
                                receiptNumber: payment.id,
                                title: 'Customer payment receipt',
                                partyLabel: 'Received from',
                                partyName:
                                    selected.data()['name'] as String? ?? '',
                                relatedDocument:
                                    data['invoiceNumber'] as String? ??
                                    data['invoiceId'] as String? ??
                                    '',
                                currency:
                                    data['currency'] as String? ?? currency,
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
                                      'Could not export receipt: $error',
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

class _LedgerEvent {
  const _LedgerEvent({
    required this.at,
    required this.type,
    required this.reference,
    required this.details,
    required this.debitMinor,
    required this.creditMinor,
  });

  final DateTime? at;
  final String type;
  final Object reference;
  final Object details;
  final int debitMinor;
  final int creditMinor;
}

class _CustomerRefundDialog extends ConsumerStatefulWidget {
  const _CustomerRefundDialog({
    required this.customerId,
    required this.customerName,
    required this.currency,
    required this.availableCredit,
  });

  final String customerId;
  final String customerName;
  final String currency;
  final int availableCredit;

  @override
  ConsumerState<_CustomerRefundDialog> createState() =>
      _CustomerRefundDialogState();
}

class _CustomerRefundDialogState extends ConsumerState<_CustomerRefundDialog> {
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  late final _key = _newRefundKey();
  String _method = 'Cash';
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Refund ${widget.customerName}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Available customer credit: ${_money(widget.currency, widget.availableCredit)}',
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Amount (${widget.currency})'),
        ),
        DropdownButtonFormField<String>(
          initialValue: _method,
          decoration: const InputDecoration(labelText: 'Payment method'),
          items: const ['Cash', 'Bank Transfer', 'Credit Card', 'Other']
              .map(
                (value) => DropdownMenuItem(value: value, child: Text(value)),
              )
              .toList(),
          onChanged: (value) {
            if (value != null) setState(() => _method = value);
          },
        ),
        TextField(
          controller: _reference,
          decoration: const InputDecoration(labelText: 'Reference'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(_busy ? 'Saving…' : 'Record refund'),
      ),
    ],
  );

  Future<void> _save() async {
    final amountMinor = parseMinorUnits(_amount.text);
    if (amountMinor == null || amountMinor <= 0) {
      _message('Enter a positive refund amount.');
      return;
    }
    if (amountMinor > widget.availableCredit) {
      _message('Refund cannot exceed the available customer credit.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(salesRepositoryProvider).refundCustomer({
        'customerId': widget.customerId,
        'currency': widget.currency,
        'amountMinor': amountMinor,
        'paymentMethod': _method,
        'reference': _reference.text.trim(),
        'idempotencyKey': _key,
      });
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger.showSnackBar(
          const SnackBar(content: Text('Refund recorded.')),
        );
      }
    } catch (error) {
      _message('Could not record refund: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

String _newRefundKey() {
  final random = Random.secure();
  return '${DateTime.now().microsecondsSinceEpoch}-${List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join()}';
}

class _StatementMetric extends StatelessWidget {
  const _StatementMetric({required this.label, required this.value});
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
DateTime? _date(Object? value) => switch (value) {
  Timestamp timestamp => timestamp.toDate(),
  DateTime date => date,
  _ => null,
};
String _dateLabel(DateTime? value) => value == null
    ? ''
    : '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
String _money(String currency, int minor) =>
    '$currency ${(minor / 100).toStringAsFixed(2)}';
