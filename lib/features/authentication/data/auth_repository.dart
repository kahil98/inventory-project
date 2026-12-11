import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/app_role.dart';

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(FirebaseAuth.instance);
});

final authStateProvider = StreamProvider<User?>((ref) {
  return ref.watch(authRepositoryProvider).authState;
});

final currentRoleProvider = FutureProvider<AppRole?>((ref) async {
  final user = await ref.watch(authStateProvider.future);
  if (user == null) return null;
  final token = await user.getIdTokenResult();
  final userRef = FirebaseFirestore.instance.collection('users').doc(user.uid);
  final profile = await userRef.get();
  final isBootstrapAdministrator =
      user.email?.toLowerCase() == bootstrapAdministratorEmail;
  if (profile.exists) {
    if (isBootstrapAdministrator) {
      if (profile.data()?['role'] != AppRole.administrator.key ||
          profile.data()?['active'] == false) {
        await userRef.update({
          'role': AppRole.administrator.key,
          'active': true,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      return AppRole.administrator;
    }
    if (profile.data()?['active'] == false) return null;
    return AppRole.fromKey(profile.data()?['role']) ??
        AppRole.fromKey(token.claims?['role']);
  }

  final role = isBootstrapAdministrator
      ? AppRole.administrator
      : AppRole.fromKey(token.claims?['role']) ?? AppRole.sales;
  await userRef.set({
    'email': user.email ?? '',
    'displayName': user.displayName ?? '',
    'role': role.key,
    'active': true,
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  });
  return role;
});

const bootstrapAdministratorEmail = 'kahilfadel98@gmail.com';

class AuthRepository {
  const AuthRepository(this._auth);
  final FirebaseAuth _auth;

  Stream<User?> get authState => _auth.idTokenChanges();

  Future<void> signIn(String email, String password) async {
    await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<void> resetPassword(String email) async {
    await _auth.sendPasswordResetEmail(email: email.trim());
  }

  Future<void> signOut() async {
    await _auth.signOut();
  }
}
