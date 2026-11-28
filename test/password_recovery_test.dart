import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/auth/data/password_recovery.dart';
import 'package:fyp/features/auth/presentation/password_recovery_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _VerifierStorage extends GotrueAsyncStorage {
  final _values = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _values[key];

  @override
  Future<void> removeItem({required String key}) async => _values.remove(key);

  @override
  Future<void> setItem({required String key, required String value}) async {
    _values[key] = value;
  }
}

PasswordRecovery _recovery(MockClientHandler handle) => PasswordRecovery(
  auth: GoTrueClient(
    url: 'https://example.test/auth/v1',
    httpClient: MockClient(handle),
    asyncStorage: _VerifierStorage(),
    autoRefreshToken: false,
  ),
);

void main() {
  testWidgets('requests a PKCE link and shows the generic confirmation', (
    tester,
  ) async {
    final recovery = _recovery((request) async {
      expect(request.url.path, '/auth/v1/recover');
      expect(
        request.url.queryParameters['redirect_to'],
        PasswordRecovery.redirectUrl,
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['email'], 'baker@example.test');
      expect(body['code_challenge_method'], 's256');
      expect(body['code_challenge'], isNotEmpty);
      return http.Response('{}', 200);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PasswordRecoveryScreen(
          initialEmail: 'baker@example.test',
          recovery: recovery,
        ),
      ),
    );
    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();
    expect(find.text(PasswordRecovery.sentMessage), findsOneWidget);
  });

  testWidgets('an expired link lets the user start another request', (
    tester,
  ) async {
    final recovery = _recovery(
      (_) async => throw StateError('Unexpected request'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PasswordRecoveryScreen(
          link: Uri.parse(
            '${PasswordRecovery.redirectUrl}#error_code=otp_expired',
          ),
          recovery: recovery,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Set new password'), findsOneWidget);
    await tester.tap(find.text('Request a new link'));
    await tester.pumpAndSettle();
    expect(find.text('Send reset link'), findsOneWidget);
    expect(find.text('Save new password'), findsNothing);
  });

  testWidgets('only a verified recovery session can save a matching password', (
    tester,
  ) async {
    final paths = <String>[];
    final user = {'id': 'test-user', 'created_at': '2026-11-28'};
    final recovery = _recovery((request) async {
      paths.add(request.url.path);
      switch (request.url.path) {
        case '/auth/v1/recover':
          return http.Response('{}', 200);
        case '/auth/v1/token':
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['auth_code'], 'test-code');
          expect(body['code_verifier'], isNotEmpty);
          return http.Response(
            jsonEncode({
              'access_token': 'test-token',
              'token_type': 'bearer',
              'user': user,
            }),
            200,
          );
        case '/auth/v1/user':
          expect(request.headers['authorization'], 'Bearer test-token');
          expect(jsonDecode(request.body)['password'], 'ChangedPassword123!');
          return http.Response(jsonEncode(user), 200);
        case '/auth/v1/logout':
          return http.Response('', 204);
        default:
          throw StateError('Unexpected request');
      }
    });
    await expectLater(
      recovery.setPassword('ChangedPassword123!'),
      throwsA(isA<AuthException>()),
    );
    await recovery.requestLink('baker@example.test');
    String? changedUser;
    await tester.pumpWidget(
      MaterialApp(
        home: PasswordRecoveryScreen(
          link: Uri.parse('${PasswordRecovery.redirectUrl}?code=test-code'),
          recovery: recovery,
          onPasswordChanged: (id) async => changedUser = id,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'ChangedPassword123!');
    await tester.enterText(fields.last, 'Mismatch123!');
    await tester.tap(find.text('Save new password'));
    await tester.pumpAndSettle();
    expect(find.text('Passwords don’t match.'), findsOneWidget);
    expect(paths, ['/auth/v1/recover', '/auth/v1/token']);
    await tester.enterText(fields.last, 'ChangedPassword123!');
    await tester.tap(find.text('Save new password'));
    await tester.pumpAndSettle();
    expect(find.text('Back to Sign In'), findsOneWidget);
    expect(changedUser, 'test-user');
    expect(paths, [
      '/auth/v1/recover',
      '/auth/v1/token',
      '/auth/v1/user',
      '/auth/v1/logout',
    ]);
  });
}
