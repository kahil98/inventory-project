import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/export_service.dart';
import '../../../core/utils/money_amount.dart';
import '../../../core/widgets/app_shell.dart';
import '../../../core/widgets/barcode_scanner_dialog.dart';
import '../../../core/widgets/cloud_document_attachment_actions.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../../catalog/presentation/master_data_screen.dart';
import '../../settings/data/settings_repository.dart';
import '../data/sales_repository.dart';

class SalesInvoicesScreen extends ConsumerWidget {
  const SalesInvoicesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(body: Center(child: Text('$e'))),
      data: (access) {
        if (access == null || access == AppRole.warehouse) {
          return const Scaffold(
            body: Center(child: Text('You do not have access to sales.')),
          );
        }
        return AppShell(
          title: 'Sales',
          role: access,
          selectedRoute: '/sales',
          child: _InvoiceList(role: access),
        );
      },
    );
  }
}

Future<void> showSalesInvoiceForm(BuildContext context, AppRole role) =>
    showDialog<void>(
      context: context,
      builder: (_) => _InvoiceForm(role: role),
    );

class _InvoiceList extends ConsumerWidget {
  const _InvoiceList({required this.role});
  final AppRole role;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invoices = ref.watch(salesInvoicesProvider);
    final canCreate = {
      AppRole.administrator,
      AppRole.manager,
      AppRole.sales,
    }.contains(role);
    return invoices.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Could not load invoices: $e')),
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
                    'Sales',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const Text(
                    'Record what you sell. Confirm a sale to deduct its stock.',
                  ),
                ],
              ),
              if (canCreate)
                FilledButton.icon(
                  onPressed: () => showSalesInvoiceForm(context, role),
                  icon: const Icon(Icons.add),
                  label: const Text('Record sale'),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (docs.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No invoices yet.'),
              ),
            )
          else
            ...docs.map((doc) => _InvoiceCard(doc: doc, role: role)),
        ],
      ),
    );
  }
}

class _InvoiceCard extends ConsumerWidget {
  const _InvoiceCard({required this.doc, required this.role});
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final AppRole role;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invoice = doc.data();
    final status = invoice['status'] as String? ?? 'Draft';
    final currency = invoice['currency'] as String? ?? 'USD';
    final total = (invoice['totalMinor'] as num?)?.toInt() ?? 0;
    final remaining = (invoice['remainingMinor'] as num?)?.toInt() ?? total;
    final lines = invoice['items'] as List<dynamic>? ?? const [];
    final canManage = {AppRole.administrator, AppRole.manager}.contains(role);
    final canConfirm = {
      AppRole.administrator,
      AppRole.manager,
      AppRole.sales,
    }.contains(role);
    final canPay = canConfirm || role == AppRole.accountant;
    final payments =
        ref.watch(customerPaymentsProvider).asData?.value ?? const [];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            ListTile(
              leading: const CircleAvatar(
                child: Icon(Icons.receipt_long_outlined),
              ),
              title: Text(
                '${invoice['number'] ?? 'Invoice'} · ${invoice['customerName'] ?? ''}',
              ),
              subtitle: Text(
                '$status · ${lines.length} lines · Paid $currency ${(((invoice['amountPaidMinor'] as num?)?.toInt() ?? 0) / 100).toStringAsFixed(2)}',
              ),
              trailing: Text(
                '$currency ${(total / 100).toStringAsFixed(2)}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (remaining > 0 && invoice['stockConfirmed'] == true)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 72),
                  child: Text(
                    'Outstanding: $currency ${(remaining / 100).toStringAsFixed(2)}',
                  ),
                ),
              ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                CloudDocumentAttachmentActions(
                  documentId: doc.id,
                  documentIdField: 'invoiceId',
                  storageFolder: 'invoice_documents',
                  saveCallable: 'saveSalesInvoiceAttachment',
                  attachmentPath: invoice['attachmentPath'] as String? ?? '',
                  attachmentName: invoice['attachmentName'] as String? ?? '',
                  canUpload: canConfirm,
                ),
                for (final payment in payments.where((payment) {
                  final paymentData = payment.data();
                  return paymentData['invoiceId'] == doc.id &&
                      (paymentData['attachmentPath'] as String? ?? '')
                          .isNotEmpty;
                }))
                  CloudDocumentAttachmentActions(
                    documentId: payment.id,
                    documentIdField: 'paymentId',
                    storageFolder: 'customer_payment_documents',
                    saveCallable: 'saveCustomerPaymentAttachment',
                    attachmentPath:
                        payment.data()['attachmentPath'] as String? ?? '',
                    attachmentName:
                        payment.data()['attachmentName'] as String? ?? '',
                    canUpload: canPay,
                  ),
                if (status == 'Draft' && canConfirm)
                  FilledButton(
                    onPressed: () => _run(context, () async {
                      final result = await ref
                          .read(salesRepositoryProvider)
                          .confirmInvoice(doc.id);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              result['duplicate'] == true
                                  ? 'Invoice was already confirmed.'
                                  : 'Invoice confirmed and stock deducted.',
                            ),
                          ),
                        );
                      }
                    }),
                    child: const Text('Confirm invoice'),
                  ),
                if (invoice['stockConfirmed'] == true &&
                    remaining > 0 &&
                    canPay)
                  OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => _CustomerPaymentDialog(
                        invoiceId: doc.id,
                        currency: currency,
                        remaining: remaining,
                      ),
                    ),
                    icon: const Icon(Icons.payments_outlined),
                    label: const Text('Record payment'),
                  ),
                if (canConfirm)
                  OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) =>
                          _InvoiceForm(role: role, initial: invoice),
                    ),
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Duplicate'),
                  ),
                IconButton(
                  tooltip: 'Export invoice PDF',
                  onPressed: () => _run(
                    context,
                    () => ExportService.shareBusinessDocumentPdf(
                      title: 'Sales invoice',
                      documentNumber: invoice['number'] as String? ?? doc.id,
                      partyLabel: 'Customer',
                      partyName:
                          invoice['customerName'] as String? ??
                          'Walk-in customer',
                      currency: currency,
                      documentDate: _documentDate(invoice['invoiceDate']),
                      status: status,
                      items: _documentItems(lines),
                      summary: [
                        MapEntry('Subtotal', _minor(invoice, 'subtotalMinor')),
                        MapEntry('Discount', _minor(invoice, 'discountMinor')),
                        MapEntry('Tax', _minor(invoice, 'taxMinor')),
                        MapEntry(
                          'Additional charges',
                          _minor(invoice, 'additionalChargesMinor'),
                        ),
                        MapEntry('Total', total),
                        MapEntry('Paid', _minor(invoice, 'amountPaidMinor')),
                        MapEntry('Balance due', remaining),
                      ],
                      notes: invoice['notes'] as String?,
                      terms:
                          invoice['terms'] as String? ??
                          invoice['paymentTerms'] as String?,
                    ),
                  ),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                ),
                IconButton(
                  tooltip: 'Export invoice Excel',
                  onPressed: () => _run(context, () {
                    final summary = [
                      MapEntry('Subtotal', _minor(invoice, 'subtotalMinor')),
                      MapEntry('Discount', _minor(invoice, 'discountMinor')),
                      MapEntry('Tax', _minor(invoice, 'taxMinor')),
                      MapEntry(
                        'Additional charges',
                        _minor(invoice, 'additionalChargesMinor'),
                      ),
                      MapEntry('Total', total),
                      MapEntry('Paid', _minor(invoice, 'amountPaidMinor')),
                      MapEntry('Balance due', remaining),
                    ];
                    return ExportService.shareExcel(
                      title: 'Invoice ${invoice['number'] ?? doc.id}',
                      headers: const [
                        'Product',
                        'Quantity',
                        'Unit price',
                        'Discount',
                        'Tax',
                        'Line total',
                      ],
                      rows: [
                        ..._documentItems(lines).map(
                          (line) => [
                            line['productName'] ?? '',
                            line['quantity'] ?? 0,
                            _minorValue(line, 'unitPriceMinor'),
                            _minorValue(line, 'discountMinor'),
                            _minorValue(line, 'taxMinor'),
                            _minorValue(line, 'totalMinor'),
                          ],
                        ),
                        for (final entry in summary)
                          [entry.key, '', '', '', '', entry.value / 100],
                      ],
                      subtitle:
                          '${invoice['customerName'] ?? 'Walk-in customer'} · $status · $currency · ${_documentDate(invoice['invoiceDate']) ?? ''}',
                    );
                  }),
                  icon: const Icon(Icons.table_view_outlined),
                ),
                if (status != 'Cancelled' && canManage)
                  PopupMenuButton<String>(
                    onSelected: (action) {
                      if (action == 'cancel') _cancel(context, ref, doc.id);
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'cancel',
                        child: Text('Cancel invoice'),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _InvoiceForm extends ConsumerStatefulWidget {
  const _InvoiceForm({required this.role, this.initial});
  final AppRole role;
  final Map<String, dynamic>? initial;
  @override
  ConsumerState<_InvoiceForm> createState() => _InvoiceFormState();
}

class _InvoiceFormState extends ConsumerState<_InvoiceForm> {
  final _form = GlobalKey<FormState>();
  final _rate = TextEditingController(text: '1');
  final _charges = TextEditingController(text: '0');
  final _notes = TextEditingController();
  final _terms = TextEditingController();
  final _paymentTerms = TextEditingController();
  final _warehouse = TextEditingController(text: 'default');
  final List<_InvoiceLineInput> _lines = [_InvoiceLineInput()];
  String? _customerId;
  String _currency = 'USD';
  final Map<String, String> _exchangeRatesByCurrency = {'USD': '1'};
  DateTime? _dueDate;
  int _defaultTaxRateBps = 0;
  bool _busy = false;
  bool _currencyTouched = false;
  bool _rateTouched = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _customerId = initial['customerId'] as String?;
      _currency = initial['currency'] as String? ?? 'USD';
      _currencyTouched = true;
      final rate = (initial['exchangeRateMicros'] as num?)?.toDouble();
      if (rate != null && rate > 0) {
        _rate.text = microsText(rate.round());
        _rateTouched = true;
      }
      _charges.text = minorUnitsText(initial['additionalChargesMinor']);
      _notes.text = initial['notes'] as String? ?? '';
      _terms.text = initial['terms'] as String? ?? '';
      _paymentTerms.text = initial['paymentTerms'] as String? ?? '';
      _warehouse.text = initial['warehouseId'] as String? ?? 'default';
      _dueDate = _documentDate(initial['dueDate']);
      _lines.single.dispose();
      _lines.clear();
      for (final item in _documentItems(
        initial['items'] as List<dynamic>? ?? const [],
      )) {
        final line = _InvoiceLineInput();
        line.productId = item['productId'] as String? ?? item['sku'] as String?;
        line.quantity.text = '${item['quantity'] ?? 1}';
        line.price.text = item['unitPriceMinor'] == null
            ? ''
            : minorUnitsText(item['unitPriceMinor']);
        line.discount.text = minorUnitsText(item['discountMinor']);
        line.tax.text = minorUnitsText(item['taxMinor']);
        _lines.add(line);
      }
      if (_lines.isEmpty) _lines.add(_InvoiceLineInput());
    }
    _loadBusinessDefaults();
  }

  Future<void> _loadBusinessDefaults() async {
    try {
      final values = await ref.read(settingsRepositoryProvider).load();
      if (!mounted) return;
      final currency = values['defaultCurrency'];
      final configuredRates = values['exchangeRatesMicros'];
      if (values['defaultTaxRateBps'] is num) {
        _defaultTaxRateBps = (values['defaultTaxRateBps'] as num).toInt();
      }
      if (configuredRates is Map) {
        for (final entry in configuredRates.entries) {
          if (entry.key is String && entry.value is num) {
            _exchangeRatesByCurrency[entry.key as String] = microsText(
              entry.value,
            );
          }
        }
      }
      if (!_currencyTouched &&
          currency is String &&
          ['USD', 'CNY', 'EUR', 'LBP'].contains(currency)) {
        setState(() => _currency = currency);
      }
      if (!_rateTouched) {
        _rate.text = _exchangeRatesByCurrency[_currency] ?? '1';
        _rateTouched = true;
      }
      if (_paymentTerms.text.isEmpty &&
          values['defaultPaymentTerms'] is String) {
        _paymentTerms.text = values['defaultPaymentTerms'] as String;
      }
    } catch (_) {
      // Use the form's defaults when no business profile has been configured.
    }
  }

  @override
  void dispose() {
    _rate.dispose();
    _charges.dispose();
    _notes.dispose();
    _terms.dispose();
    _paymentTerms.dispose();
    _warehouse.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  Future<void> _save(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> customers,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> products,
  ) async {
    if (!_form.currentState!.validate()) return;
    final activeProducts = products
        .where((doc) => doc.data()['active'] != false)
        .toList();
    final productsById = {
      for (final product in activeProducts) product.id: product,
    };
    final lines = <Map<String, dynamic>>[];
    for (final line in _lines) {
      final product = productsById[line.productId];
      if (product == null) {
        _message('Choose an active product for every sale line.');
        return;
      }
      if ((product.data()['sellingCurrency'] as String? ?? 'USD') !=
          _currency) {
        _message(
          '${product.data()['name']} is priced in ${product.data()['sellingCurrency'] ?? 'USD'}. Choose that invoice currency.',
        );
        return;
      }
      final values = <String, dynamic>{
        'productId': product.id,
        'quantity': int.parse(line.quantity.text),
        'discountMinor': parseMinorUnits(line.discount.text) ?? 0,
        'taxMinor': line.tax.text.trim().isEmpty
            ? null
            : parseMinorUnits(line.tax.text),
      };
      if ({AppRole.administrator, AppRole.manager}.contains(widget.role) &&
          line.price.text.trim().isNotEmpty) {
        values['unitPriceMinor'] = parseMinorUnits(line.price.text)!;
      }
      lines.add(values);
    }
    setState(() => _busy = true);
    try {
      final result = await ref.read(salesRepositoryProvider).createInvoice({
        'customerId': _customerId,
        'warehouseId': _warehouse.text.trim().isEmpty
            ? 'default'
            : _warehouse.text.trim(),
        'currency': _currency,
        'exchangeRateMicros': (double.parse(_rate.text) * 1000000).round(),
        'items': lines,
        'additionalChargesMinor': parseMinorUnits(_charges.text) ?? 0,
        'notes': _notes.text,
        'terms': _terms.text,
        'paymentTerms': _paymentTerms.text,
        'dueDate': _dueDate?.toIso8601String(),
      });
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Created draft ${result['number']}.')),
      );
    } catch (e) {
      _message('Could not create invoice: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _pickDueDate() async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _dueDate ?? today,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 20),
    );
    if (selected != null && mounted) setState(() => _dueDate = selected);
  }

  @override
  Widget build(BuildContext context) {
    final customersAsync = ref.watch(masterRecordsProvider('customers'));
    final productsAsync = ref.watch(masterRecordsProvider('products'));
    return customersAsync.when(
      loading: () => const AlertDialog(
        content: SizedBox(
          height: 100,
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (e, _) =>
          AlertDialog(content: Text('Could not load customers: $e')),
      data: (customerDocs) => productsAsync.when(
        loading: () => const AlertDialog(
          content: SizedBox(
            height: 100,
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
        error: (e, _) =>
            AlertDialog(content: Text('Could not load products: $e')),
        data: (productDocs) {
          final customers = customerDocs
              .where((doc) => doc.data()['active'] != false)
              .toList();
          final products = productDocs
              .where((doc) => doc.data()['active'] != false)
              .toList();
          final activeProducts = products;
          if (_customerId != null &&
              !customers.any((doc) => doc.id == _customerId)) {
            _customerId = null;
          }
          return AlertDialog(
            title: Text(
              widget.initial == null
                  ? 'Record a sale'
                  : 'Duplicate invoice draft',
            ),
            content: SizedBox(
              width: 680,
              child: Form(
                key: _form,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DropdownButtonFormField<String?>(
                        initialValue: _customerId,
                        decoration: const InputDecoration(
                          labelText: 'Customer (optional for walk-in)',
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Walk-in customer'),
                          ),
                          ...customers.map(
                            (doc) => DropdownMenuItem<String?>(
                              value: doc.id,
                              child: Text(
                                doc.data()['name'] as String? ?? doc.id,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (value) => _customerId = value,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _currency,
                              decoration: const InputDecoration(
                                labelText: 'Currency',
                              ),
                              items: ['USD', 'CNY', 'EUR', 'LBP']
                                  .map(
                                    (c) => DropdownMenuItem(
                                      value: c,
                                      child: Text(c),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  _exchangeRatesByCurrency[_currency] =
                                      _rate.text;
                                  setState(() {
                                    _currency = v;
                                    _currencyTouched = true;
                                    _rate.text =
                                        _exchangeRatesByCurrency[v] ?? '1';
                                    _rateTouched = true;
                                  });
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _rateField(
                              _rate,
                              onChanged: (value) {
                                _exchangeRatesByCurrency[_currency] = value;
                                _rateTouched = true;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (_defaultTaxRateBps > 0)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Default tax ${(_defaultTaxRateBps / 100).toStringAsFixed(2)}%; leave a line tax blank to apply it.',
                          ),
                        ),
                      for (final line in _lines)
                        Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: DropdownButtonFormField<String>(
                                    initialValue:
                                        activeProducts.any(
                                          (product) =>
                                              product.id == line.productId,
                                        )
                                        ? line.productId
                                        : null,
                                    decoration: const InputDecoration(
                                      labelText: 'Product',
                                    ),
                                    items: activeProducts
                                        .map(
                                          (product) => DropdownMenuItem(
                                            value: product.id,
                                            child: Text(
                                              product.data()['name']
                                                      as String? ??
                                                  'Unnamed product',
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        )
                                        .toList(),
                                    validator: (value) => value == null
                                        ? 'Choose a product.'
                                        : null,
                                    onChanged: (value) =>
                                        setState(() => line.productId = value),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Find product by barcode',
                                  onPressed: () async {
                                    final code = await showBarcodeScanner(
                                      context,
                                    );
                                    if (code == null || !mounted) return;
                                    final product = activeProducts
                                        .where(
                                          (product) =>
                                              (product.data()['barcode']
                                                          as String? ??
                                                      '')
                                                  .trim()
                                                  .toUpperCase() ==
                                              code.trim().toUpperCase(),
                                        )
                                        .firstOrNull;
                                    if (product == null) {
                                      _message(
                                        'No product matches that barcode.',
                                      );
                                      return;
                                    }
                                    setState(() => line.productId = product.id);
                                  },
                                  icon: const Icon(Icons.qr_code_scanner),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _intField(
                                    line.quantity,
                                    'Quantity',
                                    min: 1,
                                  ),
                                ),
                                if ({
                                  AppRole.administrator,
                                  AppRole.manager,
                                }.contains(widget.role)) ...[
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: MoneyAmountField(
                                      controller: line.price,
                                      label: 'Price override ($_currency)',
                                    ),
                                  ),
                                ],
                                IconButton(
                                  onPressed: _lines.length == 1
                                      ? null
                                      : () => setState(() {
                                          _lines.remove(line);
                                          line.dispose();
                                        }),
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: MoneyAmountField(
                                    controller: line.discount,
                                    label: 'Discount ($_currency)',
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: MoneyAmountField(
                                    controller: line.tax,
                                    label: 'Tax ($_currency)',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () =>
                              setState(() => _lines.add(_InvoiceLineInput())),
                          icon: const Icon(Icons.add),
                          label: const Text('Add item'),
                        ),
                      ),
                      MoneyAmountField(
                        controller: _charges,
                        label: 'Additional charges ($_currency)',
                      ),
                      TextField(
                        controller: _notes,
                        decoration: const InputDecoration(labelText: 'Notes'),
                      ),
                      TextField(
                        controller: _terms,
                        decoration: const InputDecoration(labelText: 'Terms'),
                      ),
                      TextField(
                        controller: _paymentTerms,
                        decoration: const InputDecoration(
                          labelText: 'Payment terms',
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton.icon(
                              onPressed: _pickDueDate,
                              icon: const Icon(Icons.event_outlined),
                              label: Text(
                                _dueDate == null
                                    ? 'Set invoice due date'
                                    : 'Due ${_formatDate(_dueDate!)}',
                              ),
                            ),
                            if (_dueDate != null)
                              IconButton(
                                tooltip: 'Clear due date',
                                onPressed: () =>
                                    setState(() => _dueDate = null),
                                icon: const Icon(Icons.close),
                              ),
                          ],
                        ),
                      ),
                      TextField(
                        controller: _warehouse,
                        decoration: const InputDecoration(
                          labelText: 'Warehouse ID',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: _busy || products.isEmpty
                    ? null
                    : () => _save(customers, products),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save sale draft'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InvoiceLineInput {
  String? productId;
  final quantity = TextEditingController(text: '1');
  final price = TextEditingController();
  final discount = TextEditingController(text: '0.00');
  final tax = TextEditingController();
  void dispose() {
    quantity.dispose();
    price.dispose();
    discount.dispose();
    tax.dispose();
  }
}

Widget _intField(
  TextEditingController controller,
  String label, {
  int min = 0,
}) => TextFormField(
  controller: controller,
  keyboardType: TextInputType.number,
  decoration: InputDecoration(labelText: label),
  validator: (value) {
    if (value == null || value.trim().isEmpty) return null;
    final number = int.tryParse(value);
    return number == null || number < min
        ? 'Enter a whole number ≥ $min.'
        : null;
  },
);

Widget _rateField(
  TextEditingController controller, {
  required ValueChanged<String> onChanged,
}) => TextFormField(
  controller: controller,
  keyboardType: const TextInputType.numberWithOptions(decimal: true),
  decoration: const InputDecoration(labelText: 'FX rate to USD'),
  onChanged: onChanged,
  validator: (value) {
    final number = double.tryParse(value ?? '');
    return number == null || !number.isFinite || number <= 0 || number > 1000
        ? 'Enter a rate greater than 0 and no more than 1000.'
        : null;
  },
);

class _CustomerPaymentDialog extends ConsumerStatefulWidget {
  const _CustomerPaymentDialog({
    required this.invoiceId,
    required this.currency,
    required this.remaining,
  });
  final String invoiceId, currency;
  final int remaining;
  @override
  ConsumerState<_CustomerPaymentDialog> createState() =>
      _CustomerPaymentDialogState();
}

class _CustomerPaymentDialogState
    extends ConsumerState<_CustomerPaymentDialog> {
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  late final String _key = _newPaymentKey();
  PendingCloudAttachment? _attachment;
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
    title: const Text('Record customer payment'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Outstanding ${widget.currency} ${(widget.remaining / 100).toStringAsFixed(2)}',
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Amount (${widget.currency})'),
        ),
        DropdownButtonFormField<String>(
          initialValue: _method,
          decoration: const InputDecoration(labelText: 'Method'),
          items: [
            'Cash',
            'Bank Transfer',
            'Credit Card',
            'Online Payment',
            'Other',
          ].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
          onChanged: (v) {
            if (v != null) setState(() => _method = v);
          },
        ),
        TextField(
          controller: _reference,
          decoration: const InputDecoration(labelText: 'Reference'),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: _busy ? null : _pickAttachment,
                icon: const Icon(Icons.attach_file_outlined),
                label: Text(
                  _attachment == null ? 'Add proof' : 'Replace proof',
                ),
              ),
              if (_attachment != null) ...[
                Text(_attachment!.name),
                IconButton(
                  tooltip: 'Remove proof',
                  onPressed: _busy ? null : _removeAttachment,
                  icon: const Icon(Icons.close),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : _cancel,
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: const Text('Record payment'),
      ),
    ],
  );
  Future<void> _save() async {
    final amount = parseMinorUnits(_amount.text);
    if (amount == null || amount <= 0 || amount > widget.remaining) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a positive amount within the balance.'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(salesRepositoryProvider).recordPayment({
        'invoiceId': widget.invoiceId,
        'amountMinor': amount,
        'paymentMethod': _method,
        'reference': _reference.text,
        'idempotencyKey': _key,
        'attachmentPath': _attachment?.path ?? '',
        'attachmentName': _attachment?.name ?? '',
      });
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not record payment: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAttachment() async {
    try {
      final picked = await pickCloudAttachmentForRecord(
        storageFolder: 'customer_payment_documents',
        recordId: _key,
      );
      if (picked == null) return;
      final old = _attachment;
      setState(() => _attachment = picked);
      if (old != null) await deleteCloudAttachment(old.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not add proof: $error')));
      }
    }
  }

  Future<void> _removeAttachment() async {
    final old = _attachment;
    setState(() => _attachment = null);
    if (old != null) {
      try {
        await deleteCloudAttachment(old.path);
      } catch (_) {}
    }
  }

  Future<void> _cancel() async {
    final old = _attachment;
    if (old != null) {
      try {
        await deleteCloudAttachment(old.path);
      } catch (_) {}
    }
    if (mounted) Navigator.pop(context);
  }
}

Future<void> _cancel(
  BuildContext context,
  WidgetRef ref,
  String invoiceId,
) async {
  final reason = TextEditingController();
  final approved = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('Cancel invoice and reverse stock?'),
      content: TextField(
        controller: reason,
        decoration: const InputDecoration(labelText: 'Reason'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep invoice'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Cancel invoice'),
        ),
      ],
    ),
  );
  if (approved != true || reason.text.trim().isEmpty) {
    reason.dispose();
    return;
  }
  try {
    final result = await ref
        .read(salesRepositoryProvider)
        .cancelInvoice(invoiceId, reason.text.trim());
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result['stockReversed'] == true
                ? 'Invoice cancelled and stock restored.'
                : 'Draft invoice cancelled.',
          ),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not cancel invoice: $e')));
    }
  } finally {
    reason.dispose();
  }
}

Future<void> _run(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Operation failed: $e')));
    }
  }
}

String _newPaymentKey() {
  final random = Random.secure();
  return '${DateTime.now().microsecondsSinceEpoch}-${List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join()}';
}

List<Map<String, dynamic>> _documentItems(List<dynamic> items) => items
    .whereType<Map>()
    .map((item) => Map<String, dynamic>.from(item))
    .toList();

int _minor(Map<String, dynamic> values, String key) =>
    (values[key] as num?)?.toInt() ?? 0;

int _minorValue(Map<String, dynamic> values, String key) =>
    (values[key] as num?)?.toInt() ?? 0;

DateTime? _documentDate(Object? value) => switch (value) {
  Timestamp stamp => stamp.toDate(),
  DateTime date => date,
  _ => null,
};

String _formatDate(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
