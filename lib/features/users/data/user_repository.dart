import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../authentication/domain/app_role.dart';

final userRepositoryProvider = Provider<UserRepository>((ref) {
  return UserRepository(FirebaseFirestore.instance, FirebaseFunctions.instance);
});

final usersProvider = StreamProvider<List<ManagedUser>>((ref) {
  return ref.watch(userRepositoryProvider).watchUsers();
});

class ManagedUser {
  const ManagedUser({
    required this.id,
    required this.email,
    required this.name,
    required this.role,
    required this.active,
  });
  final String id;
  final String email;
  final String name;
  final AppRole? role;
  final bool active;

  factory ManagedUser.fromDocument(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    return ManagedUser(
      id: doc.id,
      email: data['email'] as String? ?? '',
      name: data['displayName'] as String? ?? '',
      role: AppRole.fromKey(data['role']),
      active: data['active'] as bool? ?? true,
    );
  }
}

class UserRepository {
  const UserRepository(this._firestore, this._functions);
  final FirebaseFirestore _firestore;
  final FirebaseFunctions _functions;

  Stream<List<ManagedUser>> watchUsers() => _firestore
      .collection('users')
      .orderBy('email')
      .snapshots()
      .map((snapshot) => snapshot.docs.map(ManagedUser.fromDocument).toList());

  Future<void> setRole(String uid, AppRole role) async {
    await _functions.httpsCallable('setUserRole').call<void>({
      'uid': uid,
      'role': role.key,
    });
  }

  Future<void> assignExistingAccount(String email, AppRole role) async {
    await _functions.httpsCallable('setUserRole').call<void>({
      'email': email.trim(),
      'role': role.key,
    });
  }
}
