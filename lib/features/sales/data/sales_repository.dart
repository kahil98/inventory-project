import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final salesRepositoryProvider = Provider(
  (ref) => SalesRepository(FirebaseFunctions.instance),
);

final salesInvoicesProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('sales_invoices')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((s) => s.docs),
    );

final customerPaymentsProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('customer_payments')
          .orderBy('paymentDate', descending: true)
          .snapshots()
          .map((s) => s.docs),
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
  const SalesRepository(this._functions);
  final FirebaseFunctions _functions;

  Future<Map<String, dynamic>> createInvoice(Map<String, dynamic> data) async =>
      (await _functions
              .httpsCallable('createSalesInvoice')
              .call<Map<String, dynamic>>(data))
          .data;

  Future<Map<String, dynamic>> confirmInvoice(String invoiceId) async =>
      (await _functions
              .httpsCallable('confirmSalesInvoice')
              .call<Map<String, dynamic>>({'invoiceId': invoiceId}))
          .data;

  Future<Map<String, dynamic>> recordPayment(Map<String, dynamic> data) async =>
      (await _functions
              .httpsCallable('recordCustomerPayment')
              .call<Map<String, dynamic>>(data))
          .data;

  Future<Map<String, dynamic>> cancelInvoice(
    String invoiceId,
    String reason,
  ) async =>
      (await _functions
              .httpsCallable('cancelSalesInvoice')
              .call<Map<String, dynamic>>({
                'invoiceId': invoiceId,
                'reason': reason,
              }))
          .data;

  Future<Map<String, dynamic>> refundCustomer(
    Map<String, dynamic> data,
  ) async =>
      (await _functions
              .httpsCallable('recordCustomerRefund')
              .call<Map<String, dynamic>>(data))
          .data;
}
