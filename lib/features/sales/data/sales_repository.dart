import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/transaction_math.dart';

final salesRepositoryProvider = Provider(
  (ref) => SalesRepository(FirebaseFirestore.instance),
);

final salesInvoicesProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('sales_invoices')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

final customerPaymentsProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('customer_payments')
          .orderBy('paymentDate', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

final customerRefundsProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('customer_refunds')
          .orderBy('refundedAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

class SalesRepository {
  const SalesRepository(this._firestore);
  final FirebaseFirestore _firestore;

  Future<Map<String, dynamic>> createInvoice(Map<String, dynamic> input) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to record a sale.');
    final customerId =
        input['customerId'] is String &&
            (input['customerId'] as String).isNotEmpty
        ? input['customerId'] as String
        : null;
    final warehouseId = _requiredText(
      input['warehouseId'] ?? 'default',
      'Warehouse',
    );
    if (warehouseId != 'default') {
      throw ArgumentError('Use the main warehouse for purchases and sales.');
    }
    final currency = _requiredText(input['currency'], 'Currency').toUpperCase();
    if (!const {'USD', 'CNY', 'EUR', 'LBP'}.contains(currency)) {
      throw ArgumentError('Currency is unsupported.');
    }
    final exchangeRateMicros = transactionInteger(
      input['exchangeRateMicros'] ?? 1_000_000,
      'Exchange rate',
      minimum: 1,
      maximum: 1_000_000_000,
    );
    final items = _parseSalesLines(input['items']);
    final productIds = <String>{};
    for (final line in items) {
      if (!productIds.add(line['productId'] as String)) {
        throw ArgumentError('Each product can appear only once per sale.');
      }
    }
    final additionalChargesMinor = transactionInteger(
      input['additionalChargesMinor'] ?? 0,
      'Additional charges',
      maximum: 1_000_000_000,
    );
    final invoiceRef = _firestore.collection('sales_invoices').doc();
    final customerRef = customerId == null
        ? null
        : _firestore.collection('customers').doc(customerId);
    final userProfileRef = _firestore.collection('users').doc(user.uid);
    final settingsRef = _firestore
        .collection('settings')
        .doc('business_profile');
    final productRefs = items
        .map(
          (line) => _firestore
              .collection('products')
              .doc(line['productId'] as String),
        )
        .toList();

    return _firestore.runTransaction((transaction) async {
      final customerSnapshot = customerRef == null
          ? null
          : await transaction.get(customerRef);
      final settingsSnapshot = await transaction.get(settingsRef);
      final userProfileSnapshot = await transaction.get(userProfileRef);
      final products = <DocumentSnapshot<Map<String, dynamic>>>[];
      for (final ref in productRefs) {
        products.add(await transaction.get(ref));
      }
      final customer = customerSnapshot?.data();
      if (customerId != null &&
          (customerSnapshot?.exists != true || customer?['active'] == false)) {
        throw StateError('Customer is missing or archived.');
      }
      if (customerId != null && (customer?['currency'] ?? 'USD') != currency) {
        throw StateError('Invoice currency must match the customer currency.');
      }
      final settings = settingsSnapshot.data() ?? const <String, dynamic>{};
      final defaultTaxRateBps = transactionInteger(
        settings['defaultTaxRateBps'] ?? 0,
        'Default tax rate',
        maximum: 100000,
      );
      final invoiceItems = <Map<String, dynamic>>[];
      for (var index = 0; index < items.length; index++) {
        final productSnapshot = products[index];
        final product = productSnapshot.data();
        if (!productSnapshot.exists || product?['active'] == false) {
          throw StateError('An invoice product is missing or archived.');
        }
        final raw = items[index];
        final productCurrency = product?['sellingCurrency'] ?? 'USD';
        if (productCurrency != currency) {
          throw StateError(
            '${product?['name'] ?? 'Product'} is priced in $productCurrency.',
          );
        }
        final catalogPrice = transactionInteger(
          product?['sellingPriceMinor'] ?? 0,
          'Catalog price',
          maximum: 1_000_000_000,
        );
        final role = userProfileSnapshot.data()?['role'];
        final canOverridePrice = role == 'administrator' || role == 'manager';
        final unitPriceMinor =
            raw['requestedPriceMinor'] == null || !canOverridePrice
            ? catalogPrice
            : raw['requestedPriceMinor'] as int;
        final quantity = raw['quantity'] as int;
        final discountMinor = raw['discountMinor'] as int;
        final subtotalMinor = transactionLineTotal(
          quantity,
          unitPriceMinor,
          0,
          0,
        );
        if (discountMinor > subtotalMinor) {
          throw ArgumentError('A discount exceeds its sale line subtotal.');
        }
        final taxMinor =
            raw['taxMinor'] as int? ??
            transactionTaxMinor(
              subtotalMinor - discountMinor,
              defaultTaxRateBps,
            );
        final totalMinor = transactionLineTotal(
          quantity,
          unitPriceMinor,
          discountMinor,
          taxMinor,
        );
        invoiceItems.add({
          'productId': raw['productId'],
          'productName': product?['name'] ?? 'Product',
          'barcode': product?['barcode'] ?? '',
          'quantity': quantity,
          'unitPriceMinor': unitPriceMinor,
          'discountMinor': discountMinor,
          'taxMinor': taxMinor,
          'subtotalMinor': subtotalMinor,
          'totalMinor': totalMinor,
        });
      }
      final subtotalMinor = transactionSumMinor(
        invoiceItems.map((line) => line['subtotalMinor'] as int),
        'Invoice subtotal',
      );
      final discountMinor = transactionSumMinor(
        invoiceItems.map((line) => line['discountMinor'] as int),
        'Invoice discount',
      );
      final taxMinor = transactionSumMinor(
        invoiceItems.map((line) => line['taxMinor'] as int),
        'Invoice tax',
      );
      final totalMinor = transactionSumMinor([
        subtotalMinor - discountMinor,
        taxMinor,
        additionalChargesMinor,
      ], 'Invoice total');
      final year = DateTime.now().toUtc().year;
      final prefix = _numberPrefix(settings['invoiceNumberPrefix'], 'INV');
      final now = FieldValue.serverTimestamp();
      final invoiceNumber =
          '$prefix-$year-${invoiceRef.id.substring(0, 8).toUpperCase()}';
      transaction.set(invoiceRef, {
        'number': invoiceNumber,
        'customerId': customerId,
        'warehouseId': warehouseId,
        'customerName': customer?['name'] ?? 'Walk-in customer',
        'invoiceDate': now,
        'dueDate': _optionalDate(input['dueDate']),
        'paymentTerms': _optionalText(input['paymentTerms'], 300),
        'currency': currency,
        'exchangeRateMicros': exchangeRateMicros,
        'status': 'Draft',
        'items': invoiceItems,
        'subtotalMinor': subtotalMinor,
        'discountMinor': discountMinor,
        'taxMinor': taxMinor,
        'additionalChargesMinor': additionalChargesMinor,
        'totalMinor': totalMinor,
        'amountPaidMinor': 0,
        'remainingMinor': totalMinor,
        'costOfGoodsMinor': 0,
        'grossProfitMinor': 0,
        'stockConfirmed': false,
        'notes': _optionalText(input['notes'], 4000),
        'terms': _optionalText(input['terms'], 4000),
        'createdBy': user.uid,
        'createdAt': now,
        'updatedBy': user.uid,
        'updatedAt': now,
      });
      return {
        'id': invoiceRef.id,
        'number': invoiceNumber,
        'totalMinor': totalMinor,
      };
    });
  }

  Future<Map<String, dynamic>> confirmInvoice(String invoiceId) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to confirm a sale.');
    final invoiceRef = _firestore.collection('sales_invoices').doc(invoiceId);
    final invoiceEventRef = _firestore
        .collection('stock_transactions')
        .doc(invoiceId);
    return _firestore.runTransaction((transaction) async {
      final invoiceSnapshot = await transaction.get(invoiceRef);
      final invoice = invoiceSnapshot.data();
      if (!invoiceSnapshot.exists || invoice == null) {
        throw StateError('Sale was not found.');
      }
      if (invoice['stockConfirmed'] == true) {
        return {'duplicate': true, 'invoiceId': invoiceId};
      }
      if (invoice['status'] != 'Draft') {
        throw StateError('Only a draft sale can be confirmed.');
      }
      final items = _documentItems(invoice['items']);
      if (items.isEmpty || items.length > 6) {
        throw StateError('Sale must contain between one and six products.');
      }
      final warehouseId = invoice['warehouseId'] as String? ?? 'default';
      final customerId = invoice['customerId'] as String?;
      final customerRef = customerId == null
          ? null
          : _firestore.collection('customers').doc(customerId);
      final productRefs = items
          .map(
            (line) => _firestore
                .collection('products')
                .doc(line['productId'] as String),
          )
          .toList();
      final balanceRefs = items
          .map(
            (line) => _firestore
                .collection('inventory_balances')
                .doc('${warehouseId}_${line['productId']}'),
          )
          .toList();
      final customerSnapshot = customerRef == null
          ? null
          : await transaction.get(customerRef);
      final products = <DocumentSnapshot<Map<String, dynamic>>>[];
      final balances = <DocumentSnapshot<Map<String, dynamic>>>[];
      for (final ref in productRefs) {
        products.add(await transaction.get(ref));
      }
      for (final ref in balanceRefs) {
        balances.add(await transaction.get(ref));
      }
      if (customerRef != null && customerSnapshot?.exists != true) {
        throw StateError('Customer was not found.');
      }
      final amountPaid = (invoice['amountPaidMinor'] as num?)?.toInt() ?? 0;
      final confirmedItems = <Map<String, dynamic>>[];
      final stockItems = <Map<String, dynamic>>[];
      final costLines = <int>[];
      for (var index = 0; index < items.length; index++) {
        final line = items[index];
        if (!products[index].exists ||
            products[index].data()?['active'] == false) {
          throw StateError('A sale product is missing or archived.');
        }
        final balance = balances[index].data();
        if (balance == null) {
          throw StateError(
            'There is no stock recorded for ${line['productName']}.',
          );
        }
        final onHand = transactionInteger(
          balance['onHand'] ?? 0,
          'Current stock',
        );
        final reserved = transactionInteger(
          balance['reserved'] ?? 0,
          'Reserved stock',
        );
        final quantity = transactionInteger(
          line['quantity'],
          'Quantity',
          minimum: 1,
        );
        if (quantity > onHand - reserved) {
          throw StateError(
            'Not enough available stock for ${line['productName']}.',
          );
        }
        final averageCost = transactionInteger(
          balance['averageCostMinor'] ?? 0,
          'Average cost',
        );
        final lineCost = BigInt.from(quantity) * BigInt.from(averageCost);
        final after = onHand - quantity;
        final inventoryValue = BigInt.from(after) * BigInt.from(averageCost);
        if (lineCost > BigInt.from(9007199254740991) ||
            inventoryValue > BigInt.from(9007199254740991)) {
          throw ArgumentError('Sale stock value exceeds supported precision.');
        }
        final movementId = '${invoiceId}_$index';
        stockItems.add({
          'productId': line['productId'],
          'previousQuantity': onHand,
          'quantityChanged': -quantity,
          'newQuantity': after,
          'unitCostMinor': averageCost,
          'itemIndex': index,
          'movementId': movementId,
        });
        confirmedItems.add({
          ...line,
          'itemIndex': index,
          'costUnitMinor': averageCost,
          'lineCostMinor': lineCost.toInt(),
          'grossProfitMinor': (line['totalMinor'] as int) - lineCost.toInt(),
        });
        costLines.add(lineCost.toInt());
        transaction.set(balanceRefs[index], {
          'productId': line['productId'],
          'warehouseId': warehouseId,
          'onHand': after,
          'reserved': reserved,
          'averageCostMinor': averageCost,
          'inventoryValueMinor': inventoryValue.toInt(),
          'currency': 'USD',
          'lastStockTransactionId': invoiceId,
          'lastStockTransactionItemIndex': index,
          'updatedBy': user.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        transaction.set(
          _firestore.collection('stock_movements').doc(movementId),
          {
            'productId': line['productId'],
            'warehouseId': warehouseId,
            'type': 'sale',
            'previousQuantity': onHand,
            'quantityChanged': -quantity,
            'newQuantity': after,
            'unitCostMinor': averageCost,
            'currency': 'USD',
            'invoiceId': invoiceId,
            'stockTransactionId': invoiceId,
            'itemIndex': index,
            'userId': user.uid,
            'createdBy': user.uid,
            'reason': 'Confirmed ${invoice['number'] ?? invoiceId}',
            'createdAt': FieldValue.serverTimestamp(),
          },
        );
      }
      final costOfGoodsMinor = transactionSumMinor(costLines, 'Cost of goods');
      final exchangeRateMicros = transactionInteger(
        invoice['exchangeRateMicros'] ?? 1_000_000,
        'Exchange rate',
        minimum: 1,
        maximum: 1_000_000_000,
      );
      final grossProfitMinor =
          transactionConvertMinor(
            invoice['totalMinor'] as int,
            exchangeRateMicros,
          ) -
          costOfGoodsMinor;
      final status = amountPaid >= invoice['totalMinor']
          ? 'Paid'
          : amountPaid > 0
          ? 'Partially Paid'
          : 'Unpaid';
      final now = FieldValue.serverTimestamp();
      transaction.update(invoiceRef, {
        'items': confirmedItems,
        'status': status,
        'stockConfirmed': true,
        'stockTransactionId': invoiceId,
        'confirmedBy': user.uid,
        'confirmedAt': now,
        'costOfGoodsMinor': costOfGoodsMinor,
        'grossProfitMinor': grossProfitMinor,
        'remainingMinor': (invoice['totalMinor'] as int) - amountPaid,
        'updatedBy': user.uid,
        'updatedAt': now,
      });
      transaction.set(invoiceEventRef, {
        'type': 'sale',
        'parentId': invoiceId,
        'warehouseId': warehouseId,
        'items': stockItems,
        'createdBy': user.uid,
        'createdAt': now,
      });
      return {
        'duplicate': false,
        'invoiceId': invoiceId,
        'status': status,
        'costOfGoodsMinor': costOfGoodsMinor,
        'grossProfitMinor': grossProfitMinor,
      };
    });
  }

  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> input) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to record a payment.');
    final invoiceId = _requiredText(input['invoiceId'], 'Invoice');
    final paymentId = _requiredText(
      input['idempotencyKey'],
      'Payment reference',
    );
    final amountMinor = transactionInteger(
      input['amountMinor'],
      'Payment amount',
      minimum: 1,
      maximum: 1_000_000_000,
    );
    final invoiceRef = _firestore.collection('sales_invoices').doc(invoiceId);
    final paymentRef = _firestore
        .collection('customer_payments')
        .doc(paymentId);
    return _firestore.runTransaction((transaction) async {
      final prior = await transaction.get(paymentRef);
      if (prior.exists) {
        if (prior.data()?['invoiceId'] != invoiceId ||
            prior.data()?['amountMinor'] != amountMinor) {
          throw StateError('This payment reference was used already.');
        }
        return {'duplicate': true, 'paymentId': paymentId};
      }
      final snapshot = await transaction.get(invoiceRef);
      final invoice = snapshot.data();
      if (!snapshot.exists || invoice == null) {
        throw StateError('Sale was not found.');
      }
      if (invoice['stockConfirmed'] != true ||
          {'Draft', 'Cancelled'}.contains(invoice['status'])) {
        throw StateError('Payment requires a confirmed sale.');
      }
      final total = transactionInteger(invoice['totalMinor'], 'Sale total');
      final paid = transactionInteger(
        invoice['amountPaidMinor'] ?? 0,
        'Paid amount',
      );
      final remaining = total - paid;
      final customerId = invoice['customerId'] as String?;
      if (amountMinor > remaining) {
        throw ArgumentError('Payment is larger than the outstanding balance.');
      }
      final nextPaid = paid + amountMinor;
      final nextRemaining = total - nextPaid;
      final status = nextRemaining == 0 ? 'Paid' : 'Partially Paid';
      final now = FieldValue.serverTimestamp();
      transaction.set(paymentRef, {
        'invoiceId': invoiceId,
        'invoiceNumber': invoice['number'] ?? invoiceId,
        'customerId': customerId,
        'customerName': invoice['customerName'] ?? 'Walk-in customer',
        'amountMinor': amountMinor,
        'currency': invoice['currency'] ?? 'USD',
        'exchangeRateMicros': invoice['exchangeRateMicros'] ?? 1_000_000,
        'paymentMethod': _requiredText(
          input['paymentMethod'],
          'Payment method',
        ),
        'reference': _optionalText(input['reference'], 120),
        'notes': _optionalText(input['notes'], 2000),
        'paymentDate': now,
        'createdBy': user.uid,
        'createdAt': now,
      });
      transaction.update(invoiceRef, {
        'amountPaidMinor': nextPaid,
        'remainingMinor': nextRemaining,
        'status': status,
        'lastPaymentId': paymentId,
        'updatedBy': user.uid,
        'updatedAt': now,
      });
      return {
        'paymentId': paymentId,
        'remainingMinor': nextRemaining,
        'status': status,
      };
    });
  }

  Future<Map<String, dynamic>> cancelInvoice(
    String invoiceId,
    String reason,
  ) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to cancel a sale.');
    if (reason.trim().isEmpty) {
      throw ArgumentError('Enter a cancellation reason.');
    }
    final invoiceRef = _firestore.collection('sales_invoices').doc(invoiceId);
    return _firestore.runTransaction((transaction) async {
      final invoiceSnapshot = await transaction.get(invoiceRef);
      final invoice = invoiceSnapshot.data();
      if (!invoiceSnapshot.exists || invoice == null) {
        throw StateError('Sale was not found.');
      }
      if (invoice['status'] == 'Cancelled') {
        return {'duplicate': true, 'invoiceId': invoiceId};
      }
      if (((invoice['amountPaidMinor'] as num?)?.toInt() ?? 0) != 0) {
        throw StateError(
          'Record a refund before cancelling a sale with payments.',
        );
      }
      final items = _documentItems(invoice['items']);
      final stockConfirmed = invoice['stockConfirmed'] == true;
      final warehouseId = invoice['warehouseId'] as String? ?? 'default';
      final balanceRefs = stockConfirmed
          ? items
                .map(
                  (line) => _firestore
                      .collection('inventory_balances')
                      .doc('${warehouseId}_${line['productId']}'),
                )
                .toList()
          : <DocumentReference<Map<String, dynamic>>>[];
      final balances = <DocumentSnapshot<Map<String, dynamic>>>[];
      for (final ref in balanceRefs) {
        balances.add(await transaction.get(ref));
      }
      final movementItems = <Map<String, dynamic>>[];
      final now = FieldValue.serverTimestamp();
      final reversalId = '${invoiceId}_reversal';
      if (stockConfirmed) {
        for (var index = 0; index < items.length; index++) {
          final line = items[index];
          final balanceSnapshot = balances[index];
          final balance = balanceSnapshot.data();
          if (balance == null) {
            throw StateError('Inventory balance is missing for a reversal.');
          }
          final before = transactionInteger(
            balance['onHand'] ?? 0,
            'Current stock',
          );
          final reserved = transactionInteger(
            balance['reserved'] ?? 0,
            'Reserved stock',
          );
          final quantity = transactionInteger(
            line['quantity'],
            'Quantity',
            minimum: 1,
          );
          final cost = transactionInteger(
            line['costUnitMinor'] ?? 0,
            'Unit cost',
          );
          final after = before + quantity;
          final averageCost = transactionWeightedAverageCost(
            before,
            transactionInteger(
              balance['averageCostMinor'] ?? 0,
              'Average cost',
            ),
            quantity,
            cost,
          );
          final inventoryValue = BigInt.from(after) * BigInt.from(averageCost);
          if (after > 9007199254740991 ||
              inventoryValue > BigInt.from(9007199254740991)) {
            throw ArgumentError('Stock reversal exceeds supported precision.');
          }
          movementItems.add({
            'productId': line['productId'],
            'previousQuantity': before,
            'quantityChanged': quantity,
            'newQuantity': after,
            'unitCostMinor': cost,
            'itemIndex': index,
            'movementId': '${reversalId}_$index',
          });
          transaction.set(balanceRefs[index], {
            'productId': line['productId'],
            'warehouseId': warehouseId,
            'onHand': after,
            'reserved': reserved,
            'averageCostMinor': averageCost,
            'inventoryValueMinor': inventoryValue.toInt(),
            'currency': 'USD',
            'lastStockTransactionId': reversalId,
            'lastStockTransactionItemIndex': index,
            'updatedBy': user.uid,
            'updatedAt': now,
          }, SetOptions(merge: true));
          transaction.set(
            _firestore
                .collection('stock_movements')
                .doc('${reversalId}_$index'),
            {
              'productId': line['productId'],
              'warehouseId': warehouseId,
              'type': 'sale_reversal',
              'previousQuantity': before,
              'quantityChanged': quantity,
              'newQuantity': after,
              'unitCostMinor': cost,
              'currency': 'USD',
              'invoiceId': invoiceId,
              'stockTransactionId': reversalId,
              'itemIndex': index,
              'userId': user.uid,
              'createdBy': user.uid,
              'reason': _optionalText(reason, 300),
              'createdAt': now,
            },
          );
        }
        transaction.set(
          _firestore.collection('stock_transactions').doc(reversalId),
          {
            'type': 'sale_reversal',
            'parentId': invoiceId,
            'warehouseId': warehouseId,
            'items': movementItems,
            'createdBy': user.uid,
            'createdAt': now,
          },
        );
      }
      transaction.update(invoiceRef, {
        'status': 'Cancelled',
        'cancellationReason': _optionalText(reason, 300),
        'stockReversed': stockConfirmed,
        if (stockConfirmed) 'reversalTransactionId': reversalId,
        'cancelledBy': user.uid,
        'cancelledAt': now,
        'updatedBy': user.uid,
        'updatedAt': now,
      });
      return {
        'duplicate': false,
        'invoiceId': invoiceId,
        'stockReversed': stockConfirmed,
      };
    });
  }

  Future<Map<String, dynamic>> refundCustomer(
    Map<String, dynamic> input,
  ) async {
    throw StateError(
      'Customer refunds are not part of the simple free-plan flow.',
    );
  }
}

List<Map<String, dynamic>> _parseSalesLines(Object? value) {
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
          'requestedPriceMinor': item['unitPriceMinor'] == null
              ? null
              : transactionInteger(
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
        throw ArgumentError('Sale line is invalid.'),
  ];
}

List<Map<String, dynamic>> _documentItems(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is Map) Map<String, dynamic>.from(item),
      ]
    : <Map<String, dynamic>>[];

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
