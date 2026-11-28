import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/network/api_exception.dart';
import '../domain/notification_models.dart';
import 'notification_service.dart';

class PushRegistrationManager {
  PushRegistrationManager._();
  static final instance = PushRegistrationManager._();

  StreamSubscription<String>? _refreshSubscription;
  String? _userId;
  String? _registrationId;
  String? _registeredToken;
  int _generation = 0;
  Future<void> _deviceOperation = Future.value();
  late final NotificationService _service = NotificationService();
  final _storage = SharedPreferencesAsync();
  String _storageKey(String userId) => 'fcm.registration.$userId';

  bool get available => Firebase.apps.isNotEmpty;

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _deviceOperation.then((_) => operation());
    _deviceOperation = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> start(String userId) async {
    if (!available || (_userId == userId && _registeredToken != null)) return;
    if (_userId != null && _userId != userId) await stop();
    _userId = userId;
    final generation = ++_generation;
    try {
      await _serialize(() async {
        String? saved;
        try {
          saved = await _storage.getString(_storageKey(userId));
        } catch (_) {}
        if (_generation == generation && _registrationId == null) {
          _registrationId = saved;
        }
      });
      if (_generation != generation) return;
      final preferences = await _service.preferences();
      if (_generation != generation) return;
      await updatePreferences(preferences);
    } catch (_) {
      // A later app resume or preference change retries registration.
    }
  }

  Future<void> updatePreferences(
    List<NotificationPreference> preferences,
  ) async {
    if (!available || _userId == null) return;
    final generation = ++_generation;
    final userId = _userId!;
    final previousSubscription = _refreshSubscription;
    _refreshSubscription = null;
    await previousSubscription?.cancel();
    if (_generation != generation) return;
    if (!preferences.any((preference) => preference.pushEnabled)) {
      await _serialize(() => _revoke(userId));
      return;
    }
    final messaging = FirebaseMessaging.instance;
    final permission = await messaging.requestPermission();
    if (_generation != generation) return;
    if (permission.authorizationStatus != AuthorizationStatus.authorized &&
        permission.authorizationStatus != AuthorizationStatus.provisional) {
      await _serialize(() => _revoke(userId));
      return;
    }

    _refreshSubscription = messaging.onTokenRefresh.listen((token) async {
      try {
        await _register(messaging, token, generation);
      } catch (_) {
        if (_generation == generation) _registeredToken = null;
        // The next app resume retries without blocking the inbox.
      }
    });
    await _register(messaging, await messaging.getToken(), generation);
  }

  Future<void> _register(
    FirebaseMessaging messaging,
    String? token,
    int generation,
  ) => _serialize(() async {
    if (_generation != generation ||
        token == null ||
        token.isEmpty ||
        token == _registeredToken) {
      return;
    }
    final userId = _userId!;
    try {
      _registrationId = await _service.registerToken(
        token,
        previousId: _registrationId,
      );
      _registeredToken = token;
    } on ApiException catch (error) {
      if (error.code != 'FCM_TOKEN_OWNED_BY_OTHER_USER') rethrow;
      // Keep the old account's history intact and create a fresh device token.
      if (_generation != generation) return;
      await messaging.deleteToken();
      if (_generation != generation) return;
      final replacement = await messaging.getToken();
      if (_generation != generation ||
          replacement == null ||
          replacement == token) {
        return;
      }
      _registrationId = await _service.registerToken(
        replacement,
        previousId: _registrationId,
      );
      _registeredToken = replacement;
    }
    try {
      await _storage.setString(_storageKey(userId), _registrationId!);
    } catch (_) {
      // The in-memory registration can still be revoked in this session.
    }
  });

  Future<void> _revoke(String userId) async {
    var id = _registrationId;
    try {
      id ??= await _storage.getString(_storageKey(userId));
    } catch (_) {}
    _registrationId = null;
    _registeredToken = null;
    if (id != null) {
      try {
        await _service.deactivateToken(id);
        await _storage.remove(_storageKey(userId));
      } on ApiException catch (error) {
        if (error.code == 'FCM_TOKEN_NOT_FOUND') {
          try {
            await _storage.remove(_storageKey(userId));
          } catch (_) {}
        }
      } catch (_) {}
    }
    if (available) {
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    final userId = _userId;
    if (userId == null) return;
    _generation++;
    _userId = null;
    final subscription = _refreshSubscription;
    _refreshSubscription = null;
    await subscription?.cancel();
    // Finish any in-flight registration before clearing it. Explicit logout
    // waits for this while the previous user's API session is still available.
    await _serialize(() => _revoke(userId));
  }
}
