import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../authentication/domain/app_role.dart';

final userRepositoryProvider = Provider<UserRepository>((ref) {
  return UserRepository(FirebaseFirestore.instance);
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
  const UserRepository(this._firestore);
  final FirebaseFirestore _firestore;

  Stream<List<ManagedUser>> watchUsers() => _firestore
      .collection('users')
      .orderBy('email')
      .snapshots()
      .map((snapshot) => snapshot.docs.map(ManagedUser.fromDocument).toList());

  Future<void> setRole(String uid, AppRole role) async {
    await _firestore.collection('users').doc(uid).update({
      'role': role.key,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> assignExistingAccount(String email, AppRole role) async {
    final matches = await _firestore
        .collection('users')
        .where('email', isEqualTo: email.trim().toLowerCase())
        .limit(1)
        .get();
    if (matches.docs.isEmpty) {
      throw StateError(
        'That account must sign in once before you can assign its role.',
      );
    }
    await setRole(matches.docs.single.id, role);
  }
}
