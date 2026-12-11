import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final stockMovementsProvider =
    StreamProvider<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      (ref) => FirebaseFirestore.instance
          .collection('stock_movements')
          .orderBy('createdAt', descending: true)
          .limit(500)
          .snapshots()
          .map((snapshot) => snapshot.docs),
    );

final inventoryRepositoryProvider = Provider(
  (ref) => InventoryRepository(FirebaseFunctions.instance),
);

class InventoryRepository {
  const InventoryRepository(this._functions);
  final FirebaseFunctions _functions;

  Future<Map<String, dynamic>> perform(Map<String, dynamic> data) async =>
      (await _functions
              .httpsCallable('performStockOperation')
              .call<Map<String, dynamic>>(data))
          .data;
}
