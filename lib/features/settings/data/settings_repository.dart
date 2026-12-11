import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final businessSettingsProvider = StreamProvider(
  (ref) => FirebaseFirestore.instance
      .collection('settings')
      .doc('business_profile')
      .snapshots(includeMetadataChanges: true),
);

final settingsRepositoryProvider = Provider(
  (ref) => SettingsRepository(FirebaseFunctions.instance),
);

class SettingsRepository {
  const SettingsRepository(this._functions);
  final FirebaseFunctions _functions;

  Future<Map<String, dynamic>> load() async {
    final snapshot = await FirebaseFirestore.instance
        .collection('settings')
        .doc('business_profile')
        .get();
    return snapshot.data() ?? const {};
  }

  Future<void> save(Map<String, dynamic> values) async {
    await _functions.httpsCallable('saveBusinessSettings').call(values);
  }
}
