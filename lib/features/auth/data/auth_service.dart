import 'package:supabase_flutter/supabase_flutter.dart';

class AuthServiceException implements Exception {
  const AuthServiceException(this.message);

  final String message;
}

class AuthService {
  AuthService({SupabaseClient? client})
    : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Session? get currentSession => _client.auth.currentSession;

  Stream<AuthState> get authStateChanges => _client.auth.onAuthStateChange;

  static const googleRedirect = 'com.example.fyp://auth/google-callback';
  static const googleUnregistered =
      'This Google account isn’t registered with Smart Bakery. Contact your administrator.';
  static const googleRetry = 'Couldn’t sign in with Google. Please try again.';

  static bool isGoogleCallback(Uri link) =>
      link.scheme == 'com.example.fyp' &&
      link.authority == 'auth' &&
      link.path == '/google-callback';

  Future<void> openGoogleSignIn() async {
    final opened = await _client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: googleRedirect,
      authScreenLaunchMode: LaunchMode.externalApplication,
      queryParams: {'prompt': 'select_account'},
    );
    if (!opened) throw const AuthServiceException(googleRetry);
  }

  Future<void> completeGoogleSignIn(Uri link) async {
    if (!isGoogleCallback(link)) {
      throw const AuthServiceException(googleRetry);
    }
    // Supabase can put OAuth errors in the fragment or the query string.
    final parameters = {
      ...Uri.splitQueryString(link.fragment),
      ...link.queryParameters,
    };
    if (parameters['error_code'] == 'signup_disabled' ||
        parameters['error_description'] ==
            'Signups not allowed for this instance') {
      throw const AuthServiceException(googleUnregistered);
    }
    final code = link.queryParameters['code'];
    if (parameters.containsKey('error') ||
        parameters.containsKey('error_code') ||
        code == null ||
        code.isEmpty ||
        link.hasFragment) {
      throw const AuthServiceException(googleRetry);
    }
    final result = await _client.auth.exchangeCodeForSession(code);
    if (result.redirectType == AuthChangeEvent.passwordRecovery.name) {
      await signOut();
      throw const AuthServiceException(googleRetry);
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    try {
      final response = await _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );

      if (response.session == null) {
        throw const AuthServiceException(
          'Authentication did not create a session.',
        );
      }
    } on AuthException {
      throw const AuthServiceException(
        'The email address or password is incorrect.',
      );
    }
  }

  Future<void> signOut() async {
    try {
      await _client.auth.signOut(scope: SignOutScope.local);
    } on AuthException {
      throw const AuthServiceException('Unable to log out. Please try again.');
    }
  }
}
