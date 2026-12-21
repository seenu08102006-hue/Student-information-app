import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';
import 'models.dart';
import 'notifications.dart';
import 'storage.dart';

/// Where the session is persisted. Overridden in tests.
final storageProvider = Provider<FlutterSecureStorage>((ref) => appStorage);

/// The notification system. Null in widget tests, where there is no plugin to
/// call; main() overrides it with the real one.
final notificationsProvider = Provider<Notifications?>((ref) => null);

/// Everything the app knows about who is signed in and which server it talks to.
@immutable
class SessionState {
  const SessionState({
    this.ready = false,
    this.baseUrl = ApiClient.defaultBaseUrl,
    this.token,
    this.user,
    this.pendingOpen,
    this.introSeen = false,
  });

  /// False until the stored session has been checked, so the app shows a
  /// splash instead of flashing the sign-in screen.
  final bool ready;
  final String baseUrl;
  final String? token;
  final User? user;

  /// A tapped notification waiting to be acted on: `event:42` or `feed`.
  final String? pendingOpen;

  /// The onboarding slides were shown on this phone, or the student has
  /// signed in here before. Signed-out first launches see them once.
  final bool introSeen;

  bool get isSignedIn => token != null && user != null;

  SessionState copyWith({
    bool? ready,
    String? baseUrl,
    String? token,
    User? user,
    String? pendingOpen,
    bool? introSeen,
    bool clearSession = false,
    bool clearPending = false,
  }) =>
      SessionState(
        ready: ready ?? this.ready,
        baseUrl: baseUrl ?? this.baseUrl,
        token: clearSession ? null : (token ?? this.token),
        user: clearSession ? null : (user ?? this.user),
        pendingOpen: clearPending ? null : (pendingOpen ?? this.pendingOpen),
        introSeen: introSeen ?? this.introSeen,
      );
}

/// Session logic. The token lives in platform secure storage, encrypted with a
/// key held in the Android Keystore, never in plain preferences. The password
/// is never stored at all: it is sent once and exchanged for a token.
class SessionNotifier extends Notifier<SessionState> {
  FlutterSecureStorage get _storage => ref.read(storageProvider);
  Notifications? get _notifications => ref.read(notificationsProvider);

  @override
  SessionState build() => const SessionState();

  ApiClient get _api => ApiClient(
        token: state.token,
        onSessionChanged: storeRenewedSession,
        readStoredSession: () => _storage.read(key: StoreKeys.token),
      );
  ApiClient get _guestApi => ApiClient();

  /// Restore a previous session, if it is still valid.
  ///
  /// [minimumSplash] keeps the splash up long enough for its animation, so a
  /// fast start does not flash it.
  Future<void> bootstrap({Duration minimumSplash = Duration.zero}) async {
    final splash = Future<void>.delayed(minimumSplash);
    String? token;
    var introSeen = false;
    try {
      token = await _storage.read(key: StoreKeys.token);
      introSeen = await _storage.read(key: StoreKeys.introSeen) == '1';
    } catch (_) {
      // A corrupted keystore entry must not brick the app: start signed out.
      token = null;
    }
    if (token != null && AuthSession.decode(token) == null) {
      // A login from the old StudentPulse server: it cannot be carried over.
      await _storage.delete(key: StoreKeys.token);
      token = null;
    }
    state = state.copyWith(token: token, introSeen: introSeen || token != null);

    User? user;
    if (token != null) {
      try {
        user = await _api.me();
      } on ApiException catch (e) {
        // Expired or revoked login (or a deleted account): sign in again.
        if (e.isAuthError || e.statusCode == 403) {
          await _storage.delete(key: StoreKeys.token);
          state = state.copyWith(clearSession: true);
        }
        // Any other failure (no network): stay signed in; screens will retry.
      }
    }
    await splash;
    state = state.copyWith(ready: true, user: user);
    if (state.isSignedIn) _startNotifications();
  }

  /// The onboarding slides were shown: next time start at sign-in.
  Future<void> markIntroSeen() async {
    try {
      await _storage.write(key: StoreKeys.introSeen, value: '1');
    } catch (_) {}
    state = state.copyWith(introSeen: true);
  }

  /// Stores a session the client renewed on its own. Refresh tokens are
  /// single-use, so losing the new one would sign the student out.
  Future<void> storeRenewedSession(String encoded) async {
    final current = AuthSession.decode(state.token);
    final next = AuthSession.decode(encoded);
    if (current == null || next == null || (current.subject != null && current.subject != next.subject)) return;
    try {
      await _storage.write(key: StoreKeys.token, value: encoded);
    } catch (_) {}
    if (state.token != null) state = state.copyWith(token: encoded);
  }

  Future<void> signIn(String email, String password) async {
    await _acceptSession(await _guestApi.login(email, password));
  }

  /// Creates the account. Returns true when the emailed code must be entered
  /// next (see [verifySignupCode]); false when the student is signed in.
  Future<bool> register({
    required String email,
    required String password,
    required String name,
    required String institution,
    int? graduationYear,
    required List<String> domains,
    required List<String> categories,
    ProfileDetails details = const ProfileDetails(),
  }) async {
    final result = await _guestApi.register(
      email: email,
      password: password,
      name: name,
      institution: institution,
      graduationYear: graduationYear,
      domains: domains,
      categories: categories,
      degree: details.degree,
      department: details.department,
      academicYear: details.academicYear,
      skills: details.skills,
    );
    final session = result.session;
    if (session == null) return true;
    await _acceptSession(session);
    return false;
  }

  /// Confirms the account with the emailed code and signs in.
  Future<void> verifySignupCode(String email, String code) async {
    await _acceptSession(await _guestApi.verifyEmailCode(email, code));
  }

  Future<void> _acceptSession(AuthSession session) async {
    var latest = session.encode();
    final user = await ApiClient(
      token: latest,
      onSessionChanged: (renewed) => latest = renewed,
    ).me();
    await _accept(latest, user);
  }

  Future<void> _accept(String token, User user) async {
    await _storage.write(key: StoreKeys.token, value: token);
    try {
      await _storage.write(key: StoreKeys.introSeen, value: '1');
    } catch (_) {}
    state = state.copyWith(token: token, user: user, ready: true, introSeen: true);
    _startNotifications();
  }

  void _startNotifications() {
    // Never let notification setup (a permission dialog, a slow network)
    // block or break signing in.
    _notifications?.start(_api).catchError((Object e) {
      debugPrint('notifications not started: $e');
    });
  }

  Future<void> refreshUser() async {
    final owner = state.user?.id;
    final user = await _api.me();
    if (owner != null && state.user?.id == owner && user.id == owner) {
      state = state.copyWith(user: user);
    }
  }

  /// Saves the profile setup (name, college and study details).
  Future<void> updateDetails({required String name, required ProfileDetails details}) async {
    final user = await _api.updateProfile(
      name: name,
      institution: details.institution,
      degree: details.degree,
      department: details.department,
      academicYear: details.academicYear,
      skills: details.skills,
    );
    state = state.copyWith(user: user);
  }

  Future<void> updateInterests({
    List<String>? domains,
    List<String>? categories,
  }) async {
    final user = await _api.updateProfile(domains: domains, categories: categories);
    state = state.copyWith(user: user);
  }

  /// Sets a new password with an emailed code, then signs in with it.
  Future<void> resetPassword(String email, String code, String next) async {
    await _acceptSession(await _guestApi.resetPassword(email, code, next));
  }

  /// Changes the password; other devices are signed out.
  Future<void> changePassword(String current, String next) async {
    final email = state.user?.email ?? '';
    await _acceptSession(await _api.changePassword(email, current, next));
  }

  Future<void> signOut() async {
    await _api.logout();
    await _clear();
  }

  /// Sign out on every device, then here.
  Future<void> signOutEverywhere() async {
    await _api.logoutEverywhere();
    await _clear();
  }

  Future<void> deleteAccount() async {
    await _api.deleteAccount();
    await _clear();
  }

  Future<void> _clear() async {
    final userId = state.user?.id;
    if (userId != null) {
      try { await _storage.delete(key: 'goals_cache_$userId'); } catch (_) {}
      try { await _storage.delete(key: 'entitlement_cache_$userId'); } catch (_) {}
    }
    await _storage.delete(key: StoreKeys.token);
    state = state.copyWith(clearSession: true, clearPending: true);
    try {
      await _notifications?.reset();
    } catch (_) {
      // Signing out must always succeed, even if the scheduler is unhappy.
    }
  }

  /// A notification the student tapped.
  void openFromNotification(String payload) {
    state = state.copyWith(pendingOpen: payload);
  }

  void consumePendingOpen() {
    if (state.pendingOpen != null) state = state.copyWith(clearPending: true);
  }
}

final sessionProvider =
    NotifierProvider<SessionNotifier, SessionState>(SessionNotifier.new);

/// What the profile setup collects besides the name. All optional.
@immutable
class ProfileDetails {
  const ProfileDetails({
    this.institution = '',
    this.degree = '',
    this.department = '',
    this.academicYear = '',
    this.skills = const [],
  });

  factory ProfileDetails.of(User user) => ProfileDetails(
        institution: user.institution,
        degree: user.degree,
        department: user.department,
        academicYear: user.academicYear,
        skills: user.skills,
      );

  final String institution;
  final String degree;
  final String department;
  final String academicYear;
  final List<String> skills;

  bool get isEmpty =>
      institution.isEmpty && degree.isEmpty && department.isEmpty && academicYear.isEmpty && skills.isEmpty;

  ProfileDetails copyWith({
    String? institution,
    String? degree,
    String? department,
    String? academicYear,
    List<String>? skills,
  }) =>
      ProfileDetails(
        institution: institution ?? this.institution,
        degree: degree ?? this.degree,
        department: department ?? this.department,
        academicYear: academicYear ?? this.academicYear,
        skills: skills ?? this.skills,
      );
}

/// A client that follows the session: new login, new client.
final apiProvider = Provider<ApiClient>((ref) {
  final token = ref.watch(sessionProvider.select((s) => s.token));
  return ApiClient(
    token: token,
    onSessionChanged: ref.read(sessionProvider.notifier).storeRenewedSession,
    readStoredSession: () => ref.read(storageProvider).read(key: StoreKeys.token),
  );
});

/// The signed-in student. Throws if nobody is signed in, which the router
/// prevents: signed-out users never reach screens that call this.
final userProvider = Provider<User>((ref) {
  final user = ref.watch(sessionProvider.select((s) => s.user));
  if (user == null) throw StateError('No signed-in user');
  return user;
});

/// Bumped each time the Saved tab is opened, so it reloads what was
/// bookmarked from other tabs in the meantime.
class RefreshCounter extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final savedRefreshProvider = NotifierProvider<RefreshCounter, int>(RefreshCounter.new);
