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
import '../data/purchasing_repository.dart';

class PurchaseOrdersScreen extends ConsumerWidget {
  const PurchaseOrdersScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(body: Center(child: Text('$e'))),
      data: (access) {
        if (access == null || {AppRole.sales}.contains(access)) {
          return const Scaffold(
            body: Center(child: Text('You do not have access to purchasing.')),
          );
        }
        return AppShell(
          title: 'Purchases',
          role: access,
          selectedRoute: '/purchases',
          child: _PurchaseOrderList(role: access),
        );
      },
    );
  }
}

Future<void> showPurchaseOrderForm(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _PurchaseOrderForm(),
);

class _PurchaseOrderList extends ConsumerWidget {
  const _PurchaseOrderList({required this.role});
  final AppRole role;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(purchaseOrdersProvider);
    return orders.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) =>
          Center(child: Text('Could not load purchase orders: $e')),
      data: (items) => ListView(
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
                    'Purchases',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const Text(
                    'Record what you buy. Stock increases when the goods are received.',
                  ),
                ],
              ),
              if ({AppRole.administrator, AppRole.manager}.contains(role))
                FilledButton.icon(
                  onPressed: () => showPurchaseOrderForm(context),
                  icon: const Icon(Icons.add),
                  label: const Text('Record purchase'),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (items.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No purchase orders yet.'),
              ),
            )
          else
            ...items.map((order) => _OrderCard(order: order, role: role)),
        ],
      ),
    );
  }
}

class _OrderCard extends ConsumerWidget {
  const _OrderCard({required this.order, required this.role});
  final QueryDocumentSnapshot<Map<String, dynamic>> order;
  final AppRole role;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = order.data();
    final currency = data['currency'] as String? ?? 'USD';
    final total = (data['totalMinor'] as num?)?.toInt() ?? 0;
    final remaining = (data['remainingMinor'] as num?)?.toInt() ?? total;
    final lines = (data['items'] as List<dynamic>? ?? const []).length;
    final status = data['status'] as String? ?? 'Draft';
    final paymentStatus = data['paymentStatus'] as String? ?? 'Unpaid';
    final canManage = {AppRole.administrator, AppRole.manager}.contains(role);
    final canPay = canManage || role == AppRole.accountant;
    final payments = canPay
        ? (ref.watch(supplierPaymentsProvider).asData?.value ?? const [])
        : const [];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            ListTile(
              leading: const CircleAvatar(
                child: Icon(Icons.request_quote_outlined),
              ),
              title: Text(
                '${data['number'] ?? 'Purchase order'} · ${data['supplierName'] ?? ''}',
              ),
              subtitle: Text('$lines line items · $status · $paymentStatus'),
              trailing: Text(
                '$currency ${(total / 100).toStringAsFixed(2)}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (remaining > 0)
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
                  documentId: order.id,
                  documentIdField: 'orderId',
                  storageFolder: 'purchase_documents',
                  saveCallable: 'savePurchaseOrderAttachment',
                  attachmentPath: data['attachmentPath'] as String? ?? '',
                  attachmentName: data['attachmentName'] as String? ?? '',
                  canUpload: canManage,
                ),
                for (final payment in payments.where((payment) {
                  final paymentData = payment.data();
                  return paymentData['purchaseOrderId'] == order.id &&
                      (paymentData['attachmentPath'] as String? ?? '')
                          .isNotEmpty;
                }))
                  CloudDocumentAttachmentActions(
                    documentId: payment.id,
                    documentIdField: 'paymentId',
                    storageFolder: 'supplier_payment_documents',
                    saveCallable: 'saveSupplierPaymentAttachment',
                    attachmentPath:
                        payment.data()['attachmentPath'] as String? ?? '',
                    attachmentName:
                        payment.data()['attachmentName'] as String? ?? '',
                    canUpload: canPay,
                  ),
                if (canPay &&
                    (data['amountPaidMinor'] as num? ?? 0) > 0 &&
                    status != 'Cancelled')
                  OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => _SupplierRefundDialog(
                        orderId: order.id,
                        currency: currency,
                        paidMinor:
                            (data['amountPaidMinor'] as num?)?.toInt() ?? 0,
                      ),
                    ),
                    icon: const Icon(Icons.currency_exchange_outlined),
                    label: const Text('Record supplier refund'),
                  ),
                IconButton(
                  tooltip: 'Export purchase order PDF',
                  onPressed: () => _run(
                    context,
                    ref,
                    () => ExportService.shareBusinessDocumentPdf(
                      title: 'Purchase order',
                      documentNumber: data['number'] as String? ?? order.id,
                      partyLabel: 'Supplier',
                      partyName: data['supplierName'] as String? ?? '',
                      currency: currency,
                      documentDate: _documentDate(data['orderDate']),
                      status: status,
                      items: _documentItems(
                        data['items'] as List<dynamic>? ?? const [],
                      ),
                      summary: [
                        MapEntry('Subtotal', _minor(data, 'subtotalMinor')),
                        MapEntry('Discount', _minor(data, 'discountMinor')),
                        MapEntry('Tax', _minor(data, 'taxMinor')),
                        MapEntry('Shipping', _minor(data, 'shippingMinor')),
                        MapEntry('Insurance', _minor(data, 'insuranceMinor')),
                        MapEntry('Customs', _minor(data, 'customsMinor')),
                        MapEntry(
                          'Other expenses',
                          _minor(data, 'otherExpensesMinor'),
                        ),
                        MapEntry('Total', total),
                        MapEntry('Paid', _minor(data, 'amountPaidMinor')),
                        MapEntry('Balance due', remaining),
                      ],
                      notes: data['notes'] as String?,
                      terms: data['paymentTerms'] as String?,
                    ),
                  ),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                ),
                IconButton(
                  tooltip: 'Export purchase order Excel',
                  onPressed: () => _run(context, ref, () {
                    final summaries = [
                      MapEntry('Subtotal', _minor(data, 'subtotalMinor')),
                      MapEntry('Discount', _minor(data, 'discountMinor')),
                      MapEntry('Tax', _minor(data, 'taxMinor')),
                      MapEntry('Shipping', _minor(data, 'shippingMinor')),
                      MapEntry('Insurance', _minor(data, 'insuranceMinor')),
                      MapEntry('Customs', _minor(data, 'customsMinor')),
                      MapEntry(
                        'Other expenses',
                        _minor(data, 'otherExpensesMinor'),
                      ),
                      MapEntry('Total', total),
                      MapEntry('Paid', _minor(data, 'amountPaidMinor')),
                      MapEntry('Balance due', remaining),
                    ];
                    return ExportService.shareExcel(
                      title: 'Purchase order ${data['number'] ?? order.id}',
                      headers: const [
                        'Product',
                        'Quantity',
                        'Unit price',
                        'Discount',
                        'Tax',
                        'Line total',
                      ],
                      rows: [
                        ..._documentItems(
                          data['items'] as List<dynamic>? ?? const [],
                        ).map(
                          (line) => [
                            line['productName'] ?? '',
                            line['quantity'] ?? 0,
                            _minor(line, 'unitPriceMinor') / 100,
                            _minor(line, 'discountMinor') / 100,
                            _minor(line, 'taxMinor') / 100,
                            _minor(line, 'totalMinor') / 100,
                          ],
                        ),
                        for (final entry in summaries)
                          [entry.key, '', '', '', '', entry.value / 100],
                      ],
                      subtitle:
                          '${data['supplierName'] ?? ''} · $status · $currency · ${_documentDate(data['orderDate']) ?? ''}',
                    );
                  }),
                  icon: const Icon(Icons.table_view_outlined),
                ),
                if (canManage && status == 'Draft')
                  OutlinedButton(
                    onPressed: () => _run(
                      context,
                      ref,
                      () => ref
                          .read(purchasingRepositoryProvider)
                          .updateOrderStatus(order.id, 'Ordered'),
                    ),
                    child: const Text('Place order'),
                  ),
                if (canManage &&
                    status == 'Draft' &&
                    (data['amountPaidMinor'] as num? ?? 0) == 0)
                  OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) =>
                          _PurchaseOrderForm(orderId: order.id, initial: data),
                    ),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit draft'),
                  ),
                if (canManage)
                  OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => _PurchaseOrderForm(initial: data),
                    ),
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Duplicate'),
                  ),
                if (canPay && remaining > 0 && status != 'Cancelled')
                  OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => _PaymentDialog(
                        orderId: order.id,
                        currency: currency,
                        remaining: remaining,
                      ),
                    ),
                    icon: const Icon(Icons.payments_outlined),
                    label: const Text('Record payment'),
                  ),
                if (canManage &&
                    !['Cancelled', 'Completed', 'Received'].contains(status))
                  PopupMenuButton<String>(
                    tooltip: 'More actions',
                    onSelected: (next) => _run(
                      context,
                      ref,
                      () => ref
                          .read(purchasingRepositoryProvider)
                          .updateOrderStatus(order.id, next),
                    ),
                    itemBuilder: (_) => [
                      if (status == 'Draft')
                        const PopupMenuItem(
                          value: 'Pending Approval',
                          child: Text('Submit for approval'),
                        ),
                      if (['Ordered', 'Partially Received'].contains(status))
                        const PopupMenuItem(
                          value: 'Preparing',
                          child: Text('Mark preparing'),
                        ),
                      if (['Ordered', 'Preparing'].contains(status))
                        const PopupMenuItem(
                          value: 'Shipped',
                          child: Text('Mark shipped'),
                        ),
                      if (status != 'Partially Received')
                        const PopupMenuItem(
                          value: 'Cancelled',
                          child: Text('Cancel order'),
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

class _PurchaseOrderForm extends ConsumerStatefulWidget {
  const _PurchaseOrderForm({this.orderId, this.initial});
  final String? orderId;
  final Map<String, dynamic>? initial;
  @override
  ConsumerState<_PurchaseOrderForm> createState() => _PurchaseOrderFormState();
}

class _PurchaseOrderFormState extends ConsumerState<_PurchaseOrderForm> {
  final _form = GlobalKey<FormState>();
  final _rate = TextEditingController(text: '1');
  final _shipping = TextEditingController(text: '0');
  final _insurance = TextEditingController(text: '0');
  final _customs = TextEditingController(text: '0');
  final _other = TextEditingController(text: '0');
  final _notes = TextEditingController();
  final _paymentTerms = TextEditingController();
  final List<_PurchaseLineInput> _lines = [_PurchaseLineInput()];
  String? _supplierId;
  String _currency = 'USD';
  final Map<String, String> _exchangeRatesByCurrency = {'USD': '1'};
  String _shippingMethod = 'Sea';
  DateTime? _expectedDeliveryDate;
  DateTime? _paymentDueDate;
  int _defaultTaxRateBps = 0;
  bool _busy = false;
  bool _currencyTouched = false;
  bool _rateTouched = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _supplierId = initial['supplierId'] as String?;
      _currency = initial['currency'] as String? ?? 'USD';
      _currencyTouched = true;
      final rate = (initial['exchangeRateMicros'] as num?)?.toDouble();
      if (rate != null && rate > 0) {
        _rate.text = microsText(rate.round());
        _rateTouched = true;
      }
      _shipping.text = minorUnitsText(initial['shippingMinor']);
      _insurance.text = minorUnitsText(initial['insuranceMinor']);
      _customs.text = minorUnitsText(initial['customsMinor']);
      _other.text = minorUnitsText(initial['otherExpensesMinor']);
      _notes.text = initial['notes'] as String? ?? '';
      _paymentTerms.text = initial['paymentTerms'] as String? ?? '';
      _shippingMethod = initial['shippingMethod'] as String? ?? 'Sea';
      _expectedDeliveryDate = _documentDate(initial['expectedDeliveryDate']);
      _paymentDueDate = _documentDate(initial['paymentDueDate']);
      _lines.single.dispose();
      _lines.clear();
      for (final item in _documentItems(
        initial['items'] as List<dynamic>? ?? const [],
      )) {
        final line = _PurchaseLineInput();
        line.productId = item['productId'] as String? ?? item['sku'] as String?;
        line.quantity.text = '${item['quantity'] ?? 1}';
        line.price.text = minorUnitsText(item['unitPriceMinor']);
        line.discount.text = minorUnitsText(item['discountMinor']);
        line.tax.text = minorUnitsText(item['taxMinor']);
        _lines.add(line);
      }
      if (_lines.isEmpty) _lines.add(_PurchaseLineInput());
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
      // Defaults are optional; the form remains usable when settings are absent.
    }
  }

  Future<void> _pickExpectedDeliveryDate() async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _expectedDeliveryDate ?? today,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 20),
    );
    if (selected != null && mounted) {
      setState(() => _expectedDeliveryDate = selected);
    }
  }

  Future<void> _pickPaymentDueDate() async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _paymentDueDate ?? today,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 20),
    );
    if (selected != null && mounted) {
      setState(() => _paymentDueDate = selected);
    }
  }

  @override
  void dispose() {
    _rate.dispose();
    _shipping.dispose();
    _insurance.dispose();
    _customs.dispose();
    _other.dispose();
    _notes.dispose();
    _paymentTerms.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  Future<void> _save(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> suppliers,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> products,
  ) async {
    if (!_form.currentState!.validate()) return;
    final supplierId =
        _supplierId ?? (suppliers.isEmpty ? null : suppliers.first.id);
    if (supplierId == null) return;
    final activeProductIds = products
        .where((product) => product.data()['active'] != false)
        .map((product) => product.id)
        .toSet();
    final lines = <Map<String, dynamic>>[];
    for (final line in _lines) {
      final productId = line.productId;
      if (productId == null || !activeProductIds.contains(productId)) {
        _message('Choose an active product for every purchase line.');
        return;
      }
      lines.add({
        'productId': productId,
        'quantity': int.parse(line.quantity.text),
        'unitPriceMinor': parseMinorUnits(line.price.text)!,
        'discountMinor': line.discount.text.trim().isEmpty
            ? 0
            : parseMinorUnits(line.discount.text),
        'taxMinor': line.tax.text.trim().isEmpty
            ? null
            : parseMinorUnits(line.tax.text),
      });
    }
    setState(() => _busy = true);
    try {
      final payload = {
        'supplierId': supplierId,
        'currency': _currency,
        'exchangeRateMicros': (double.parse(_rate.text) * 1000000).round(),
        'items': lines,
        'shippingMinor': parseMinorUnits(_shipping.text)!,
        'insuranceMinor': parseMinorUnits(_insurance.text)!,
        'customsMinor': parseMinorUnits(_customs.text)!,
        'otherExpensesMinor': parseMinorUnits(_other.text)!,
        'notes': _notes.text,
        'paymentTerms': _paymentTerms.text,
        'shippingMethod': _shippingMethod,
        'expectedDeliveryDate': _expectedDeliveryDate?.toIso8601String(),
        'paymentDueDate': _paymentDueDate?.toIso8601String(),
      };
      final repository = ref.read(purchasingRepositoryProvider);
      final result = widget.orderId == null
          ? await repository.createPurchaseOrder(payload)
          : await repository.updateDraft({
              ...payload,
              'orderId': widget.orderId,
            });
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${widget.orderId == null ? 'Created' : 'Updated'} ${result['number']}.',
          ),
        ),
      );
    } catch (e) {
      _message(
        'Could not ${widget.orderId == null ? 'save' : 'update'} order: $e',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final suppliersAsync = ref.watch(masterRecordsProvider('suppliers'));
    final productsAsync = ref.watch(masterRecordsProvider('products'));
    return suppliersAsync.when(
      loading: () => const AlertDialog(
        content: SizedBox(
          height: 100,
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (e, _) =>
          AlertDialog(content: Text('Could not load suppliers: $e')),
      data: (supplierDocs) => productsAsync.when(
        loading: () => const AlertDialog(
          content: SizedBox(
            height: 100,
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
        error: (e, _) =>
            AlertDialog(content: Text('Could not load products: $e')),
        data: (productDocs) {
          final suppliers = supplierDocs
              .where((doc) => doc.data()['active'] != false)
              .toList();
          final products = productDocs
              .where((doc) => doc.data()['active'] != false)
              .toList();
          return AlertDialog(
            title: Text(
              widget.orderId != null
                  ? 'Edit draft purchase order'
                  : widget.initial != null
                  ? 'Duplicate purchase order'
                  : 'Record a purchase',
            ),
            content: SizedBox(
              width: 620,
              child: Form(
                key: _form,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (suppliers.isEmpty)
                        const Text('Add a supplier before creating an order.')
                      else
                        DropdownButtonFormField<String>(
                          initialValue:
                              suppliers.any((doc) => doc.id == _supplierId)
                              ? _supplierId
                              : suppliers.first.id,
                          decoration: const InputDecoration(
                            labelText: 'Supplier',
                          ),
                          items: suppliers
                              .map(
                                (doc) => DropdownMenuItem(
                                  value: doc.id,
                                  child: Text(
                                    doc.data()['name'] as String? ?? doc.id,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (value) => _supplierId = value,
                        ),
                      const SizedBox(height: 12),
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
                          const SizedBox(width: 12),
                          Expanded(
                            child: _rateInput(
                              _rate,
                              onChanged: (value) {
                                _exchangeRatesByCurrency[_currency] = value;
                                _rateTouched = true;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _shippingMethod,
                              decoration: const InputDecoration(
                                labelText: 'Shipping method',
                              ),
                              items: const ['Sea', 'Air', 'Express', 'Other']
                                  .map(
                                    (value) => DropdownMenuItem(
                                      value: value,
                                      child: Text(value),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (value) {
                                if (value != null) {
                                  setState(() => _shippingMethod = value);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  TextButton.icon(
                                    onPressed: _pickExpectedDeliveryDate,
                                    icon: const Icon(Icons.event_outlined),
                                    label: Text(
                                      _expectedDeliveryDate == null
                                          ? 'Expected delivery date'
                                          : 'Due ${_formatDate(_expectedDeliveryDate!)}',
                                    ),
                                  ),
                                  if (_expectedDeliveryDate != null)
                                    IconButton(
                                      tooltip: 'Clear expected date',
                                      onPressed: () => setState(
                                        () => _expectedDeliveryDate = null,
                                      ),
                                      icon: const Icon(Icons.close),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton.icon(
                              onPressed: _pickPaymentDueDate,
                              icon: const Icon(Icons.payments_outlined),
                              label: Text(
                                _paymentDueDate == null
                                    ? 'Supplier payment due date'
                                    : 'Payment due ${_formatDate(_paymentDueDate!)}',
                              ),
                            ),
                            if (_paymentDueDate != null)
                              IconButton(
                                tooltip: 'Clear payment due date',
                                onPressed: () =>
                                    setState(() => _paymentDueDate = null),
                                icon: const Icon(Icons.close),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_defaultTaxRateBps > 0)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Default tax ${(_defaultTaxRateBps / 100).toStringAsFixed(2)}%; leave a line tax blank to apply it.',
                          ),
                        ),
                      for (var i = 0; i < _lines.length; i++) ...[
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: DropdownButtonFormField<String>(
                                initialValue:
                                    products.any(
                                      (product) =>
                                          product.id == _lines[i].productId &&
                                          product.data()['active'] != false,
                                    )
                                    ? _lines[i].productId
                                    : null,
                                decoration: const InputDecoration(
                                  labelText: 'Product',
                                ),
                                items: products
                                    .where(
                                      (product) =>
                                          product.data()['active'] != false,
                                    )
                                    .map(
                                      (product) => DropdownMenuItem(
                                        value: product.id,
                                        child: Text(
                                          product.data()['name'] as String? ??
                                              'Unnamed product',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                validator: (value) =>
                                    value == null ? 'Choose a product.' : null,
                                onChanged: (value) =>
                                    setState(() => _lines[i].productId = value),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Find product by barcode',
                              onPressed: () async {
                                final code = await showBarcodeScanner(context);
                                if (code == null || !mounted) return;
                                final product = products
                                    .where(
                                      (product) =>
                                          product.data()['active'] != false &&
                                          (product.data()['barcode']
                                                          as String? ??
                                                      '')
                                                  .trim()
                                                  .toUpperCase() ==
                                              code.trim().toUpperCase(),
                                    )
                                    .firstOrNull;
                                if (product == null) {
                                  _message('No product matches that barcode.');
                                  return;
                                }
                                setState(
                                  () => _lines[i].productId = product.id,
                                );
                              },
                              icon: const Icon(Icons.qr_code_scanner),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _intInput(
                                _lines[i].quantity,
                                'Qty',
                                min: 1,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: MoneyAmountField(
                                controller: _lines[i].price,
                                label: 'Unit price ($_currency)',
                              ),
                            ),
                            IconButton(
                              onPressed: _lines.length == 1
                                  ? null
                                  : () => setState(
                                      () => _lines.removeAt(i).dispose(),
                                    ),
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: MoneyAmountField(
                                controller: _lines[i].discount,
                                label: 'Line discount ($_currency)',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: MoneyAmountField(
                                controller: _lines[i].tax,
                                label: 'Line tax ($_currency)',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () =>
                              setState(() => _lines.add(_PurchaseLineInput())),
                          icon: const Icon(Icons.add),
                          label: const Text('Add item'),
                        ),
                      ),
                      const Divider(),
                      Row(
                        children: [
                          Expanded(
                            child: MoneyAmountField(
                              controller: _shipping,
                              label: 'Shipping ($_currency)',
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: MoneyAmountField(
                              controller: _insurance,
                              label: 'Insurance ($_currency)',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: MoneyAmountField(
                              controller: _customs,
                              label: 'Customs ($_currency)',
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: MoneyAmountField(
                              controller: _other,
                              label: 'Other costs ($_currency)',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _notes,
                        minLines: 2,
                        maxLines: 3,
                        decoration: const InputDecoration(labelText: 'Notes'),
                      ),
                      TextFormField(
                        controller: _paymentTerms,
                        decoration: const InputDecoration(
                          labelText: 'Payment terms',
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
                onPressed: _busy || suppliers.isEmpty || products.isEmpty
                    ? null
                    : () => _save(suppliers, products),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        widget.orderId == null ? 'Save draft' : 'Update draft',
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PurchaseLineInput {
  String? productId;
  final quantity = TextEditingController(text: '1');
  final price = TextEditingController(text: '0.00');
  final discount = TextEditingController(text: '0.00');
  final tax = TextEditingController();
  void dispose() {
    quantity.dispose();
    price.dispose();
    discount.dispose();
    tax.dispose();
  }
}

Widget _intInput(
  TextEditingController controller,
  String label, {
  int min = 0,
}) => TextFormField(
  controller: controller,
  keyboardType: TextInputType.number,
  decoration: InputDecoration(labelText: label),
  validator: (value) {
    final number = int.tryParse(value ?? '');
    return number == null || number < min ? 'Enter an integer ≥ $min.' : null;
  },
);

Widget _rateInput(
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

class _PaymentDialog extends ConsumerStatefulWidget {
  const _PaymentDialog({
    required this.orderId,
    required this.currency,
    required this.remaining,
  });
  final String orderId, currency;
  final int remaining;
  @override
  ConsumerState<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends ConsumerState<_PaymentDialog> {
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  late final String _idempotencyKey = _newPaymentKey();
  PendingCloudAttachment? _attachment;
  String _method = 'Bank Transfer';
  bool _busy = false;
  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Record supplier payment'),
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
        DropdownButtonFormField(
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
      await ref
          .read(purchasingRepositoryProvider)
          .recordPayment(
            orderId: widget.orderId,
            amountMinor: amount,
            paymentMethod: _method,
            idempotencyKey: _idempotencyKey,
            reference: _reference.text,
            attachmentPath: _attachment?.path ?? '',
            attachmentName: _attachment?.name ?? '',
          );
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
        storageFolder: 'supplier_payment_documents',
        recordId: _idempotencyKey,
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

String _newPaymentKey() {
  final random = Random.secure();
  return '${DateTime.now().microsecondsSinceEpoch}-${List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join()}';
}

class _SupplierRefundDialog extends ConsumerStatefulWidget {
  const _SupplierRefundDialog({
    required this.orderId,
    required this.currency,
    required this.paidMinor,
  });

  final String orderId;
  final String currency;
  final int paidMinor;

  @override
  ConsumerState<_SupplierRefundDialog> createState() =>
      _SupplierRefundDialogState();
}

class _SupplierRefundDialogState extends ConsumerState<_SupplierRefundDialog> {
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  late final _key = _newPaymentKey();
  String _method = 'Bank Transfer';
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Record supplier refund'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Previously paid: ${widget.currency} ${(widget.paidMinor / 100).toStringAsFixed(2)}',
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Amount (${widget.currency})'),
        ),
        DropdownButtonFormField<String>(
          initialValue: _method,
          decoration: const InputDecoration(labelText: 'Method received'),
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
    final amount = parseMinorUnits(_amount.text);
    if (amount == null || amount <= 0 || amount > widget.paidMinor) {
      _showMessage(
        'Enter a positive amount within the supplier payment total.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(purchasingRepositoryProvider)
          .recordRefund(
            orderId: widget.orderId,
            amountMinor: amount,
            paymentMethod: _method,
            idempotencyKey: _key,
            reference: _reference.text.trim(),
          );
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger.showSnackBar(
          const SnackBar(content: Text('Supplier refund recorded.')),
        );
      }
    } catch (error) {
      _showMessage('Could not record supplier refund: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMessage(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

Future<void> _run(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Operation failed: $e')));
    }
  }
}

List<Map<String, dynamic>> _documentItems(List<dynamic> items) => items
    .whereType<Map>()
    .map((item) => Map<String, dynamic>.from(item))
    .toList();

int _minor(Map<String, dynamic> values, String key) =>
    (values[key] as num?)?.toInt() ?? 0;

DateTime? _documentDate(Object? value) => switch (value) {
  Timestamp stamp => stamp.toDate(),
  DateTime date => date,
  _ => null,
};

String _formatDate(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
