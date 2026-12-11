import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../config/firebase_options.dart';

class PushNotificationService {
  PushNotificationService._();

  static bool _initialized = false;
  static String? _registrationId;

  static Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    FirebaseMessaging.onBackgroundMessage(handleBackgroundPushMessage);
    final messaging = FirebaseMessaging.instance;
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      try {
        await messaging.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      } catch (error) {
        debugPrint('Could not set foreground push behavior: $error');
      }
    }
    messaging.onRegistered.listen(_registerDevice);
    messaging.onUnregistered.listen(_unregisterDevice);
    FirebaseMessaging.onMessage.listen((message) {
      // The in-app notification stream updates from the same server record.
      debugPrint(
        'Operational push received: ${message.messageId ?? 'message'}',
      );
    });
    FirebaseAuth.instance.idTokenChanges().listen((user) {
      if (user != null) unawaited(_requestRegistration());
    });
  }

  static Future<void> _requestRegistration() async {
    try {
      final messaging = FirebaseMessaging.instance;
      if (!await messaging.isSupported()) return;
      const vapidKey = String.fromEnvironment('FIREBASE_WEB_VAPID_KEY');
      if (kIsWeb && vapidKey.isEmpty) {
        debugPrint(
          'Push is disabled on web until FIREBASE_WEB_VAPID_KEY is configured.',
        );
        return;
      }
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (!{
        AuthorizationStatus.authorized,
        AuthorizationStatus.provisional,
      }.contains(permission.authorizationStatus)) {
        return;
      }
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS)) {
        for (var attempt = 0; attempt < 5; attempt++) {
          if (await messaging.getAPNSToken() != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }
      if (kIsWeb) {
        await messaging.register(
          vapidKey: vapidKey,
          serviceWorkerScriptPath: 'firebase-messaging-sw.js',
        );
      } else {
        await messaging.register();
      }
    } catch (error) {
      debugPrint('Could not register push notifications: $error');
    }
  }

  static Future<void> _registerDevice(String registrationId) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      await FirebaseFunctions.instance.httpsCallable('registerPushDevice').call(
        {'registrationId': registrationId},
      );
      _registrationId = registrationId;
    } catch (error) {
      debugPrint('Could not save push registration: $error');
    }
  }

  static Future<void> _unregisterDevice(String registrationId) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      await FirebaseFunctions.instance
          .httpsCallable('unregisterPushDevice')
          .call({'registrationId': registrationId});
      if (_registrationId == registrationId) _registrationId = null;
    } catch (error) {
      debugPrint('Could not remove push registration: $error');
    }
  }

  static Future<void> unregisterCurrentDevice() async {
    final registrationId = _registrationId;
    if (registrationId != null) await _unregisterDevice(registrationId);
    try {
      await FirebaseMessaging.instance.unregister();
    } catch (error) {
      debugPrint('Could not unregister push notifications: $error');
    }
  }
}

@pragma('vm:entry-point')
Future<void> handleBackgroundPushMessage(RemoteMessage message) async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
}
