import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:firebase_auth/firebase_auth.dart';

final businessSettingsProvider = StreamProvider(
  (ref) => FirebaseFirestore.instance
      .collection('settings')
      .doc('business_profile')
      .snapshots(includeMetadataChanges: true),
);

final settingsRepositoryProvider = Provider(
  (ref) => SettingsRepository(FirebaseFirestore.instance),
);

class SettingsRepository {
  const SettingsRepository(this._firestore);
  final FirebaseFirestore _firestore;

  Future<Map<String, dynamic>> load() async {
    final snapshot = await _firestore
        .collection('settings')
        .doc('business_profile')
        .get();
    return snapshot.data() ?? const {};
  }

  Future<void> save(Map<String, dynamic> values) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to save settings.');
    await _firestore.collection('settings').doc('business_profile').set({
      ...values,
      'updatedBy': user.uid,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }
}
