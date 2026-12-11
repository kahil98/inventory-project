import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../../core/widgets/cloud_document_attachment_actions.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../../settings/data/settings_repository.dart';
import '../data/expenses_repository.dart';

class ExpensesScreen extends ConsumerWidget {
  const ExpensesScreen({super.key});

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
              AppRole.accountant,
            }.contains(access)) {
          return const Scaffold(
            body: Center(child: Text('You do not have access to expenses.')),
          );
        }
        return AppShell(
          title: 'Expenses',
          role: access,
          selectedRoute: '/expenses',
          child: _ExpenseList(role: access),
        );
      },
    );
  }
}

class _ExpenseList extends ConsumerWidget {
  const _ExpenseList({required this.role});
  final AppRole role;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expenses = ref.watch(expensesProvider);
    final canCreate = {
      AppRole.administrator,
      AppRole.manager,
      AppRole.accountant,
    }.contains(role);
    return expenses.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) =>
          Center(child: Text('Could not load expenses: $error')),
      data: (docs) {
        final operating = docs
            .where((doc) => doc.data()['alreadyIncludedInLandedCost'] != true)
            .fold<int>(
              0,
              (total, doc) =>
                  total +
                  ((doc.data()['amountUsdMinor'] as num?)?.toInt() ?? 0),
            );
        final capitalized = docs
            .where((doc) => doc.data()['alreadyIncludedInLandedCost'] == true)
            .fold<int>(
              0,
              (total, doc) =>
                  total +
                  ((doc.data()['amountUsdMinor'] as num?)?.toInt() ?? 0),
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
                      'Business expenses',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Record operating costs and import charges with landed-cost references.',
                    ),
                  ],
                ),
                if (canCreate)
                  FilledButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const _ExpenseForm(),
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('Record expense'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Text(
                  'If a shipping or customs charge is already included in a purchase order’s landed cost, link that order and mark it as already included. It will be excluded from operating profit to avoid counting it twice.',
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              children: [
                _TotalCard(
                  label: 'Operating expenses (USD)',
                  value: _money(operating),
                ),
                _TotalCard(
                  label: 'Already in landed cost (USD)',
                  value: _money(capitalized),
                ),
                _TotalCard(label: 'Records', value: '${docs.length}'),
              ],
            ),
            const SizedBox(height: 12),
            if (docs.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No expenses recorded yet.'),
                ),
              )
            else
              ...docs.map(
                (doc) => _ExpenseCard(doc: doc, canUpload: canCreate),
              ),
          ],
        );
      },
    );
  }
}

class _ExpenseCard extends StatelessWidget {
  const _ExpenseCard({required this.doc, required this.canUpload});
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final bool canUpload;

  @override
  Widget build(BuildContext context) {
    final data = doc.data();
    final date = (data['expenseDate'] as Timestamp?)?.toDate();
    final amount = (data['amountMinor'] as num?)?.toInt() ?? 0;
    return Card(
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.receipt_long_outlined)),
        title: Text(data['description'] ?? data['category'] ?? 'Expense'),
        subtitle: Text(
          '${data['category'] ?? ''} · ${date == null ? 'Date unavailable' : _date(date)} · ${data['paymentMethod'] ?? ''}${data['alreadyIncludedInLandedCost'] == true ? ' · Included in landed cost' : ''}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CloudDocumentAttachmentActions(
              documentId: doc.id,
              documentIdField: 'expenseId',
              storageFolder: 'expense_documents',
              saveCallable: 'saveExpenseAttachment',
              attachmentPath: data['attachmentPath'] as String? ?? '',
              attachmentName: data['attachmentName'] as String? ?? '',
              canUpload: canUpload,
            ),
            Text('${data['currency'] ?? 'USD'} ${_money(amount)}'),
          ],
        ),
      ),
    );
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 250,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Text(value, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
      ),
    ),
  );
}

class _ExpenseForm extends ConsumerStatefulWidget {
  const _ExpenseForm();
  @override
  ConsumerState<_ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends ConsumerState<_ExpenseForm> {
  final _form = GlobalKey<FormState>();
  final _description = TextEditingController();
  final _amount = TextEditingController();
  final _rate = TextEditingController(text: '1');
  final _purchaseOrder = TextEditingController();
  final _shipment = TextEditingController();
  final _notes = TextEditingController();
  final _key = _newKey();
  PendingCloudAttachment? _attachment;
  DateTime _expenseDate = DateTime.now();
  String _category = 'Other';
  String _currency = 'USD';
  String _method = 'Cash';
  bool _alreadyIncluded = false;
  bool _busy = false;
  bool _currencyTouched = false;

  static const _categories = [
    'Shipping',
    'Customs',
    'Transportation',
    'Storage',
    'Packaging',
    'Maintenance',
    'Rent',
    'Salaries',
    'Marketing',
    'Other',
  ];
  static const _methods = [
    'Cash',
    'Bank Transfer',
    'Credit Card',
    'Online Payment',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _loadBusinessCurrency();
  }

  Future<void> _loadBusinessCurrency() async {
    try {
      final values = await ref.read(settingsRepositoryProvider).load();
      final currency = values['defaultCurrency'];
      if (mounted &&
          !_currencyTouched &&
          currency is String &&
          ['USD', 'CNY', 'EUR', 'LBP'].contains(currency)) {
        setState(() => _currency = currency);
      }
    } catch (_) {
      // The entry form defaults to USD until the administrator configures a currency.
    }
  }

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    _rate.dispose();
    _purchaseOrder.dispose();
    _shipment.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_alreadyIncluded &&
        _purchaseOrder.text.trim().isEmpty &&
        _shipment.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Link the related purchase order or shipment.'),
        ),
      );
      return;
    }
    final minor = _parseMinor(_amount.text);
    final micros = (double.parse(_rate.text) * 1000000).round();
    setState(() => _busy = true);
    try {
      await ref.read(expensesRepositoryProvider).create({
        'idempotencyKey': _key,
        'category': _category,
        'description': _description.text.trim(),
        'amountMinor': minor,
        'currency': _currency,
        'exchangeRateMicros': micros,
        'expenseDate': _expenseDate.toIso8601String(),
        'paymentMethod': _method,
        'purchaseOrderId': _purchaseOrder.text.trim(),
        'shipmentId': _shipment.text.trim(),
        'alreadyIncludedInLandedCost': _alreadyIncluded,
        'notes': _notes.text,
        'attachmentPath': _attachment?.path ?? '',
        'attachmentName': _attachment?.name ?? '',
      });
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Expense recorded.')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not record expense: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Record expense'),
    content: SizedBox(
      width: 520,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: _categories
                    .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _category = v);
                },
              ),
              TextFormField(
                controller: _description,
                decoration: const InputDecoration(labelText: 'Description'),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Description is required.'
                    : null,
              ),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _amount,
                      decoration: const InputDecoration(labelText: 'Amount'),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (v) => _parseMinorOrNull(v) == null
                          ? 'Enter a positive amount with up to two decimals.'
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField(
                      initialValue: _currency,
                      decoration: const InputDecoration(labelText: 'Currency'),
                      items: ['USD', 'CNY', 'EUR', 'LBP']
                          .map(
                            (v) => DropdownMenuItem(value: v, child: Text(v)),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _currency = v;
                            _currencyTouched = true;
                          });
                        }
                      },
                    ),
                  ),
                ],
              ),
              TextFormField(
                controller: _rate,
                decoration: const InputDecoration(
                  labelText: 'Exchange rate to USD',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) {
                  final n = double.tryParse(v ?? '');
                  return n == null || n <= 0
                      ? 'Enter a positive exchange rate.'
                      : null;
                },
              ),
              DropdownButtonFormField(
                initialValue: _method,
                decoration: const InputDecoration(labelText: 'Payment method'),
                items: _methods
                    .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _method = v);
                },
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () async {
                    final selected = await showDatePicker(
                      context: context,
                      initialDate: _expenseDate,
                      firstDate: DateTime(2000),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (selected != null && mounted) {
                      setState(() => _expenseDate = selected);
                    }
                  },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('Expense date: ${_date(_expenseDate)}'),
                ),
              ),
              TextFormField(
                controller: _purchaseOrder,
                decoration: const InputDecoration(
                  labelText: 'Related purchase order ID (optional)',
                ),
              ),
              TextFormField(
                controller: _shipment,
                decoration: const InputDecoration(
                  labelText: 'Related shipment ID (optional)',
                ),
              ),
              CheckboxListTile(
                value: _alreadyIncluded,
                contentPadding: EdgeInsets.zero,
                title: const Text('Already included in landed cost'),
                onChanged: (value) =>
                    setState(() => _alreadyIncluded = value ?? false),
              ),
              if (_alreadyIncluded &&
                  _purchaseOrder.text.trim().isEmpty &&
                  _shipment.text.trim().isEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Link a purchase order or shipment above.',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
              TextField(
                controller: _notes,
                decoration: const InputDecoration(labelText: 'Notes'),
                maxLines: 2,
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
                        _attachment == null
                            ? 'Add expense document'
                            : 'Replace document',
                      ),
                    ),
                    if (_attachment != null) ...[
                      Text(_attachment!.name),
                      IconButton(
                        tooltip: 'Remove document',
                        onPressed: _busy ? null : _removeAttachment,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : _cancel,
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Save expense'),
      ),
    ],
  );

  Future<void> _pickAttachment() async {
    try {
      final picked = await pickCloudAttachmentForRecord(
        storageFolder: 'expense_documents',
        recordId: _key,
      );
      if (picked == null) return;
      final old = _attachment;
      setState(() => _attachment = picked);
      if (old != null) await deleteCloudAttachment(old.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add expense document: $error')),
        );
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

String _newKey() => List<int>.generate(
  18,
  (_) => Random.secure().nextInt(256),
).map((n) => n.toRadixString(16).padLeft(2, '0')).join();
int _parseMinor(String value) => _parseMinorOrNull(value)!;
int? _parseMinorOrNull(String? value) {
  final match = RegExp(r'^\s*(\d+)(?:\.(\d{1,2}))?\s*$')
      .firstMatch(value ?? '');
  if (match == null) return null;
  final whole = int.tryParse(match.group(1)!);
  if (whole == null || whole < 0) return null;
  final fraction = int.parse((match.group(2) ?? '').padRight(2, '0'));
  final amount = whole * 100 + fraction;
  return amount > 0 ? amount : null;
}

String _money(int minor) => (minor / 100).toStringAsFixed(2);
String _date(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
