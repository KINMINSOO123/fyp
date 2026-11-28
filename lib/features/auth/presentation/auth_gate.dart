import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import '../../home/presentation/home_screen.dart';
import '../../home/presentation/role_navigation_controller.dart';
import '../application/session_controller.dart';
import '../data/auth_service.dart';
import '../data/password_recovery.dart';
import 'login_screen.dart';
import 'password_recovery_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final SessionController _sessionController;
  StreamSubscription<Uri>? _recoveryLinks;
  MaterialPageRoute<void>? _recoveryRoute;
  Uri? _lastRecoveryLink;
  Uri? _lastGoogleLink;

  @override
  void initState() {
    super.initState();

    _sessionController = SessionController();
    _sessionController.addListener(_syncNavigation);
    unawaited(_sessionController.initialize());
    if (PasswordRecovery.supported) {
      final links = AppLinks();
      _recoveryLinks = links.uriLinkStream.listen(
        _onAuthLink,
        onError: (Object _) {},
      );
      unawaited(_readInitialLink(links));
    }
  }

  Future<void> _readInitialLink(AppLinks links) async {
    try {
      final link = await links.getInitialLink();
      if (link != null) _onAuthLink(link);
    } on Exception {
      // Sign-in remains available if the platform cannot read an initial link.
    }
  }

  void _onAuthLink(Uri link) {
    if (!mounted) return;
    if (AuthService.isGoogleCallback(link)) {
      if (_lastGoogleLink == link) return;
      _lastGoogleLink = link;
      unawaited(_sessionController.completeGoogleSignIn(link));
      return;
    }
    _onRecoveryLink(link);
  }

  void _onRecoveryLink(Uri link) {
    if (!mounted || !PasswordRecovery.matches(link)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || link == _lastRecoveryLink) return;
      _lastRecoveryLink = link;
      _openRecovery(link: link);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _openRecovery({String email = '', Uri? link}) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final previous = _recoveryRoute;
    final route = MaterialPageRoute<void>(
      builder: (_) => PasswordRecoveryScreen(
        initialEmail: email,
        link: link,
        onLinkRequested: () => _lastRecoveryLink = null,
        onPasswordChanged: _sessionController.endSessionAfterPasswordReset,
      ),
    );
    _recoveryRoute = route;
    unawaited(navigator.push(route));
    if (previous != null && previous.isActive) navigator.removeRoute(previous);
  }

  void _syncNavigation() {
    final status = _sessionController.status;
    if (status != SessionStatus.authenticated &&
        status != SessionStatus.signingOut) {
      RoleNavigationController.instance.clear();
    }
  }

  @override
  void dispose() {
    _recoveryLinks?.cancel();
    _sessionController.removeListener(_syncNavigation);
    RoleNavigationController.instance.clear();
    _sessionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _sessionController,
      builder: (context, _) {
        final status = _sessionController.status;
        final profile = _sessionController.profile;

        if (status == SessionStatus.initializing ||
            status == SessionStatus.loadingProfile) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (status == SessionStatus.signedOut ||
            status == SessionStatus.signingIn) {
          return LoginScreen(
            sessionController: _sessionController,
            onGoogleSignIn: PasswordRecovery.supported
                ? () {
                    _lastGoogleLink = null;
                    return _sessionController.signInWithGoogle();
                  }
                : null,
            onForgotPassword: PasswordRecovery.supported
                ? (email) => _openRecovery(email: email)
                : null,
          );
        }

        if ((status == SessionStatus.authenticated ||
                status == SessionStatus.signingOut) &&
            profile != null) {
          return HomeScreen(
            profile: profile,
            sessionController: _sessionController,
          );
        }

        return Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cloud_off, size: 56),
                    const SizedBox(height: 16),
                    Text(
                      _sessionController.errorMessage ??
                          'Unable to load your account.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: () async {
                        await _sessionController.retryProfile();
                      },
                      child: const Text('Retry'),
                    ),
                    TextButton(
                      onPressed: () async {
                        await _sessionController.signOut();
                      },
                      child: const Text('Log Out'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
