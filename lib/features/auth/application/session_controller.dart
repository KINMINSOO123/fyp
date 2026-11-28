import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/network/api_exception.dart';
import '../../profile/data/profile_service.dart';
import '../../profile/domain/user_profile.dart';
import '../../notifications/data/push_registration_manager.dart';
import '../data/auth_service.dart';

enum SessionStatus {
  initializing,
  signedOut,
  signingIn,
  loadingProfile,
  authenticated,
  signingOut,
  failure,
}

class SessionController extends ChangeNotifier {
  SessionController({AuthService? authService, ProfileService? profileService})
    : _authService = authService ?? AuthService(),
      _profileService = profileService ?? ProfileService();

  final AuthService _authService;
  final ProfileService _profileService;

  bool _isUpdatingProfile = false;
  String? _profileUpdateError;

  bool get isUpdatingProfile => _isUpdatingProfile;
  String? get profileUpdateError => _profileUpdateError;

  StreamSubscription<AuthState>? _authSubscription;

  SessionStatus _status = SessionStatus.initializing;
  UserProfile? _profile;
  String? _errorMessage;

  SessionStatus get status => _status;
  UserProfile? get profile => _profile;
  String? get errorMessage => _errorMessage;
  bool _waitingForGoogle = false;
  bool _googleCancelled = false;
  bool get waitingForGoogle => _waitingForGoogle;

  Future<void> signInWithGoogle() async {
    if (_status != SessionStatus.signedOut) return;
    _googleCancelled = false;
    _waitingForGoogle = true;
    _status = SessionStatus.signingIn;
    _errorMessage = null;
    notifyListeners();
    try {
      await _authService.openGoogleSignIn();
    } on Exception {
      if (_waitingForGoogle) _failGoogle(AuthService.googleRetry);
    }
  }

  void cancelGoogleSignIn() {
    if (!_waitingForGoogle) return;
    _googleCancelled = true;
    _failGoogle(null);
  }

  Future<void> completeGoogleSignIn(Uri link) async {
    if (_googleCancelled ||
        (_status != SessionStatus.signedOut && !_waitingForGoogle)) {
      return;
    }
    _waitingForGoogle = false;
    _status = SessionStatus.signingIn;
    _errorMessage = null;
    notifyListeners();
    try {
      await _authService.completeGoogleSignIn(link);
      await _loadProfile(googleSignIn: true);
    } on AuthServiceException catch (error) {
      _failGoogle(error.message);
    } on Exception {
      _failGoogle(AuthService.googleRetry);
    }
  }

  void _failGoogle(String? message) {
    _waitingForGoogle = false;
    _errorMessage = message;
    _status = SessionStatus.signedOut;
    notifyListeners();
  }

  Future<void> endSessionAfterPasswordReset(String userId) async {
    if (_authService.currentSession?.user.id == userId) {
      await signOut();
    }
  }

  Future<void> initialize() async {
    _authSubscription = _authService.authStateChanges.listen(
      (authState) {
        if (authState.event == AuthChangeEvent.signedOut) {
          unawaited(PushRegistrationManager.instance.stop());
          _profile = null;
          _status = SessionStatus.signedOut;
          notifyListeners();
        }
      },
      onError: (Object _, StackTrace _) {
        _errorMessage = 'Authentication status could not be updated.';
        _status = SessionStatus.failure;
        notifyListeners();
      },
    );

    if (_authService.currentSession == null) {
      _status = SessionStatus.signedOut;
      notifyListeners();
      return;
    }

    await _loadProfile(restoringSession: true);
  }

  Future<void> signIn({required String email, required String password}) async {
    _status = SessionStatus.signingIn;
    _errorMessage = null;
    notifyListeners();

    try {
      await _authService.signIn(email: email, password: password);

      await _loadProfile();
    } on AuthServiceException catch (error) {
      _profile = null;
      _errorMessage = error.message;
      _status = SessionStatus.signedOut;
      notifyListeners();
    }
  }

  Future<void> retryProfile() async {
    if (_authService.currentSession == null) {
      _status = SessionStatus.signedOut;
      notifyListeners();
      return;
    }

    await _loadProfile();
  }

  Future<void> signOut() async {
    if (_status == SessionStatus.signingOut) return;
    _status = SessionStatus.signingOut;
    _errorMessage = null;
    notifyListeners();

    try {
      await PushRegistrationManager.instance.stop();
      await _authService.signOut();
    } on AuthServiceException catch (error) {
      _errorMessage = error.message;
      _status = SessionStatus.authenticated;
      if (_profile case final profile?) {
        unawaited(PushRegistrationManager.instance.start(profile.userId));
      }
      notifyListeners();
      return;
    }

    _profile = null;
    _status = SessionStatus.signedOut;
    notifyListeners();
  }

  Future<void> _loadProfile({
    bool restoringSession = false,
    bool googleSignIn = false,
  }) async {
    _status = SessionStatus.loadingProfile;
    _errorMessage = null;
    notifyListeners();

    try {
      _profile = await _profileService.getOwnProfile();
      _status = SessionStatus.authenticated;
      notifyListeners();
    } on ApiException catch (error) {
      if (error.statusCode == 401 ||
          error.code == 'PROFILE_REQUIRED' ||
          error.code == 'ACCOUNT_INACTIVE') {
        try {
          await _authService.signOut();
        } on AuthServiceException {
          // The local application still rejects this session.
        }

        _profile = null;
        _errorMessage = googleSignIn && error.code == 'PROFILE_REQUIRED'
            ? AuthService.googleUnregistered
            : restoringSession &&
                  error.statusCode == 401 &&
                  error.code != 'PROFILE_REQUIRED' &&
                  error.code != 'ACCOUNT_INACTIVE'
            ? null
            : error.message;
        _status = SessionStatus.signedOut;
        notifyListeners();
        return;
      }

      _errorMessage = error.message;
      _status = SessionStatus.failure;
      notifyListeners();
    } on FormatException {
      _errorMessage = 'The server returned invalid profile information.';
      _status = SessionStatus.failure;
      notifyListeners();
    }
  }

  Future<bool> updateFullName(
    String fullName, {
    bool changePhoto = false,
    String? photoJpeg,
  }) async {
    if (_profile == null) {
      return false;
    }

    _isUpdatingProfile = true;
    _profileUpdateError = null;
    notifyListeners();

    try {
      _profile = await _profileService.updateFullName(
        fullName,
        changePhoto: changePhoto,
        photoJpeg: photoJpeg,
      );

      return true;
    } on ApiException catch (error) {
      _profileUpdateError = error.message;

      if (error.statusCode == 401 || error.code == 'ACCOUNT_INACTIVE') {
        try {
          await _authService.signOut();
        } on AuthServiceException {
          // The local application still rejects the session.
        }

        _profile = null;
        _status = SessionStatus.signedOut;
      }

      return false;
    } on FormatException {
      _profileUpdateError = 'The server returned invalid profile information.';
      return false;
    } finally {
      _isUpdatingProfile = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _profileService.close();
    super.dispose();
  }
}
