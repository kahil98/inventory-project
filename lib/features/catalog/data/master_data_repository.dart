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
    bool productImageChanged = false,
    String? productImageData,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Sign in to save records.');
    final now = FieldValue.serverTimestamp();
    if (spec.collection == 'products') {
      if (productImageData != null && productImageData.length > 350000) {
        throw ArgumentError('The product image is too large to save.');
      }
      final productId = id ?? _firestore.collection('products').doc().id;
      final ref = _firestore.collection('products').doc(productId);
      final imageRef = _firestore.collection('product_images').doc(productId);
      await _firestore.runTransaction((transaction) async {
        final existing = await transaction.get(ref);
        final existingImage = productImageChanged
            ? await transaction.get(imageRef)
            : null;
        final hasImage = productImageChanged
            ? productImageData != null && productImageData.isNotEmpty
            : existing.data()?['hasProductImage'] == true;
        transaction.set(ref, {
          ...values,
          'hasProductImage': hasImage,
          'active': true,
          if (!existing.exists) 'createdAt': now,
          if (!existing.exists) 'createdBy': uid,
          'updatedAt': now,
          'updatedBy': uid,
        }, SetOptions(merge: existing.exists));
        if (productImageChanged) {
          transaction.set(imageRef, {
            'imageData': productImageData ?? '',
            if (existingImage?.exists != true) 'createdAt': now,
            if (existingImage?.exists != true) 'createdBy': uid,
            'updatedAt': now,
            'updatedBy': uid,
          }, SetOptions(merge: existingImage?.exists == true));
        }
      });
      return productId;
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
