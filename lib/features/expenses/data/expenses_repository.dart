import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final expensesProvider = StreamProvider(
  (ref) => FirebaseFirestore.instance
      .collection('expenses')
      .orderBy('expenseDate', descending: true)
      .snapshots()
      .map((snapshot) => snapshot.docs),
);

final expensesRepositoryProvider = Provider(
  (ref) => ExpensesRepository(FirebaseFunctions.instance),
);

class ExpensesRepository {
  const ExpensesRepository(this._functions);
  final FirebaseFunctions _functions;

  Future<Map<String, dynamic>> create(Map<String, dynamic> input) async =>
      (await _functions
              .httpsCallable('createExpense')
              .call<Map<String, dynamic>>(input))
          .data;
}
