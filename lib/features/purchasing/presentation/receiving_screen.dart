import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../../core/widgets/barcode_scanner_dialog.dart';
import '../../../core/widgets/cloud_document_attachment_actions.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../data/purchasing_repository.dart';

class ReceivingScreen extends ConsumerWidget {
  const ReceivingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(body: Center(child: Text('$e'))),
      data: (access) {
        if (access == null ||
            !{
              AppRole.administrator,
              AppRole.manager,
              AppRole.warehouse,
            }.contains(access)) {
          return const Scaffold(
            body: Center(child: Text('Warehouse access is required.')),
          );
        }
        return AppShell(
          title: 'Goods receiving',
          role: access,
          selectedRoute: '/receiving',
          child: _ReceivingList(role: access),
        );
      },
    );
  }
}

class _ReceivingList extends ConsumerWidget {
  const _ReceivingList({required this.role});
  final AppRole role;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(purchaseOrdersProvider);
    final receipts = ref.watch(goodsReceiptsProvider);
    final shipments = ref.watch(shipmentsProvider);
    return orders.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Could not load orders: $e')),
      data: (docs) {
        final open = docs
            .where(
              (doc) => ![
                'Draft',
                'Pending Approval',
                'Cancelled',
                'Received',
                'Completed',
              ].contains(doc.data()['status']),
            )
            .toList();
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              'Receive ordered goods',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Enter accepted, damaged, and missing quantities. Only accepted goods increase available stock.',
            ),
            const SizedBox(height: 20),
            if (open.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No orders are ready for receiving. Place a purchase order first.',
                  ),
                ),
              )
            else
              ...open.map((order) {
                final data = order.data();
                return Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.move_to_inbox_outlined),
                    ),
                    title: Text(
                      '${data['number'] ?? ''} · ${data['supplierName'] ?? ''}',
                    ),
                    subtitle: Text(
                      '${data['status']} · ${(data['items'] as List? ?? const []).length} lines',
                    ),
                    trailing: FilledButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => _ReceiptDialog(
                          order: order,
                          shipments: shipments.asData?.value ?? const [],
                        ),
                      ),
                      child: const Text('Receive'),
                    ),
                  ),
                );
              }),
            const SizedBox(height: 28),
            Text(
              'Receipt history',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            if (receipts.isLoading)
              const Center(child: CircularProgressIndicator())
            else if (receipts.hasError)
              Text('Could not load receipt history: ${receipts.error}')
            else if (receipts.value!.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('Confirmed receipts will appear here.'),
                ),
              )
            else
              ...receipts.value!.map((receipt) {
                final data = receipt.data();
                final receivedAt = data['receivedAt'];
                final date = receivedAt is Timestamp
                    ? receivedAt.toDate().toLocal().toString().substring(0, 16)
                    : '';
                return Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.inventory_2_outlined),
                    ),
                    title: Text(
                      '${data['orderNumber'] ?? 'Purchase order'} · ${data['supplierName'] ?? ''}',
                    ),
                    subtitle: Text(
                      '$date · ${(data['items'] as List? ?? const []).length} lines · ${data['notes'] ?? ''}',
                    ),
                    trailing: CloudDocumentAttachmentActions(
                      documentId: receipt.id,
                      documentIdField: 'receiptId',
                      storageFolder: 'goods_receipt_documents',
                      saveCallable: 'saveGoodsReceiptAttachment',
                      attachmentPath: data['attachmentPath'] as String? ?? '',
                      attachmentName: data['attachmentName'] as String? ?? '',
                      canUpload: {
                        AppRole.administrator,
                        AppRole.manager,
                        AppRole.warehouse,
                      }.contains(role),
                    ),
                  ),
                );
              }),
          ],
        );
      },
    );
  }
}

class _ReceiptDialog extends ConsumerStatefulWidget {
  const _ReceiptDialog({required this.order, required this.shipments});
  final QueryDocumentSnapshot<Map<String, dynamic>> order;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> shipments;
  @override
  ConsumerState<_ReceiptDialog> createState() => _ReceiptDialogState();
}

class _ReceiptDialogState extends ConsumerState<_ReceiptDialog> {
  final _notes = TextEditingController();
  PendingCloudAttachment? _attachment;
  String? _shipmentId;
  late final String _idempotencyKey = _newReceiptId();
  late final List<_ReceiptLineInput> _lines;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    final items = widget.order.data()['items'] as List<dynamic>? ?? const [];
    _lines = items
        .map((item) => _ReceiptLineInput(item as Map<String, dynamic>))
        .toList();
  }

  @override
  void dispose() {
    _notes.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Receive ${widget.order.data()['number']}'),
    content: SizedBox(
      width: 660,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.shipments.any((shipment) {
              final data = shipment.data();
              final orderIds = data['purchaseOrderIds'] as List? ?? const [];
              return orderIds.contains(widget.order.id) &&
                  [
                    'Arrived',
                    'Delivered',
                    'Completed',
                  ].contains(data['status']);
            }))
              DropdownButtonFormField<String>(
                initialValue: _shipmentId ?? '',
                decoration: const InputDecoration(
                  labelText: 'Shipment received against',
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Unlinked / manual receipt'),
                  ),
                  for (final shipment in widget.shipments.where((shipment) {
                    final data = shipment.data();
                    final orderIds =
                        data['purchaseOrderIds'] as List? ?? const [];
                    return orderIds.contains(widget.order.id) &&
                        [
                          'Arrived',
                          'Delivered',
                          'Completed',
                        ].contains(data['status']);
                  }))
                    DropdownMenuItem(
                      value: shipment.id,
                      child: Text(
                        '${shipment.data()['shippingCompany'] ?? 'Shipment'} · ${shipment.data()['trackingNumber'] ?? shipment.id}',
                      ),
                    ),
                ],
                onChanged: (value) => setState(() => _shipmentId = value),
              )
            else
              const Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'No arrived shipment is linked to this order; receipt will be linked to the purchase order.',
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : _scanReceiptItem,
                icon: const Icon(Icons.qr_code_scanner_outlined),
                label: const Text('Scan an item to add one accepted unit'),
              ),
            ),
            for (final line in _lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${line.item['productName'] ?? 'Product'}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      'Remaining ${_remainingForLine(line)} of ${line.item['quantity']}${_shipmentId == null || _shipmentId!.isEmpty ? '' : ' on this shipment'}',
                    ),
                    Row(
                      children: [
                        Expanded(child: _qtyField(line.accepted, 'Accepted')),
                        const SizedBox(width: 8),
                        Expanded(child: _qtyField(line.damaged, 'Damaged')),
                        const SizedBox(width: 8),
                        Expanded(child: _qtyField(line.missing, 'Missing')),
                      ],
                    ),
                  ],
                ),
              ),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Receiving notes'),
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
                          ? 'Add receipt document'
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
    actions: [
      TextButton(
        onPressed: _busy ? null : _cancel,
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
            : const Text('Confirm receipt'),
      ),
    ],
  );

  Widget _qtyField(TextEditingController controller, String label) => TextField(
    controller: controller,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(labelText: label),
  );

  int _remainingForLine(_ReceiptLineInput line) {
    final shipmentId = _shipmentId;
    if (shipmentId != null && shipmentId.isNotEmpty) {
      final shipment = widget.shipments.where((doc) => doc.id == shipmentId);
      if (shipment.isNotEmpty) {
        final byOrder =
            shipment.first.data()['allocationsByOrder'] as Map? ?? const {};
        final allocations = byOrder[widget.order.id] as Map?;
        if (allocations != null) {
          final allocation = allocations[line.item['productId']] as Map?;
          if (allocation == null) return 0;
          final allocated = (allocation['quantity'] as num?)?.toInt() ?? 0;
          final reconciled =
              ((allocation['acceptedQty'] as num?)?.toInt() ?? 0) +
              ((allocation['damagedQty'] as num?)?.toInt() ?? 0) +
              ((allocation['missingQty'] as num?)?.toInt() ?? 0);
          return (allocated - reconciled).clamp(0, allocated);
        }
      }
    }
    var reserved = 0;
    for (final shipment in widget.shipments) {
      final byOrder = shipment.data()['allocationsByOrder'] as Map? ?? const {};
      final allocations = byOrder[widget.order.id] as Map? ?? const {};
      final allocation = allocations[line.item['productId']] as Map?;
      if (allocation == null) continue;
      final allocated = (allocation['quantity'] as num?)?.toInt() ?? 0;
      final reconciled =
          ((allocation['acceptedQty'] as num?)?.toInt() ?? 0) +
          ((allocation['damagedQty'] as num?)?.toInt() ?? 0) +
          ((allocation['missingQty'] as num?)?.toInt() ?? 0);
      reserved += (allocated - reconciled).clamp(0, allocated);
    }
    return (line.remaining - reserved).clamp(0, line.remaining);
  }

  Future<void> _submit() async {
    final parsed = <Map<String, dynamic>>[];
    for (final line in _lines) {
      final accepted = int.tryParse(line.accepted.text) ?? -1;
      final damaged = int.tryParse(line.damaged.text) ?? -1;
      final missing = int.tryParse(line.missing.text) ?? -1;
      final remaining = _remainingForLine(line);
      if ([accepted, damaged, missing].any((value) => value < 0) ||
          accepted + damaged > remaining ||
          missing > remaining - accepted - damaged) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Quantities must be non-negative and within the remaining order quantity.',
            ),
          ),
        );
        return;
      }
      if (accepted + damaged + missing > 0) {
        parsed.add({
          'productId': line.item['productId'],
          'acceptedQty': accepted,
          'damagedQty': damaged,
          'missingQty': missing,
        });
      }
    }
    if (parsed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a received, damaged, or missing quantity.'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ref.read(purchasingRepositoryProvider).receiveGoods({
        'purchaseOrderId': widget.order.id,
        'idempotencyKey': _idempotencyKey,
        'items': parsed,
        'notes': _notes.text,
        if (_shipmentId != null && _shipmentId!.isNotEmpty)
          'shipmentId': _shipmentId,
        'attachmentPath': _attachment?.path ?? '',
        'attachmentName': _attachment?.name ?? '',
      });
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result['duplicate'] == true
                ? 'This receipt was already recorded.'
                : 'Receipt confirmed. Inventory updated once.',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not receive goods: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAttachment() async {
    try {
      final picked = await pickCloudAttachmentForRecord(
        storageFolder: 'goods_receipt_documents',
        recordId: _idempotencyKey,
      );
      if (picked == null) return;
      final old = _attachment;
      setState(() => _attachment = picked);
      if (old != null) await deleteCloudAttachment(old.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add receipt document: $error')),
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

  Future<void> _scanReceiptItem() async {
    final code = await showBarcodeScanner(context);
    if (code == null || !mounted) return;
    final line = _lines.where((line) {
      return line.item['barcode'] == code ||
          line.item['sku'] == code ||
          line.item['productId'] == code;
    }).firstOrNull;
    if (line == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Scanned product is not on this order.')),
      );
      return;
    }
    final accepted = int.tryParse(line.accepted.text) ?? 0;
    final damaged = int.tryParse(line.damaged.text) ?? 0;
    if (accepted + damaged >= _remainingForLine(line)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This order line has no remaining quantity.'),
        ),
      );
      return;
    }
    setState(() => line.accepted.text = '${accepted + 1}');
  }
}

class _ReceiptLineInput {
  _ReceiptLineInput(this.item) {
    accepted = TextEditingController(text: '0');
    damaged = TextEditingController(text: '0');
    missing = TextEditingController(text: '0');
  }
  final Map<String, dynamic> item;
  late final TextEditingController accepted, damaged, missing;
  int get remaining =>
      ((item['quantity'] as num).toInt() -
              (item['receivedQty'] as num? ?? 0).toInt())
          .clamp(0, 0x7fffffff);
  void dispose() {
    accepted.dispose();
    damaged.dispose();
    missing.dispose();
  }
}

String _newReceiptId() {
  final random = Random.secure();
  return '${DateTime.now().microsecondsSinceEpoch}-${List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join()}';
}
