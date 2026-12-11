import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final notificationsProvider = StreamProvider(
  (ref) => FirebaseFirestore.instance
      .collection('notifications')
      .orderBy('createdAt', descending: true)
      .limit(250)
      .snapshots()
      .map((snapshot) => snapshot.docs),
);

final notificationsRepositoryProvider = Provider(
  (ref) => NotificationsRepository(FirebaseFunctions.instance),
);

class NotificationsRepository {
  const NotificationsRepository(this._functions);
  final FirebaseFunctions _functions;
  Future<void> markRead(String notificationId) async {
    await _functions.httpsCallable('markNotificationRead').call({
      'notificationId': notificationId,
    });
  }
}
