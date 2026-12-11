import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../data/purchasing_repository.dart';

class ShipmentsScreen extends ConsumerWidget {
  const ShipmentsScreen({super.key});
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
          title: 'Shipments',
          role: access,
          selectedRoute: '/shipments',
          child: _ShipmentList(role: access),
        );
      },
    );
  }
}

class _ShipmentList extends ConsumerWidget {
  const _ShipmentList({required this.role});
  final AppRole role;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shipments = ref.watch(shipmentsProvider);
    final orders = ref.watch(purchaseOrdersProvider);
    return shipments.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Could not load shipments: $e')),
      data: (docs) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'China shipments',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const Text(
                    'Group purchase orders by supplier and track their import progress.',
                  ),
                ],
              ),
              if (role != AppRole.warehouse)
                FilledButton.icon(
                  onPressed: () => _createShipment(context, ref),
                  icon: const Icon(Icons.add),
                  label: const Text('New shipment'),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (docs.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No shipments yet.'),
              ),
            )
          else
            ...docs.map(
              (doc) => _ShipmentCard(
                doc: doc,
                role: role,
                orders: orders.asData?.value ?? const [],
              ),
            ),
          if (orders.hasError)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('Purchase order data unavailable: ${orders.error}'),
            ),
        ],
      ),
    );
  }
}

class _ShipmentCard extends ConsumerWidget {
  const _ShipmentCard({
    required this.doc,
    required this.role,
    required this.orders,
  });
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final AppRole role;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> orders;
  static const progression = {
    'Preparing': 'Ready for Dispatch',
    'Ready for Dispatch': 'Dispatched',
    'Dispatched': 'In Transit',
    'In Transit': 'Customs Clearance',
    'Customs Clearance': 'Arrived',
    'Arrived': 'Delivered',
    'Delivered': 'Completed',
  };
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = doc.data();
    final status = data['status'] as String? ?? 'Preparing';
    final next = progression[status];
    final orderIds = data['purchaseOrderIds'] as List? ?? const [];
    final allocationData = data['allocationsByOrder'] as Map? ?? const {};
    final allocationRows = <Widget>[];
    for (final orderId in orderIds.whereType<String>()) {
      final matchingOrders = orders.where((item) => item.id == orderId);
      final orderData = matchingOrders.isEmpty
          ? null
          : matchingOrders.first.data();
      final lineAllocations = allocationData[orderId] as Map? ?? const {};
      for (final entry in lineAllocations.entries) {
        final productId = entry.key as String;
        final allocation = entry.value as Map;
        final matchingLines = (orderData?['items'] as List? ?? const [])
            .whereType<Map>()
            .where((item) => item['productId'] == productId);
        final line = matchingLines.isEmpty ? null : matchingLines.first;
        final allocated = (allocation['quantity'] as num?)?.toInt() ?? 0;
        final resolved =
            ((allocation['acceptedQty'] as num?)?.toInt() ?? 0) +
            ((allocation['damagedQty'] as num?)?.toInt() ?? 0) +
            ((allocation['missingQty'] as num?)?.toInt() ?? 0);
        allocationRows.add(
          ListTile(
            dense: true,
            leading: const Icon(Icons.inventory_2_outlined, size: 18),
            title: Text(
              '${orderData?['number'] ?? orderId} · ${line?['productName'] ?? line?['sku'] ?? productId}',
            ),
            subtitle: Text('Allocated $allocated · Reconciled $resolved'),
          ),
        );
      }
    }
    final history = (data['statusHistory'] as List? ?? const [])
        .whereType<Map>()
        .toList()
        .reversed;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.local_shipping_outlined),
            ),
            title: Text(
              '${data['supplierName'] ?? 'Supplier'} · ${data['shippingCompany'] ?? ''}',
            ),
            subtitle: Text(
              '$status · ${data['shippingMethod'] ?? ''} · ${data['trackingNumber'] ?? 'No tracking number'}\n${orderIds.length} purchase orders · ETA ${_dateLabel(data['estimatedArrivalDate'])}${_dateLabel(data['actualArrivalDate']).isEmpty ? '' : ' · Arrived ${_dateLabel(data['actualArrivalDate'])}'}',
            ),
            isThreeLine: true,
          ),
          if (next != null && role != AppRole.warehouse)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  onPressed: () async {
                    try {
                      await ref
                          .read(purchasingRepositoryProvider)
                          .updateShipment(doc.id, next);
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Could not update shipment: $e'),
                          ),
                        );
                      }
                    }
                  },
                  child: Text('Mark $next'),
                ),
              ),
            ),
          ExpansionTile(
            title: const Text('Shipment allocations and timeline'),
            children: [
              if (allocationRows.isEmpty)
                const ListTile(
                  dense: true,
                  title: Text('No line allocations on this legacy shipment.'),
                )
              else
                ...allocationRows,
              const Divider(height: 1),
              if (history.isEmpty)
                ListTile(dense: true, title: Text('Current status: $status'))
              else
                for (final step in history)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.circle, size: 10),
                    title: Text(step['status']?.toString() ?? 'Status'),
                    subtitle: Text(_dateLabel(step['changedAt'])),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

String _dateLabel(Object? value) {
  final date = switch (value) {
    Timestamp timestamp => timestamp.toDate(),
    DateTime dateTime => dateTime,
    _ => null,
  };
  return date == null ? '' : DateFormat.yMMMd().format(date.toLocal());
}

Future<void> _createShipment(BuildContext context, WidgetRef ref) async {
  final docs =
      ref.read(purchaseOrdersProvider).asData?.value ??
      <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  final shipments =
      ref.read(shipmentsProvider).asData?.value ??
      <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  if (docs.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Create and place a purchase order first.')),
    );
    return;
  }
  final result = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _ShipmentForm(orders: docs, shipments: shipments),
  );
  if (result == null) return;
  try {
    await ref.read(purchasingRepositoryProvider).createShipment(result);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Shipment created.')));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not create shipment: $e')));
    }
  }
}

class _ShipmentForm extends StatefulWidget {
  const _ShipmentForm({required this.orders, required this.shipments});
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> orders;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> shipments;
  @override
  State<_ShipmentForm> createState() => _ShipmentFormState();
}

class _ShipmentFormState extends State<_ShipmentForm> {
  final _company = TextEditingController();
  final _tracking = TextEditingController();
  final _form = GlobalKey<FormState>();
  final Set<String> _selected = {};
  final Map<String, TextEditingController> _quantities = {};
  DateTime? _departureDate;
  DateTime? _estimatedArrivalDate;
  String _method = 'Express';
  @override
  void dispose() {
    _company.dispose();
    _tracking.dispose();
    for (final controller in _quantities.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final eligible = widget.orders
        .where(
          (doc) => [
            'Ordered',
            'Preparing',
            'Shipped',
            'In Transit',
            'Partially Received',
          ].contains(doc.data()['status']),
        )
        .toList();
    return AlertDialog(
      title: const Text('Create shipment'),
      content: SizedBox(
        width: 540,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _company,
                  decoration: const InputDecoration(
                    labelText: 'Shipping company',
                  ),
                  validator: (v) => v == null || v.trim().isEmpty
                      ? 'Enter the shipping company.'
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _method,
                  decoration: const InputDecoration(labelText: 'Method'),
                  items: ['Air', 'Sea', 'Express', 'Other']
                      .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _method = v);
                  },
                ),
                TextField(
                  controller: _tracking,
                  decoration: const InputDecoration(
                    labelText: 'Tracking number',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _pickDate(estimatedArrival: false),
                      icon: const Icon(Icons.event_outlined),
                      label: Text(
                        _departureDate == null
                            ? 'Departure date'
                            : 'Departs ${_dateLabel(_departureDate)}',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _pickDate(estimatedArrival: true),
                      icon: const Icon(Icons.event_available_outlined),
                      label: Text(
                        _estimatedArrivalDate == null
                            ? 'Estimated arrival'
                            : 'Arrives ${_dateLabel(_estimatedArrivalDate)}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Orders from one supplier'),
                ),
                for (final doc in eligible) ...[
                  CheckboxListTile(
                    dense: true,
                    value: _selected.contains(doc.id),
                    title: Text(
                      '${doc.data()['number']} · ${doc.data()['supplierName']}',
                    ),
                    subtitle: Text(doc.data()['status'] as String? ?? ''),
                    onChanged: (value) {
                      final selectedOrders = widget.orders.where(
                        (order) => _selected.contains(order.id),
                      );
                      if (value == true &&
                          selectedOrders.isNotEmpty &&
                          selectedOrders.first.data()['supplierId'] !=
                              doc.data()['supplierId']) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'A shipment can contain purchase orders from one supplier.',
                            ),
                          ),
                        );
                        return;
                      }
                      setState(() {
                        if (value == true) {
                          _selected.add(doc.id);
                        } else {
                          _selected.remove(doc.id);
                        }
                      });
                    },
                  ),
                  if (_selected.contains(doc.id)) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Allocate from ${doc.data()['number']}',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                    ),
                    for (final rawLine
                        in doc.data()['items'] as List? ?? const [])
                      _allocationField(doc, rawLine as Map<String, dynamic>),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Create shipment')),
      ],
    );
  }

  String _allocationKey(String orderId, String productId) =>
      '$orderId::$productId';

  Future<void> _pickDate({required bool estimatedArrival}) async {
    final initial = estimatedArrival
        ? _estimatedArrivalDate ?? _departureDate ?? DateTime.now()
        : _departureDate ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    setState(() {
      if (estimatedArrival) {
        _estimatedArrivalDate = date;
      } else {
        _departureDate = date;
      }
    });
  }

  int _maxAllocatable(
    QueryDocumentSnapshot<Map<String, dynamic>> order,
    Map<String, dynamic> line,
  ) {
    final remaining =
        ((line['quantity'] as num?)?.toInt() ?? 0) -
        ((line['receivedQty'] as num?)?.toInt() ?? 0);
    var alreadyAllocated = 0;
    for (final shipment in widget.shipments) {
      final byOrder = shipment.data()['allocationsByOrder'] as Map? ?? const {};
      final orderAllocations = byOrder[order.id] as Map? ?? const {};
      final allocation = orderAllocations[line['productId']] as Map?;
      if (allocation == null) continue;
      final quantity = (allocation['quantity'] as num?)?.toInt() ?? 0;
      final resolved =
          ((allocation['acceptedQty'] as num?)?.toInt() ?? 0) +
          ((allocation['damagedQty'] as num?)?.toInt() ?? 0) +
          ((allocation['missingQty'] as num?)?.toInt() ?? 0);
      alreadyAllocated += (quantity - resolved).clamp(0, quantity);
    }
    return (remaining - alreadyAllocated).clamp(0, remaining);
  }

  Widget _allocationField(
    QueryDocumentSnapshot<Map<String, dynamic>> order,
    Map<String, dynamic> line,
  ) {
    final productId = line['productId'] as String;
    final controller = _quantities.putIfAbsent(
      _allocationKey(order.id, productId),
      TextEditingController.new,
    );
    final maximum = _maxAllocatable(order, line);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: Text('${line['productName'] ?? line['sku']} · max $maximum'),
          ),
          SizedBox(
            width: 120,
            child: TextField(
              controller: controller,
              enabled: maximum > 0,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Ship qty',
                hintText: maximum > 0 ? '0–$maximum' : 'No quantity left',
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _submit() {
    if (!_form.currentState!.validate() || _selected.isEmpty) return;
    if (_departureDate != null &&
        _estimatedArrivalDate != null &&
        _estimatedArrivalDate!.isBefore(_departureDate!)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Estimated arrival cannot be before departure.'),
        ),
      );
      return;
    }
    final eligible = widget.orders.where((doc) => _selected.contains(doc.id));
    final allocations = <Map<String, dynamic>>[];
    for (final order in eligible) {
      var hasAllocation = false;
      for (final rawLine in order.data()['items'] as List? ?? const []) {
        final line = rawLine as Map<String, dynamic>;
        final controller =
            _quantities[_allocationKey(order.id, line['productId'] as String)];
        final quantity = int.tryParse(controller?.text.trim() ?? '') ?? 0;
        if (quantity == 0) continue;
        final maximum = _maxAllocatable(order, line);
        if (quantity < 0 || quantity > maximum) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Quantity for ${line['productName'] ?? line['sku']} must be between 1 and $maximum.',
              ),
            ),
          );
          return;
        }
        hasAllocation = true;
        allocations.add({
          'purchaseOrderId': order.id,
          'productId': line['productId'],
          'quantity': quantity,
        });
      }
      if (!hasAllocation) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Allocate at least one product from ${order.data()['number']}.',
            ),
          ),
        );
        return;
      }
    }
    Navigator.pop(context, {
      'purchaseOrderIds': _selected.toList(),
      'allocations': allocations,
      'shippingCompany': _company.text.trim(),
      'trackingNumber': _tracking.text.trim(),
      'shippingMethod': _method,
      if (_departureDate != null)
        'departureDate': _departureDate!.toIso8601String(),
      if (_estimatedArrivalDate != null)
        'estimatedArrivalDate': _estimatedArrivalDate!.toIso8601String(),
      'shippingCostMinor': 0,
      'customsMinor': 0,
      'insuranceMinor': 0,
      'otherExpensesMinor': 0,
    });
  }
}
