import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/push_notification_service.dart';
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
  return AppRole.fromKey(token.claims?['role']);
});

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
    await PushNotificationService.unregisterCurrentDevice();
    await _auth.signOut();
  }
}
