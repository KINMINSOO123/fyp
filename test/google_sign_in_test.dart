import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/core/network/api_exception.dart';
import 'package:fyp/features/auth/application/session_controller.dart';
import 'package:fyp/features/auth/data/auth_service.dart';
import 'package:fyp/features/profile/data/profile_service.dart';
import 'package:fyp/features/profile/domain/user_profile.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends AuthService {
  _Auth() : super(client: SupabaseClient('https://example.test', 'test-key'));

  int signOuts = 0;

  @override
  Future<void> signOut() async => signOuts++;
}

class _Profiles implements ProfileService {
  _Profiles({this.profile, this.error});

  final UserProfile? profile;
  final ApiException? error;
  int reads = 0;

  @override
  Future<UserProfile> getOwnProfile() async {
    reads++;
    if (error case final failure?) throw failure;
    return profile!;
  }

  @override
  void close() {}

  @override
  Future<UserProfile> updateFullName(
    String fullName, {
    bool changePhoto = false,
    String? photoJpeg,
  }) => throw StateError('Sign-in must never write a profile');
}

class _SuccessfulGoogle extends _Auth {
  @override
  Future<void> completeGoogleSignIn(Uri link) async {}
}

void main() {
  final callback = Uri.parse('${AuthService.googleRedirect}?code=fake');

  for (final role in UserRole.values) {
    test('Google sign-in keeps the existing ${role.name} profile', () async {
      final profile = UserProfile(
        userId: 'existing-user-id',
        fullName: 'Test user',
        role: role,
        accountStatus: AccountStatus.active,
      );
      final profiles = _Profiles(profile: profile);
      final controller = SessionController(
        authService: _SuccessfulGoogle(),
        profileService: profiles,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.completeGoogleSignIn(callback);
      expect(controller.status, SessionStatus.authenticated);
      expect(controller.profile, same(profile));
      expect(profiles.reads, 1);
    });
  }

  test(
    'signup-disabled callback shows the unregistered-account message',
    () async {
      final auth = _Auth();
      final profiles = _Profiles();
      final controller = SessionController(
        authService: auth,
        profileService: profiles,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.completeGoogleSignIn(
        Uri.parse('${AuthService.googleRedirect}#error_code=signup_disabled'),
      );
      expect(controller.status, SessionStatus.signedOut);
      expect(controller.errorMessage, AuthService.googleUnregistered);
      expect(profiles.reads, 0);
    },
  );

  for (final code in ['PROFILE_REQUIRED', 'ACCOUNT_INACTIVE']) {
    test('Google session is signed out when backend returns $code', () async {
      final auth = _SuccessfulGoogle();
      final controller = SessionController(
        authService: auth,
        profileService: _Profiles(
          error: ApiException(
            statusCode: 403,
            code: code,
            message: 'Inactive account',
          ),
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.completeGoogleSignIn(callback);
      expect(controller.status, SessionStatus.signedOut);
      expect(controller.profile, isNull);
      expect(auth.signOuts, 1);
      expect(
        controller.errorMessage,
        code == 'PROFILE_REQUIRED'
            ? AuthService.googleUnregistered
            : 'Inactive account',
      );
    });
  }
}
