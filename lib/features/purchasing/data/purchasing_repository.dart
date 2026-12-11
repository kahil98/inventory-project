import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final purchasingRepositoryProvider = Provider(
  (ref) => PurchasingRepository(FirebaseFunctions.instance),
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
  const PurchasingRepository(this._functions);
  final FirebaseFunctions _functions;

  Future<Map<String, dynamic>> createPurchaseOrder(
    Map<String, dynamic> data,
  ) async =>
      (await _functions
              .httpsCallable('createPurchaseOrder')
              .call<Map<String, dynamic>>(data))
          .data;

  Future<Map<String, dynamic>> updateDraft(Map<String, dynamic> data) async =>
      (await _functions
              .httpsCallable('updatePurchaseOrderDraft')
              .call<Map<String, dynamic>>(data))
          .data;

  Future<void> updateOrderStatus(String orderId, String status) async {
    await _functions.httpsCallable('updatePurchaseOrderStatus').call({
      'orderId': orderId,
      'status': status,
    });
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
    await _functions.httpsCallable('recordSupplierPayment').call({
      'purchaseOrderId': orderId,
      'amountMinor': amountMinor,
      'paymentMethod': paymentMethod,
      'idempotencyKey': idempotencyKey,
      'reference': reference,
      'notes': notes,
      'attachmentPath': attachmentPath,
      'attachmentName': attachmentName,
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
    await _functions.httpsCallable('recordSupplierRefund').call({
      'purchaseOrderId': orderId,
      'amountMinor': amountMinor,
      'paymentMethod': paymentMethod,
      'idempotencyKey': idempotencyKey,
      'reference': reference,
      'notes': notes,
    });
  }

  Future<void> createShipment(Map<String, dynamic> data) async {
    await _functions.httpsCallable('createShipment').call(data);
  }

  Future<void> updateShipment(String shipmentId, String status) async {
    await _functions.httpsCallable('updateShipmentStatus').call({
      'shipmentId': shipmentId,
      'status': status,
    });
  }

  Future<Map<String, dynamic>> receiveGoods(Map<String, dynamic> data) async =>
      (await _functions
              .httpsCallable('recordGoodsReceipt')
              .call<Map<String, dynamic>>(data))
          .data;
}
