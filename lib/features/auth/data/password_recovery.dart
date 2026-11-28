import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';

class PasswordRecovery {
  PasswordRecovery({GoTrueClient? auth})
    : _auth =
          auth ??
          GoTrueClient(
            url: '${AppConfig.supabaseUrl}/auth/v1',
            headers: {
              'apikey': AppConfig.supabasePublishableKey,
              'Authorization': 'Bearer ${AppConfig.supabasePublishableKey}',
            },
            asyncStorage: _RecoveryStorage(),
            autoRefreshToken: false,
          );

  static const redirectUrl = 'com.example.fyp://auth/reset-password';
  static const sentMessage =
      'If an account exists for this email, we’ll send a reset link.';

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool matches(Uri uri) =>
      uri.scheme == 'com.example.fyp' &&
      uri.authority == 'auth' &&
      uri.path == '/reset-password';

  final GoTrueClient _auth;
  String? _verifiedUserId;

  Future<void> requestLink(String email) async {
    try {
      await _auth.resetPasswordForEmail(email.trim(), redirectTo: redirectUrl);
    } on AuthException catch (error) {
      // Some provider configurations explicitly reject unknown recipients.
      if (error.code != 'user_not_found' &&
          error.code != 'email_address_not_authorized') {
        rethrow;
      }
    }
  }

  Future<void> verifyLink(Uri uri) async {
    _verifiedUserId = null;
    final code = uri.queryParameters['code'];
    if (!matches(uri) ||
        code == null ||
        code.isEmpty ||
        uri.hasFragment ||
        uri.queryParameters.containsKey('error') ||
        uri.queryParameters.containsKey('error_code')) {
      throw const AuthException('Invalid recovery link.');
    }
    final response = await _auth.exchangeCodeForSession(code);
    if (response.redirectType != AuthChangeEvent.passwordRecovery.name) {
      throw const AuthException('Invalid recovery session.');
    }
    _verifiedUserId = response.session.user.id;
  }

  Future<String> setPassword(String password) async {
    final userId = _verifiedUserId;
    if (userId == null || userId != _auth.currentUser?.id) {
      throw const AuthException('Invalid recovery session.');
    }
    await _auth.updateUser(UserAttributes(password: password));
    _verifiedUserId = null;
    try {
      await _auth.signOut(scope: SignOutScope.local);
    } on AuthException {
      // The SDK clears the local recovery session before remote sign-out.
    }
    return userId;
  }

  void dispose() => _auth.dispose();
}

class _RecoveryStorage extends SharedPreferencesGotrueAsyncStorage {
  String _key(String key) => '${AppConfig.supabaseUrl}:password-recovery:$key';

  @override
  Future<String?> getItem({required String key}) =>
      super.getItem(key: _key(key));

  @override
  Future<void> removeItem({required String key}) =>
      super.removeItem(key: _key(key));

  @override
  Future<void> setItem({required String key, required String value}) =>
      super.setItem(key: _key(key), value: value);
}
