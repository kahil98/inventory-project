import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/firebase_options.dart';
import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/authentication/data/auth_repository.dart';
import 'features/settings/data/settings_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  if (projectId.isEmpty) {
    runApp(const MaterialApp(home: SetupScreen()));
    return;
  }

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    FirebaseFirestore.instance.settings = Settings(
      persistenceEnabled: true,
      webPersistentTabManager: kIsWeb
          ? const WebPersistentMultipleTabManager()
          : null,
    );
    const webSiteKey = String.fromEnvironment('APP_CHECK_WEB_SITE_KEY');
    const appCheckDebug = bool.fromEnvironment('APP_CHECK_DEBUG');
    if (appCheckDebug) {
      await FirebaseAppCheck.instance.activate(
        providerWeb: kIsWeb ? WebDebugProvider() : null,
        providerAndroid: const AndroidDebugProvider(),
        providerApple: const AppleDebugProvider(),
      );
    } else if (kIsWeb) {
      // App Check isn't enforced for Firestore in the free Spark configuration.
      // The site can therefore run without a paid reCAPTCHA Enterprise setup.
      if (webSiteKey.isNotEmpty) {
        await FirebaseAppCheck.instance.activate(
          providerWeb: ReCaptchaV3Provider(webSiteKey),
        );
      }
    } else {
      await FirebaseAppCheck.instance.activate(
        providerAndroid: const AndroidPlayIntegrityProvider(),
        providerApple: const AppleAppAttestWithDeviceCheckFallbackProvider(),
      );
    }
    runApp(const ProviderScope(child: InventoryApp()));
  } catch (error) {
    runApp(MaterialApp(home: SetupScreen(error: error.toString())));
  }
}

class InventoryApp extends ConsumerWidget {
  const InventoryApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(authStateProvider).value != null;
    final settingsSnapshot = signedIn
        ? ref.watch(businessSettingsProvider).value
        : null;
    final savedLocale = settingsSnapshot?.data()?['language'];
    return MaterialApp.router(
      title: 'Inventory ERP',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      locale: Locale(savedLocale == 'ar' ? 'ar' : 'en'),
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(appRouterProvider),
    );
  }
}

class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key, this.error});

  final String? error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.inventory_2_outlined, size: 56),
                const SizedBox(height: 20),
                Text(
                  'Firebase setup required',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Connect this app to your Firebase project before signing in. '
                  'Follow the setup steps in README.md.',
                  textAlign: TextAlign.center,
                ),
                if (error != null) ...[
                  const SizedBox(height: 16),
                  SelectableText(error!, textAlign: TextAlign.center),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
