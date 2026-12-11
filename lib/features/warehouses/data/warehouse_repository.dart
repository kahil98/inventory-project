import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final warehousesProvider = StreamProvider(
  (ref) => FirebaseFirestore.instance
      .collection('warehouses')
      .orderBy('name')
      .snapshots()
      .map((snapshot) => snapshot.docs),
);

final warehouseRepositoryProvider = Provider(
  (ref) => WarehouseRepository(FirebaseFunctions.instance),
);

class WarehouseRepository {
  const WarehouseRepository(this._functions);
  final FirebaseFunctions _functions;
  Future<Map<String, dynamic>> save(Map<String, dynamic> input) async =>
      (await _functions
              .httpsCallable('saveWarehouse')
              .call<Map<String, dynamic>>(input))
          .data;
}
