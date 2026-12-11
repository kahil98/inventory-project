import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/transaction_math.dart';

final purchasingRepositoryProvider = Provider(
  (ref) => PurchasingRepository(FirebaseFirestore.instance),
);

final purchaseOrdersProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('purchase_orders')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

final shipmentsProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('shipments')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

final goodsReceiptsProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('goods_receipts')
          .orderBy('receivedAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

final supplierPaymentsProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('supplier_payments')
          .orderBy('paymentDate', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

final supplierRefundsProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('supplier_refunds')
          .orderBy('refundedAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

class PurchasingRepository {
  const PurchasingRepository(this._firestore);
  final FirebaseFirestore _firestore;

  Future<Map<String, dynamic>> createPurchaseOrder(
    Map<String, dynamic> input,
  ) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to record a purchase.');
    final supplierId = _requiredText(input['supplierId'], 'Supplier');
    final currency = _requiredText(input['currency'], 'Currency').toUpperCase();
    if (!const {'USD', 'CNY', 'EUR', 'LBP'}.contains(currency)) {
      throw ArgumentError('Currency is unsupported.');
    }
    final exchangeRateMicros = transactionInteger(
      input['exchangeRateMicros'],
      'Exchange rate',
      minimum: 1,
      maximum: 1_000_000_000,
    );
    final rawItems = _parseLines(input['items']);
    final productIds = <String>{};
    for (final line in rawItems) {
      if (!productIds.add(line['productId'] as String)) {
        throw ArgumentError('Each product can appear only once per purchase.');
      }
    }

    final expenses = <String, int>{
      'shippingMinor': transactionInteger(
        input['shippingMinor'] ?? 0,
        'Shipping',
        maximum: 1_000_000_000,
      ),
      'insuranceMinor': transactionInteger(
        input['insuranceMinor'] ?? 0,
        'Insurance',
        maximum: 1_000_000_000,
      ),
      'customsMinor': transactionInteger(
        input['customsMinor'] ?? 0,
        'Customs',
        maximum: 1_000_000_000,
      ),
      'otherExpensesMinor': transactionInteger(
        input['otherExpensesMinor'] ?? 0,
        'Other expenses',
        maximum: 1_000_000_000,
      ),
    };
    final additionalCostMinor = transactionSumMinor(
      expenses.values,
      'Additional purchase costs',
    );
    final orderRef = _firestore.collection('purchase_orders').doc();
    final receiptRef = _firestore.collection('goods_receipts').doc(orderRef.id);
    final stockTransactionRef = _firestore
        .collection('stock_transactions')
        .doc(orderRef.id);
    final supplierRef = _firestore.collection('suppliers').doc(supplierId);
    final settingsRef = _firestore
        .collection('settings')
        .doc('business_profile');
    final productRefs = rawItems
        .map(
          (line) => _firestore
              .collection('products')
              .doc(line['productId'] as String),
        )
        .toList();
    final balanceRefs = rawItems
        .map(
          (line) => _firestore
              .collection('inventory_balances')
              .doc('default_${line['productId']}'),
        )
        .toList();

    return _firestore.runTransaction((transaction) async {
      final supplierSnapshot = await transaction.get(supplierRef);
      final settingsSnapshot = await transaction.get(settingsRef);
      final products = <DocumentSnapshot<Map<String, dynamic>>>[];
      final balances = <DocumentSnapshot<Map<String, dynamic>>>[];
      for (final ref in productRefs) {
        products.add(await transaction.get(ref));
      }
      for (final ref in balanceRefs) {
        balances.add(await transaction.get(ref));
      }
      if (!supplierSnapshot.exists ||
          supplierSnapshot.data()?['active'] == false) {
        throw StateError('Supplier is missing or archived.');
      }
      final settings = settingsSnapshot.data() ?? const <String, dynamic>{};
      final defaultTaxRateBps = transactionInteger(
        settings['defaultTaxRateBps'] ?? 0,
        'Default tax rate',
        maximum: 100000,
      );
      final lines = <Map<String, dynamic>>[];
      for (var index = 0; index < rawItems.length; index++) {
        final productSnapshot = products[index];
        final product = productSnapshot.data();
        if (!productSnapshot.exists || product?['active'] == false) {
          throw StateError('An order product is missing or archived.');
        }
        final raw = rawItems[index];
        final quantity = raw['quantity'] as int;
        final unitPriceMinor = raw['unitPriceMinor'] as int;
        final discountMinor = raw['discountMinor'] as int;
        final grossMinor = transactionLineTotal(quantity, unitPriceMinor, 0, 0);
        if (discountMinor > grossMinor) {
          throw ArgumentError('A purchase discount exceeds its line subtotal.');
        }
        final taxMinor =
            raw['taxMinor'] as int? ??
            transactionTaxMinor(grossMinor - discountMinor, defaultTaxRateBps);
        final totalMinor = transactionLineTotal(
          quantity,
          unitPriceMinor,
          discountMinor,
          taxMinor,
        );
        lines.add({
          'productId': raw['productId'],
          'productName': product?['name'] ?? 'Product',
          'barcode': product?['barcode'] ?? '',
          'quantity': quantity,
          'receivedQty': quantity,
          'damagedQty': 0,
          'missingQty': 0,
          'unitPriceMinor': unitPriceMinor,
          'discountMinor': discountMinor,
          'taxMinor': taxMinor,
          'grossMinor': grossMinor,
          'totalMinor': totalMinor,
        });
      }
      final subtotalMinor = transactionSumMinor(
        lines.map((line) => line['grossMinor'] as int),
        'Purchase subtotal',
      );
      final discountMinor = transactionSumMinor(
        lines.map((line) => line['discountMinor'] as int),
        'Purchase discount',
      );
      final taxMinor = transactionSumMinor(
        lines.map((line) => line['taxMinor'] as int),
        'Purchase tax',
      );
      final totalMinor = transactionSumMinor([
        subtotalMinor - discountMinor,
        taxMinor,
        additionalCostMinor,
      ], 'Purchase total');
      final allocatedCosts = allocateTransactionCost(
        additionalCostMinor,
        lines.map((line) => line['grossMinor'] as int).toList(),
      );
      final purchasedItems = <Map<String, dynamic>>[];
      final stockItems = <Map<String, dynamic>>[];
      for (var index = 0; index < lines.length; index++) {
        final line = lines[index];
        final quantity = line['quantity'] as int;
        final lineTotal = line['totalMinor'] as int;
        final landedCost = transactionConvertMinor(
          lineTotal + allocatedCosts[index],
          exchangeRateMicros,
        );
        final landedUnitCost = (landedCost + quantity ~/ 2) ~/ quantity;
        final balanceSnapshot = balances[index];
        final balance = balanceSnapshot.data() ?? const <String, dynamic>{};
        final previous = transactionInteger(
          balance['onHand'] ?? 0,
          'Current stock',
        );
        final reserved = transactionInteger(
          balance['reserved'] ?? 0,
          'Reserved stock',
        );
        final oldAverage = transactionInteger(
          balance['averageCostMinor'] ?? 0,
          'Current average cost',
        );
        final after = previous + quantity;
        if (after > 9007199254740991) {
          throw ArgumentError('Stock quantity exceeds supported precision.');
        }
        final averageCost = transactionWeightedAverageCost(
          previous,
          oldAverage,
          quantity,
          landedUnitCost,
        );
        final inventoryValue = BigInt.from(after) * BigInt.from(averageCost);
        if (inventoryValue > BigInt.from(9007199254740991)) {
          throw ArgumentError('Inventory value exceeds supported precision.');
        }
        final movementId = '${orderRef.id}_$index';
        purchasedItems.add({
          ...line,
          'itemIndex': index,
          'allocatedImportCostMinor': allocatedCosts[index],
          'landedUnitCostBaseMinor': landedUnitCost,
        });
        stockItems.add({
          'productId': line['productId'],
          'previousQuantity': previous,
          'quantityChanged': quantity,
          'newQuantity': after,
          'unitCostMinor': landedUnitCost,
          'itemIndex': index,
          'movementId': movementId,
        });
        transaction.set(balanceRefs[index], {
          'productId': line['productId'],
          'warehouseId': 'default',
          'onHand': after,
          'reserved': reserved,
          'averageCostMinor': averageCost,
          'inventoryValueMinor': inventoryValue.toInt(),
          'currency': 'USD',
          'lastStockTransactionId': orderRef.id,
          'lastStockTransactionItemIndex': index,
          'updatedBy': user.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        transaction.set(
          _firestore.collection('stock_movements').doc(movementId),
          {
            'productId': line['productId'],
            'warehouseId': 'default',
            'type': 'goods_receipt',
            'previousQuantity': previous,
            'quantityChanged': quantity,
            'newQuantity': after,
            'unitCostMinor': landedUnitCost,
            'currency': 'USD',
            'purchaseOrderId': orderRef.id,
            'goodsReceiptId': orderRef.id,
            'stockTransactionId': orderRef.id,
            'itemIndex': index,
            'userId': user.uid,
            'createdBy': user.uid,
            'reason': 'Purchase recorded',
            'createdAt': FieldValue.serverTimestamp(),
          },
        );
      }
      final year = DateTime.now().toUtc().year;
      final prefix = _numberPrefix(settings['purchaseOrderNumberPrefix'], 'PO');
      final orderNumber =
          '$prefix-$year-${orderRef.id.substring(0, 8).toUpperCase()}';
      final now = FieldValue.serverTimestamp();
      final order = <String, dynamic>{
        'number': orderNumber,
        'supplierId': supplierId,
        'supplierName': supplierSnapshot.data()?['name'] ?? 'Supplier',
        'orderDate': now,
        'receivedAt': now,
        'paymentDueDate': _optionalDate(input['paymentDueDate']),
        'expectedDeliveryDate': _optionalDate(input['expectedDeliveryDate']),
        'currency': currency,
        'exchangeRateMicros': exchangeRateMicros,
        'baseCurrency': 'USD',
        'paymentTerms': _optionalText(input['paymentTerms'], 300),
        'shippingMethod': _optionalText(input['shippingMethod'], 80),
        'trackingNumber': '',
        'shippingCompany': '',
        'status': 'Received',
        'paymentStatus': 'Unpaid',
        'items': purchasedItems,
        'subtotalMinor': subtotalMinor,
        'discountMinor': discountMinor,
        'taxMinor': taxMinor,
        ...expenses,
        'totalMinor': totalMinor,
        'amountPaidMinor': 0,
        'remainingMinor': totalMinor,
        'shipmentIds': <String>[],
        'notes': _optionalText(input['notes'], 4000),
        'stockTransactionId': orderRef.id,
        'createdBy': user.uid,
        'createdAt': now,
        'receivedBy': user.uid,
        'updatedBy': user.uid,
        'updatedAt': now,
      };
      transaction.set(orderRef, order);
      transaction.set(stockTransactionRef, {
        'type': 'purchase',
        'parentId': orderRef.id,
        'warehouseId': 'default',
        'items': stockItems,
        'createdBy': user.uid,
        'createdAt': now,
      });
      transaction.set(receiptRef, {
        'purchaseOrderId': orderRef.id,
        'orderNumber': orderNumber,
        'supplierId': supplierId,
        'supplierName': supplierSnapshot.data()?['name'] ?? 'Supplier',
        'warehouseId': 'default',
        'items': [
          for (final line in purchasedItems)
            {
              'productId': line['productId'],
              'acceptedQty': line['quantity'],
              'damagedQty': 0,
              'missingQty': 0,
            },
        ],
        'receivedBy': user.uid,
        'receivedAt': now,
        'createdAt': now,
      });
      return {
        'id': orderRef.id,
        'number': orderNumber,
        'totalMinor': totalMinor,
      };
    });
  }

  Future<Map<String, dynamic>> updateDraft(Map<String, dynamic> data) async {
    throw StateError(
      'Purchases are recorded as received. Duplicate the entry to correct it.',
    );
  }

  Future<void> updateOrderStatus(String orderId, String status) async {
    throw StateError('A recorded purchase cannot change its stock status.');
  }

  Future<void> recordPayment({
    required String orderId,
    required int amountMinor,
    required String paymentMethod,
    required String idempotencyKey,
    String reference = '',
    String notes = '',
    String attachmentPath = '',
    String attachmentName = '',
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to record a payment.');
    final orderRef = _firestore.collection('purchase_orders').doc(orderId);
    final paymentRef = _firestore
        .collection('supplier_payments')
        .doc(idempotencyKey);
    await _firestore.runTransaction((transaction) async {
      final prior = await transaction.get(paymentRef);
      if (prior.exists) {
        if (prior.data()?['purchaseOrderId'] != orderId ||
            prior.data()?['amountMinor'] != amountMinor) {
          throw StateError('This payment reference was used already.');
        }
        return;
      }
      final snapshot = await transaction.get(orderRef);
      final order = snapshot.data();
      if (!snapshot.exists || order == null) {
        throw StateError('Purchase was not found.');
      }
      final total = transactionInteger(order['totalMinor'], 'Purchase total');
      final paid = transactionInteger(
        order['amountPaidMinor'] ?? 0,
        'Paid amount',
      );
      if (amountMinor < 1 || amountMinor > total - paid) {
        throw ArgumentError('Payment must be within the outstanding balance.');
      }
      final nextPaid = paid + amountMinor;
      final now = FieldValue.serverTimestamp();
      transaction.set(paymentRef, {
        'purchaseOrderId': orderId,
        'orderNumber': order['number'] ?? orderId,
        'supplierId': order['supplierId'],
        'supplierName': order['supplierName'] ?? '',
        'amountMinor': amountMinor,
        'currency': order['currency'] ?? 'USD',
        'exchangeRateMicros': order['exchangeRateMicros'] ?? 1_000_000,
        'paymentMethod': _requiredText(paymentMethod, 'Payment method'),
        'reference': _optionalText(reference, 120),
        'notes': _optionalText(notes, 2000),
        'paymentDate': now,
        'createdBy': user.uid,
        'createdAt': now,
      });
      transaction.update(orderRef, {
        'amountPaidMinor': nextPaid,
        'remainingMinor': total - nextPaid,
        'paymentStatus': nextPaid == total ? 'Paid' : 'Partially Paid',
        'lastPaymentId': idempotencyKey,
        'updatedBy': user.uid,
        'updatedAt': now,
      });
    });
  }

  Future<void> recordRefund({
    required String orderId,
    required int amountMinor,
    required String paymentMethod,
    required String idempotencyKey,
    String reference = '',
    String notes = '',
  }) async {
    throw StateError(
      'Supplier refunds are not part of the simple free-plan flow.',
    );
  }

  Future<void> createShipment(Map<String, dynamic> data) async {
    throw StateError(
      'Shipment tracking is not part of the simple free-plan flow.',
    );
  }

  Future<void> updateShipment(String shipmentId, String status) async {
    throw StateError(
      'Shipment tracking is not part of the simple free-plan flow.',
    );
  }

  Future<Map<String, dynamic>> receiveGoods(Map<String, dynamic> data) async {
    throw StateError(
      'Stock is updated as soon as you record the purchase. No separate receipt is needed.',
    );
  }
}

List<Map<String, dynamic>> _parseLines(Object? value) {
  if (value is! List || value.isEmpty || value.length > 6) {
    throw ArgumentError('Add between one and six products.');
  }
  return [
    for (final item in value)
      if (item is Map)
        {
          'productId': _requiredText(item['productId'], 'Product'),
          'quantity': transactionInteger(
            item['quantity'],
            'Quantity',
            minimum: 1,
            maximum: 1_000_000,
          ),
          'unitPriceMinor': transactionInteger(
            item['unitPriceMinor'],
            'Unit price',
            maximum: 1_000_000_000,
          ),
          'discountMinor': transactionInteger(
            item['discountMinor'] ?? 0,
            'Discount',
            maximum: 1_000_000_000,
          ),
          'taxMinor': item['taxMinor'] == null
              ? null
              : transactionInteger(
                  item['taxMinor'],
                  'Tax',
                  maximum: 1_000_000_000,
                ),
        }
      else
        throw ArgumentError('Purchase line is invalid.'),
  ];
}

String _requiredText(Object? value, String label) {
  if (value is! String || value.trim().isEmpty || value.length > 500) {
    throw ArgumentError('$label is required.');
  }
  return value.trim();
}

String _optionalText(Object? value, int maxLength) {
  if (value is! String) return '';
  final text = value.trim();
  return text.length > maxLength ? text.substring(0, maxLength) : text;
}

String _numberPrefix(Object? value, String fallback) =>
    value is String && RegExp(r'^[A-Z0-9_-]{1,12}$').hasMatch(value)
    ? value
    : fallback;

DateTime? _optionalDate(Object? value) {
  if (value == null || value == '') return null;
  if (value is! String) throw ArgumentError('Date is invalid.');
  final parsed = DateTime.tryParse(value);
  if (parsed == null) throw ArgumentError('Date is invalid.');
  return parsed;
}
