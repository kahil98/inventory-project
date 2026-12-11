import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/record_spec.dart';

final masterDataRepositoryProvider = Provider<MasterDataRepository>((ref) {
  return MasterDataRepository(
    FirebaseFirestore.instance,
    FirebaseAuth.instance,
  );
});

class MasterDataRepository {
  const MasterDataRepository(this._firestore, this._auth);
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> watch(
    RecordSpec spec,
  ) => _firestore
      .collection(spec.collection)
      .orderBy('name')
      .snapshots()
      .map((snapshot) => snapshot.docs);

  Future<String> save(
    RecordSpec spec,
    Map<String, dynamic> values, {
    String? id,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Sign in to save records.');
    final now = FieldValue.serverTimestamp();
    if (spec.collection == 'products') {
      final sku = (values['sku'] as String).trim().toUpperCase();
      final ref = _firestore.collection('products').doc(sku);
      await _firestore.runTransaction((transaction) async {
        final existing = await transaction.get(ref);
        if (existing.exists && (id == null || id != sku)) {
          throw StateError('That SKU is already in use.');
        }
        if (id != null && id != sku) {
          throw StateError('A product SKU cannot change after creation.');
        }
        transaction.set(ref, {
          ...values,
          'sku': sku,
          'active': true,
          if (!existing.exists) 'createdAt': now,
          if (!existing.exists) 'createdBy': uid,
          'updatedAt': now,
          'updatedBy': uid,
        }, SetOptions(merge: true));
      });
      return sku;
    }
    final ref = id == null
        ? _firestore.collection(spec.collection).doc()
        : _firestore.collection(spec.collection).doc(id);
    await ref.set({
      ...values,
      'active': true,
      if (id == null) 'createdAt': now,
      if (id == null) 'createdBy': uid,
      'updatedAt': now,
      'updatedBy': uid,
    }, SetOptions(merge: id != null));
    return ref.id;
  }

  Future<void> archive(RecordSpec spec, String id) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Sign in to archive records.');
    await _firestore.collection(spec.collection).doc(id).update({
      'active': false,
      'archivedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': uid,
    });
  }
}
