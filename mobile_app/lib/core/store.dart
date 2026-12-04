import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';
import 'models.dart';
import 'notifications.dart';
import 'storage.dart';

/// Holds the session and the server address.
///
/// The token lives in platform secure storage, encrypted with a key held in
/// the Android Keystore, never in plain preferences. The password is never
/// stored at all: it is sent once and exchanged for a token.
class AppState extends ChangeNotifier {
  AppState({FlutterSecureStorage? storage, this.notifications})
      : _storage = storage ?? appStorage;

  final FlutterSecureStorage _storage;

  /// Null in widget tests, where there is no notification plugin to call.
  final Notifications? notifications;

  String? _token;
  User? _user;
  String _baseUrl = ApiClient.defaultBaseUrl;
  bool _ready = false;
  String? _pendingOpen;

  User? get user => _user;
  String get baseUrl => _baseUrl;
  bool get isReady => _ready;
  bool get isSignedIn => _token != null && _user != null;

  ApiClient get api => ApiClient(baseUrl: _baseUrl, token: _token);

  /// A notification the student tapped: `event:42` or `feed`. The home
  /// screen consumes it once the student is signed in.
  String? takePendingOpen() {
    final value = _pendingOpen;
    _pendingOpen = null;
    return value;
  }

  void openFromNotification(String payload) {
    _pendingOpen = payload;
    notifyListeners();
  }

  /// Restore a previous session, if the stored token is still valid.
  Future<void> bootstrap() async {
    try {
      _baseUrl =
          await _storage.read(key: StoreKeys.baseUrl) ?? ApiClient.defaultBaseUrl;
      _token = await _storage.read(key: StoreKeys.token);
    } catch (_) {
      // A corrupted keystore entry must not brick the app: start signed out.
      _token = null;
    }

    if (_token != null) {
      try {
        _user = await api.me();
      } on ApiException catch (e) {
        // Expired or revoked token. Clear it and show the sign-in screen.
        if (e.isAuthError) {
          await _clearSession();
        }
      }
    }
    _ready = true;
    notifyListeners();
    if (isSignedIn) _startNotifications();
  }

  Future<void> setBaseUrl(String url) async {
    _baseUrl = url.trim().replaceAll(RegExp(r'/+$'), '');
    await _storage.write(key: StoreKeys.baseUrl, value: _baseUrl);
    notifyListeners();
  }

  Future<void> signIn(String email, String password) async {
    final result = await ApiClient(baseUrl: _baseUrl).login(email, password);
    await _acceptSession(result.token, result.user);
  }

  Future<void> register({
    required String email,
    required String password,
    required String name,
    required String institution,
    int? graduationYear,
    required List<String> domains,
    required List<String> categories,
  }) async {
    final result = await ApiClient(baseUrl: _baseUrl).register(
      email: email,
      password: password,
      name: name,
      institution: institution,
      graduationYear: graduationYear,
      domains: domains,
      categories: categories,
    );
    await _acceptSession(result.token, result.user);
  }

  Future<void> _acceptSession(String token, User user) async {
    _token = token;
    _user = user;
    await _storage.write(key: StoreKeys.token, value: token);
    notifyListeners();
    _startNotifications();
  }

  void _startNotifications() {
    // Never let notification setup (a permission dialog, a slow network)
    // block or break signing in.
    notifications?.start(api).catchError((Object e) {
      debugPrint('notifications not started: $e');
    });
  }

  Future<void> refreshUser() async {
    _user = await api.me();
    notifyListeners();
  }

  Future<void> updateInterests({
    List<String>? domains,
    List<String>? categories,
  }) async {
    _user = await api.updateProfile(domains: domains, categories: categories);
    notifyListeners();
  }

  Future<void> updateProfile({
    String? name,
    String? institution,
    int? graduationYear,
  }) async {
    _user = await api.updateProfile(
      name: name,
      institution: institution,
      graduationYear: graduationYear,
    );
    notifyListeners();
  }

  Future<void> signOut() async {
    await _clearSession();
    notifyListeners();
  }

  Future<void> deleteAccount() async {
    await api.deleteAccount();
    await _clearSession();
    notifyListeners();
  }

  Future<void> _clearSession() async {
    _token = null;
    _user = null;
    _pendingOpen = null;
    await _storage.delete(key: StoreKeys.token);
    try {
      await notifications?.reset();
    } catch (_) {
      // Signing out must always succeed, even if the scheduler is unhappy.
    }
  }
}
