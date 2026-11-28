import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/config/app_config.dart';
import 'features/auth/presentation/auth_gate.dart';
import 'core/theme/bakery_theme.dart';
import 'features/home/presentation/role_navigation_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppConfig.validate();
  await Supabase.initialize(
    url: AppConfig.supabaseUrl,
    publishableKey: AppConfig.supabasePublishableKey,
    // Password reset links use an isolated recovery client in AuthGate.
    authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
  );
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      await Firebase.initializeApp();
    } catch (_) {
      // Android builds without google-services.json can use Dart defines.
    }
  }
  if (Firebase.apps.isEmpty && AppConfig.firebaseConfigured) {
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: AppConfig.firebaseApiKey,
          appId: AppConfig.firebaseAppId,
          messagingSenderId: AppConfig.firebaseSenderId,
          projectId: AppConfig.firebaseProjectId,
        ),
      );
    } catch (_) {
      // In-app notifications and ordinary business features still work.
    }
  }
  runApp(const SmartBakeryApp());
}

class SmartBakeryApp extends StatelessWidget {
  const SmartBakeryApp({super.key, this.home});

  final Widget? home;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smart Bakery',
      debugShowCheckedModeBanner: false,
      theme: BakeryTheme.light,
      builder: (context, child) =>
          PersistentRoleNavigation(child: child ?? const SizedBox.shrink()),
      home: home ?? const AuthGate(),
    );
  }
}
