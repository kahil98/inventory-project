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
                    'Choose a supplier and products. Stock updates when you save.',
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
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PurchaseOrderForm extends ConsumerStatefulWidget {
  const _PurchaseOrderForm({this.initial});
  final Map<String, dynamic>? initial;
  @override
  ConsumerState<_PurchaseOrderForm> createState() => _PurchaseOrderFormState();
}

class _PurchaseOrderFormState extends ConsumerState<_PurchaseOrderForm> {
  final _form = GlobalKey<FormState>();
  final List<_PurchaseLineInput> _lines = [_PurchaseLineInput()];
  String? _supplierId;
  String _defaultCurrency = 'USD';
  final Map<String, int> _exchangeRatesByCurrency = {'USD': 1000000};
  bool _supplierChanged = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _supplierId = initial['supplierId'] as String?;
      _lines.single.dispose();
      _lines.clear();
      for (final item in _documentItems(
        initial['items'] as List<dynamic>? ?? const [],
      )) {
        final line = _PurchaseLineInput();
        line.productId = item['productId'] as String?;
        line.quantity.text = '${item['quantity'] ?? 1}';
        line.price.text = minorUnitsText(item['unitPriceMinor']);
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
      if (currency is String &&
          ['USD', 'CNY', 'EUR', 'LBP'].contains(currency)) {
        _defaultCurrency = currency;
      }
      _exchangeRatesByCurrency['USD'] = 1000000;
      if (configuredRates is Map) {
        for (final entry in configuredRates.entries) {
          if (entry.key is String &&
              entry.value is num &&
              (entry.value as num) > 0) {
            _exchangeRatesByCurrency[entry.key as String] = (entry.value as num)
                .round();
          }
        }
      }
      setState(() {});
    } catch (_) {
      // Defaults are optional; the form remains usable when settings are absent.
    }
  }

  @override
  void dispose() {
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
    final supplierId = suppliers.any((doc) => doc.id == _supplierId)
        ? _supplierId
        : suppliers.firstOrNull?.id;
    if (supplierId == null) return;
    final currency = _currencyForSupplier(suppliers, supplierId);
    final exchangeRateMicros = _exchangeRateFor(
      currency,
      supplierId: supplierId,
    );
    if (exchangeRateMicros == null) {
      _message('Set the $currency exchange rate in Settings before saving.');
      return;
    }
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
        'discountMinor': 0,
        'taxMinor': 0,
      });
    }
    setState(() => _busy = true);
    try {
      final payload = {
        'supplierId': supplierId,
        'currency': currency,
        'exchangeRateMicros': exchangeRateMicros,
        'items': lines,
        'shippingMinor': 0,
        'insuranceMinor': 0,
        'customsMinor': 0,
        'otherExpensesMinor': 0,
      };
      final repository = ref.read(purchasingRepositoryProvider);
      final result = await repository.createPurchaseOrder(payload);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Purchase ${result['number']} recorded; stock updated.',
          ),
        ),
      );
    } catch (e) {
      _message('Could not record purchase: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  String _currencyForSupplier(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> suppliers,
    String supplierId,
  ) {
    if (widget.initial != null &&
        !_supplierChanged &&
        widget.initial!['supplierId'] == supplierId) {
      return widget.initial!['currency'] as String? ?? _defaultCurrency;
    }
    final supplier = suppliers.where((doc) => doc.id == supplierId).firstOrNull;
    final preferred = supplier?.data()['currency'] as String?;
    return preferred != null && ['USD', 'CNY', 'EUR', 'LBP'].contains(preferred)
        ? preferred
        : _defaultCurrency;
  }

  int? _exchangeRateFor(String currency, {String? supplierId}) {
    if (widget.initial != null &&
        !_supplierChanged &&
        widget.initial!['supplierId'] == supplierId) {
      final saved = widget.initial!['exchangeRateMicros'];
      if (saved is num && saved > 0) return saved.round();
    }
    return _exchangeRatesByCurrency[currency];
  }

  void _selectProduct(
    _PurchaseLineInput line,
    String? productId,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> products,
    String currency,
  ) {
    line.productId = productId;
    if (productId == null) return;
    final product = products.where((doc) => doc.id == productId).firstOrNull;
    final data = product?.data();
    final purchaseCurrency = data?['purchaseCurrency'] as String? ?? 'USD';
    final purchaseCost = data?['purchaseCostMinor'];
    if (purchaseCost is num && purchaseCurrency == currency) {
      line.price.text = minorUnitsText(purchaseCost);
    }
  }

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
          final selectedSupplierId =
              suppliers.any((doc) => doc.id == _supplierId)
              ? _supplierId!
              : suppliers.firstOrNull?.id;
          final currency = selectedSupplierId == null
              ? _defaultCurrency
              : _currencyForSupplier(suppliers, selectedSupplierId);
          final hasExchangeRate =
              _exchangeRateFor(currency, supplierId: selectedSupplierId) !=
              null;
          return AlertDialog(
            title: Text(
              widget.initial != null
                  ? 'Copy purchase details'
                  : 'Record a purchase',
            ),
            content: SizedBox(
              width: 520,
              child: Form(
                key: _form,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (suppliers.isEmpty)
                        const Text(
                          'Add a supplier before recording a purchase.',
                        )
                      else
                        DropdownButtonFormField<String>(
                          initialValue: selectedSupplierId,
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
                          onChanged: (value) => setState(() {
                            _supplierId = value;
                            _supplierChanged = true;
                          }),
                        ),
                      if (suppliers.isNotEmpty && products.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Text(
                            'Add a product before recording a purchase.',
                          ),
                        ),
                      if (suppliers.isNotEmpty &&
                          products.isNotEmpty &&
                          !hasExchangeRate)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            'Add the $currency exchange rate in Settings before saving.',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      if (suppliers.isNotEmpty && products.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Add the products and quantities. Prices use $currency.',
                          ),
                        ),
                        const SizedBox(height: 12),
                        for (var i = 0; i < _lines.length; i++) ...[
                          Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: DropdownButtonFormField<String>(
                                          initialValue:
                                              products.any(
                                                (product) =>
                                                    product.id ==
                                                    _lines[i].productId,
                                              )
                                              ? _lines[i].productId
                                              : null,
                                          decoration: const InputDecoration(
                                            labelText: 'Product',
                                          ),
                                          items: products
                                              .map(
                                                (product) => DropdownMenuItem(
                                                  value: product.id,
                                                  child: Text(
                                                    product.data()['name']
                                                            as String? ??
                                                        'Unnamed product',
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                          validator: (value) => value == null
                                              ? 'Choose a product.'
                                              : null,
                                          onChanged: (value) => setState(
                                            () => _selectProduct(
                                              _lines[i],
                                              value,
                                              products,
                                              currency,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: _intInput(
                                          _lines[i].quantity,
                                          'Quantity',
                                          min: 1,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: MoneyAmountField(
                                          controller: _lines[i].price,
                                          label: 'Unit price ($currency)',
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Remove product',
                                        onPressed: _lines.length == 1
                                            ? null
                                            : () => setState(
                                                () => _lines
                                                    .removeAt(i)
                                                    .dispose(),
                                              ),
                                        icon: const Icon(
                                          Icons.remove_circle_outline,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (_lines.length < 6)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () => setState(
                                () => _lines.add(_PurchaseLineInput()),
                              ),
                              icon: const Icon(Icons.add),
                              label: const Text('Add another product'),
                            ),
                          ),
                      ],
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
                onPressed:
                    _busy ||
                        suppliers.isEmpty ||
                        products.isEmpty ||
                        !hasExchangeRate
                    ? null
                    : () => _save(suppliers, products),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        widget.initial == null
                            ? 'Record purchase'
                            : 'Copy purchase',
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
  void dispose() {
    quantity.dispose();
    price.dispose();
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

  Future<void> _cancel() async {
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
