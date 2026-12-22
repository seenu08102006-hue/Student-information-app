import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import 'brand.dart';
import 'coverage.dart';
import 'models.dart';

/// A Supabase login: a short-lived access token (about an hour) plus the
/// refresh token that renews it. Stored encrypted as one JSON string.
class AuthSession {
  AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;

  /// Unix seconds.
  final int expiresAt;

  factory AuthSession.fromAuthResponse(Map<String, dynamic> json) {
    final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 3600;
    return AuthSession(
      accessToken: json['access_token'] as String,
      refreshToken: (json['refresh_token'] ?? '') as String,
      expiresAt:
          (json['expires_at'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch ~/ 1000 + expiresIn,
    );
  }

  /// Identity comparison only; authorization still happens on the server.
  String? get subject {
    try {
      final parts = accessToken.split('.');
      return (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map)['sub'] as String?;
    } catch (_) { return null; }
  }

  String encode() => jsonEncode({
    'access': accessToken,
    'refresh': refreshToken,
    'expires_at': expiresAt,
  });

  /// Null for anything that is not a stored session, including the plain
  /// tokens of the old StudentPulse server: those students sign in again.
  static AuthSession? decode(String? raw) {
    if (raw == null || raw.isEmpty || !raw.startsWith('{')) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return AuthSession(
        accessToken: json['access'] as String,
        refreshToken: (json['refresh'] ?? '') as String,
        expiresAt: (json['expires_at'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Renew a minute early so a request never races the expiry.
  bool get expiresSoon =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000 >= expiresAt - 60;
}

/// What sign-up produced: a session straight away, or a code to confirm first.
class SignUpResult {
  SignUpResult({this.session, this.needsCode = false});
  final AuthSession? session;
  final bool needsCode;
}

/// Talks to Supabase: its Auth service for accounts and codes, and the
/// StudentPulse database functions (supabase/schema.sql) for everything else.
///
/// The app holds only the public anon key. What a signed-in student may do
/// is decided in the database, per student, not here.
class ApiClient {
  ApiClient({
    String baseUrl = defaultBaseUrl,
    String anonKey = defaultAnonKey,
    this.token,
    this.onSessionChanged,
    this.readStoredSession,
    Dio? dio,
  }) : baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
       anonKey = anonKey.trim(),
       _session = AuthSession.decode(token),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 20),
               sendTimeout: const Duration(seconds: 20),
               // Handle every status ourselves so server messages reach the UI.
               validateStatus: (_) => true,
             ),
           );

  /// Set at build time: build_apk.ps1 -SupabaseUrl ... -SupabaseAnonKey ...
  static const defaultBaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const defaultAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Legacy anon keys are JWTs (three dot-separated parts starting "eyJ").
  bool get _anonKeyIsJwt =>
      anonKey.startsWith('eyJ') && anonKey.split('.').length == 3;

  static bool get isConfigured =>
      defaultBaseUrl.isNotEmpty && defaultAnonKey.isNotEmpty;

  final String baseUrl;
  final String anonKey;

  /// The stored session (AuthSession.encode()), or null when signed out.
  final String? token;

  /// Called with the new encoded session whenever it is renewed, so the
  /// caller can store it. Refresh tokens are single-use.
  final void Function(String encoded)? onSessionChanged;

  /// Reads the session as stored right now. The background check runs in
  /// its own isolate and may renew the login while this client still holds
  /// the old one; renewing with that spent refresh token would make Supabase
  /// treat it as stolen and end the login. So before renewing, the client
  /// takes up a newer stored session instead.
  final Future<String?> Function()? readStoredSession;

  final Dio _dio;
  AuthSession? _session;

  // --- transport -------------------------------------------------------------

  Future<Response<dynamic>> _raw(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
    String? bearer,
  }) async {
    if (baseUrl.isEmpty || anonKey.isEmpty) {
      throw ApiException(
        'This copy of the app was built without its server details. '
        'Rebuild it with build_apk.ps1 -SupabaseUrl and -SupabaseAnonKey.',
      );
    }
    final params = <String, dynamic>{};
    query?.forEach((key, value) {
      if (value != null && '$value'.isNotEmpty) params[key] = value;
    });
    try {
      return await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: params.isEmpty ? null : params,
        options: Options(
          method: method,
          receiveTimeout: path == '/functions/v1/ai-assistant-v2' ? const Duration(seconds: 45) : null,
          headers: {
            'apikey': anonKey,
            // A student's login when signed in. Signed out, only the old JWT
            // anon keys may also go here; the new sb_publishable_ keys are not
            // tokens and must travel in `apikey` alone.
            if (bearer != null || _anonKeyIsJwt)
              'Authorization': 'Bearer ${bearer ?? anonKey}',
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          },
        ),
      );
    } on DioException catch (e) {
      throw ApiException(_friendly(e));
    }
  }

  /// A request as the signed-in student, renewing the session when needed.
  Future<dynamic> _asUser(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
  }) async {
    final session = _session;
    if (session == null) {
      throw ApiException('Please sign in again.', statusCode: 401);
    }
    if (session.expiresSoon) await _refresh();
    var response = await _raw(
      method,
      path,
      query: query,
      body: body,
      bearer: _session!.accessToken,
    );
    if (response.statusCode == 401 && await _refresh()) {
      response = await _raw(
        method,
        path,
        query: query,
        body: body,
        bearer: _session!.accessToken,
      );
    }
    return _unwrap(response);
  }

  /// The signed-in student's access token, renewed first if it is about to
  /// expire. Null when signed out. Used by the Realtime connection.
  Future<String?> freshAccessToken() async {
    final session = _session;
    if (session == null) return null;
    if (session.expiresSoon) await _refresh();
    return _session?.accessToken;
  }

  /// A request with only the public key (sign-in, sign-up, codes).
  Future<dynamic> _asGuest(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
  }) async => _unwrap(await _raw(method, path, query: query, body: body));

  Future<bool> _refresh() async {
    final stored = await _newerStoredSession();
    if (stored != null) {
      _session = stored;
      onSessionChanged?.call(stored.encode());
      if (!stored.expiresSoon) return true;
    }
    final session = _session;
    if (session == null || session.refreshToken.isEmpty) return false;
    final response = await _raw(
      'POST',
      '/auth/v1/token',
      query: {'grant_type': 'refresh_token'},
      body: {'refresh_token': session.refreshToken},
    );
    final status = response.statusCode ?? 0;
    if (status >= 200 && status < 300 && response.data is Map) {
      _session = AuthSession.fromAuthResponse(
        Map<String, dynamic>.from(response.data as Map),
      );
      onSessionChanged?.call(_session!.encode());
      return true;
    }
    if (status == 400 || status == 401 || status == 403) {
      // Refresh token revoked or expired (signed out everywhere, password
      // reset, account deleted): this login is over.
      throw ApiException('Please sign in again.', statusCode: 401);
    }
    return false;
  }

  /// The stored session when another copy of the app renewed it since this
  /// client was made, otherwise null.
  Future<AuthSession?> _newerStoredSession() async {
    final read = readStoredSession;
    if (read == null) return null;
    String? raw;
    try {
      raw = await read();
    } catch (_) {
      return null;
    }
    final stored = AuthSession.decode(raw);
    if (stored == null || stored.refreshToken.isEmpty) return null;
    if (_session?.subject != null && stored.subject != _session?.subject) {
      throw ApiException('Account changed. Sign in again.', statusCode: 401);
    }
    return stored.refreshToken == _session?.refreshToken ? null : stored;
  }

  dynamic _unwrap(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    if (status >= 200 && status < 300) return response.data;
    throw _error(response.data, status);
  }

  /// Supabase Auth and the database answer errors in different shapes;
  /// either way the student sees one plain sentence.
  static ApiException _error(dynamic data, int status) {
    String? code;
    String? message;
    if (data is Map) {
      code =
          (data['error_code'] ?? (data['code'] is String ? data['code'] : null))
              as String?;
      message =
          (data['msg'] ??
                  data['message'] ??
                  data['error_description'] ??
                  data['error'])
              as String?;
    }
    final friendly = _authMessages[code];
    if (friendly != null) message = friendly;
    if (status == 429 && friendly == null) {
      message = 'Too many attempts. Wait a minute and try again.';
    }
    // Supabase answers 500 "Error sending confirmation email" when its mail
    // provider rejects the message. Nothing the student typed is wrong.
    if (status >= 500 &&
        friendly == null &&
        message != null &&
        RegExp(r'email|smtp|mail', caseSensitive: false).hasMatch(message)) {
      message =
          'We could not send the email right now. Wait a few minutes and '
          'tap Resend code, or try again later.';
    }
    if (message == null || message.isEmpty) {
      message = 'Request failed ($status).';
    }
    // PostgREST answers a missing/expired login with 401, or with 42501
    // ("Please sign in again.") from the database.
    final authProblem = status == 401 || code == '42501' || code == 'PGRST301';
    return ApiException(
      message,
      statusCode: authProblem ? 401 : status,
      code: code,
    );
  }

  static const _authMessages = <String, String>{
    'invalid_credentials': 'Incorrect email or password.',
    'email_not_confirmed':
        'Confirm your email first: enter the code we sent you.',
    'user_already_exists':
        'An account with that email already exists. Sign in instead.',
    'email_exists':
        'An account with that email already exists. Sign in instead.',
    'otp_expired': 'That code is wrong or has expired. Request a new one.',
    'over_email_send_rate_limit':
        'Too many emails sent. Wait a minute, then ask for a new code.',
    'over_request_rate_limit':
        'Too many attempts. Wait a minute and try again.',
    'weak_password':
        'Choose a stronger password: at least 8 characters, with letters and '
        'numbers.',
    'same_password': 'The new password must be different from the old one.',
    'signup_disabled': 'New sign-ups are closed right now.',
    'user_banned': 'This account has been disabled.',
    'email_address_invalid': 'Enter a valid email address.',
    'validation_failed': 'Check the email address and password.',
    // A database function the app needs is missing: the project's database
    // has not been set up yet (or is older than this app).
    'PGRST202':
        '$appName is not ready yet: its database is still being set up. '
        'Try again in a few minutes.',
  };

  static String _friendly(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'The server took too long to answer. Check your connection and try again.';
      case DioExceptionType.connectionError:
        return 'Cannot reach the server. Check your internet connection.';
      default:
        return 'Network error: ${e.message ?? 'unknown problem'}';
    }
  }

  Future<Map<String, dynamic>> _rpc(
    String name, [
    Map<String, dynamic>? args,
  ]) async {
    final result = await _asUser(
      'POST',
      '/rest/v1/rpc/$name',
      body: args ?? const {},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  /// Source coverage per category (sp_category_status). Empty on a database
  /// that does not have the source registry yet.
  Future<List<CategoryStatus>> categoryStatus() async {
    final result = await _asUser('POST', '/rest/v1/rpc/sp_category_status', body: const {});
    if (result is! List) return const [];
    return [
      for (final row in result)
        if (row is Map) CategoryStatus.fromJson(Map<String, dynamic>.from(row)),
    ];
  }

  /// A student reports a broken official link ('broken_link') or wrong
  /// details ('incorrect_info') for one item.
  Future<void> reportEvent(int id, String kind, {String note = ''}) async {
    await _rpc('sp_report_event', {'p_id': id, 'p_kind': kind, 'p_note': note});
  }

  /// Suggest an opportunity; it waits for review and is never published
  /// directly.
  Future<void> submitOpportunity(Map<String, dynamic> data) async {
    await _rpc('sp_submit_opportunity', {'p': data});
  }

  /// An organizer asks to publish directly. Returns whether the account's
  /// email is on the organization's domain (speeds up verification).
  Future<bool> requestPublisher(String organization, String website, String domain) async {
    final result = await _rpc('sp_request_publisher', {
      'p_organization': organization,
      'p_website': website,
      'p_domain': domain,
    });
    return result['email_domain_match'] == true;
  }

  // --- administrators (server-checked; students are refused) ---------------
  Future<bool> isAdmin() async =>
      await _asUser('POST', '/rest/v1/rpc/sp_is_admin', body: const {}) == true;
  Future<Map<String, dynamic>> adminOverview() => _rpc('sp_admin_overview');
  Future<void> adminSetSource(String id, {bool? enabled, bool retry = false}) async {
    await _rpc('sp_admin_source_set', {'p_id': id, 'p_enabled': enabled, 'p_retry': retry});
  }
  Future<List<Map<String, dynamic>>> adminReports() async {
    final result = await _asUser('POST', '/rest/v1/rpc/sp_admin_reports', body: const {});
    return [for (final r in (result as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
  }
  Future<void> adminResolveReports(int eventId, {required bool hide}) async {
    await _rpc('sp_admin_resolve_reports', {'p_event': eventId, 'p_hide': hide});
  }
  Future<Map<String, dynamic>> adminQueue() => _rpc('sp_admin_queue');
  Future<Map<String, dynamic>> adminReviewSubmission(int id, {required bool approve}) =>
      _rpc('sp_admin_review_submission', {'p_id': id, 'p_approve': approve});
  Future<Map<String, dynamic>> adminReviewPublisher(int id, {required bool approve}) =>
      _rpc('sp_admin_review_publisher', {'p_id': id, 'p_approve': approve});
  /// Confirm an uncertain category (no [category]) or file the item under
  /// another one.
  Future<void> adminReviewCategory(int eventId, {String? category}) async {
    await _rpc('sp_admin_review_category', {'p_event': eventId, 'p_category': category});
  }

  // My Goals uses the existing authenticated request/refresh path.
  Future<Map<String, dynamic>> goals() => _rpc('sp_goals_list');
  Future<Map<String, dynamic>> generateGoal(Map<String, dynamic> goal, String key) async =>
      Map<String, dynamic>.from(await _asUser('POST', '/functions/v1/generate-roadmap',
        body: {'goal': goal, 'request_key': key}) as Map);
  Future<void> goalStatus(String id, String status) async {
    await _rpc('sp_goal_status', {'p_goal': id, 'p_status': status});
  }
  Future<void> deleteGoal(String id) async {
    await _rpc('sp_goal_delete', {'p_goal': id});
  }
  Future<void> goalTask(String id, int day, int task, String state, {String? date, String note = ''}) async {
    await _rpc('sp_goal_task_state', {'p_goal': id, 'p_day': day, 'p_task': task,
      'p_state': state, 'p_date': date, 'p_note': note});
  }
  Future<Map<String, dynamic>> goalActivity(String id) => _rpc('sp_goal_activity', {'p_goal': id});
  Future<Map<String, dynamic>> goalTimer(String id, int day, int task, String action, {int seconds = 0}) =>
      _rpc('sp_goal_timer', {'p_goal': id, 'p_day': day, 'p_task': task, 'p_action': action, 'p_seconds': seconds});
  Future<Map<String, dynamic>> goalResource(String id, String action, {String? resourceId, Map<String, dynamic> data = const {}}) =>
      _rpc('sp_goal_resource', {'p_goal': id, 'p_action': action, 'p_id': resourceId, 'p_data': data});
  Future<Map<String, dynamic>> goalFile(String goal, String action, {String? id, String? name, String? mime, String? content}) =>
      _rpc('sp_goal_file', {'p_goal':goal,'p_action':action,'p_id':id,'p_name':name,'p_mime':mime,'p_content':content});
  Future<Map<String, dynamic>> goalSchedule(String goal, int days, int minutes, {String? token}) =>
      _rpc('sp_goal_schedule', {'p_goal':goal,'p_duration':days,'p_minutes':minutes,'p_token':token});
  Future<Map<String, dynamic>> goalAiHistory(String id,String action,{String? itemId,List<int>? answers}) =>
      _rpc('sp_goal_ai_history',{'p_goal':id,'p_action':action,'p_id':itemId,'p_answers':answers});
  Future<Map<String, dynamic>> goalReminder(String date, String time) => _rpc('sp_goal_reminder', {'p_date':date, 'p_time':time});
  Future<Map<String, dynamic>> assistantManage(String action, [Map<String, dynamic> data = const {}]) =>
      _rpc('sp_assistant_manage', {'p_action': action, 'p_data': data});
  Future<Map<String, dynamic>> assistantAsk(Map<String, dynamic> data) async =>
      Map<String, dynamic>.from(await _asUser('POST', '/functions/v1/ai-assistant-v2', body: data) as Map);
  Future<Map<String, dynamic>> assistantRoadmap(String id, {bool apply = false, int offset = 0}) =>
      _rpc('sp_assistant_roadmap', {'p_id': id, 'p_apply': apply, 'p_offset': offset});
  Future<Map<String, dynamic>> aiPrivacy() => _rpc('sp_ai_privacy_get');
  AuthSession _sessionFrom(dynamic data) {
    if (data is! Map || data['access_token'] == null) {
      throw ApiException('Unexpected answer from the server. Try again.');
    }
    final session = AuthSession.fromAuthResponse(
      Map<String, dynamic>.from(data),
    );
    _session = session;
    return session;
  }

  // --- accounts ------------------------------------------------------------------

  /// Creates the account. Interests ride along as sign-up metadata and the
  /// database turns them into the profile. With email confirmation on (the
  /// normal case) Supabase emails a code (6-10 digits) and there is no session yet.
  Future<SignUpResult> register({
    required String email,
    required String password,
    required String name,
    required String institution,
    int? graduationYear,
    required List<String> domains,
    required List<String> categories,
    String degree = '',
    String department = '',
    String academicYear = '',
    List<String> skills = const [],
  }) async {
    final data = await _asGuest(
      'POST',
      '/auth/v1/signup',
      body: {
        'email': email,
        'password': password,
        'data': {
          'name': name,
          'institution': institution,
          'graduation_year': graduationYear,
          'domains': domains,
          'categories': categories,
          'degree': degree,
          'department': department,
          'academic_year': academicYear,
          'skills': skills,
        },
      },
    );
    if (data is Map && data['access_token'] != null) {
      return SignUpResult(session: _sessionFrom(data));
    }
    final user = data is Map ? (data['user'] ?? data) : null;
    if (user is Map &&
        user['identities'] is List &&
        (user['identities'] as List).isEmpty) {
      // Supabase's answer for an email that already has an account.
      throw ApiException(
        _authMessages['user_already_exists']!,
        statusCode: 409,
      );
    }
    return SignUpResult(needsCode: true);
  }

  /// Confirms sign-up with the emailed code and signs in.
  Future<AuthSession> verifyEmailCode(String email, String code) async =>
      _sessionFrom(
        await _asGuest(
          'POST',
          '/auth/v1/verify',
          body: {'type': 'email', 'email': email, 'token': code},
        ),
      );

  Future<void> resendSignupCode(String email) async {
    await _asGuest(
      'POST',
      '/auth/v1/resend',
      body: {'type': 'signup', 'email': email},
    );
  }

  /// Emails a reset code. Supabase answers the same whether or not the
  /// account exists, so the message never gives that away.
  Future<String> forgotPassword(String email) async {
    await _asGuest('POST', '/auth/v1/recover', body: {'email': email});
    return 'If an account exists for that email, we sent it a code.';
  }

  /// Checks the reset code, sets the new password, and signs out every other
  /// device. Returns this device's new session.
  Future<AuthSession> resetPassword(
    String email,
    String code,
    String newPassword,
  ) async {
    _sessionFrom(
      await _asGuest(
        'POST',
        '/auth/v1/verify',
        body: {'type': 'recovery', 'email': email, 'token': code},
      ),
    );
    await _asUser('PUT', '/auth/v1/user', body: {'password': newPassword});
    await _signOutOthers();
    return _session!;
  }

  Future<AuthSession> login(String email, String password) async =>
      _sessionFrom(
        await _asGuest(
          'POST',
          '/auth/v1/token',
          query: {'grant_type': 'password'},
          body: {'email': email, 'password': password},
        ),
      );

  Future<User> me() async => User.fromJson(await _rpc('sp_me'));

  Future<User> updateProfile({
    String? name,
    String? institution,
    int? graduationYear,
    List<String>? domains,
    List<String>? categories,
    String? degree,
    String? department,
    String? academicYear,
    List<String>? skills,
  }) async {
    final payload = <String, dynamic>{
      'name': ?name,
      'institution': ?institution,
      'graduation_year': ?graduationYear,
      'domains': ?domains,
      'categories': ?categories,
      'degree': ?degree,
      'department': ?department,
      'academic_year': ?academicYear,
      'skills': ?skills,
    };
    return User.fromJson(await _rpc('sp_update_profile', {'p': payload}));
  }

  /// Checks the current password, sets the new one, and signs every other
  /// device out. Returns this device's new session.
  Future<AuthSession> changePassword(
    String email,
    String current,
    String next,
  ) async {
    try {
      await login(email, current);
    } on ApiException catch (e) {
      if (e.code == 'invalid_credentials') {
        throw ApiException('Current password is incorrect.', statusCode: 400);
      }
      rethrow;
    }
    await _asUser('PUT', '/auth/v1/user', body: {'password': next});
    await _signOutOthers();
    return _session!;
  }

  Future<void> _signOutOthers() async {
    await _asUser('POST', '/auth/v1/logout', query: {'scope': 'others'});
  }

  /// Ends every login of this account, this one included.
  Future<void> logoutEverywhere() async {
    await _asUser('POST', '/auth/v1/logout', query: {'scope': 'global'});
  }

  /// Ends this device's login on the server. Best effort: signing out on
  /// the phone must work even offline.
  Future<void> logout() async {
    try {
      if (_session != null) {
        await _raw(
          'POST',
          '/auth/v1/logout',
          query: {'scope': 'local'},
          bearer: _session!.accessToken,
        );
      }
    } catch (_) {}
  }

  Future<void> deleteAccount() async {
    await _rpc('sp_delete_me');
  }

  // --- content ---------------------------------------------------------------------

  /// Public: the interests screen comes before the account exists.
  Future<Taxonomy> taxonomy() async => Taxonomy.fromJson(
    Map<String, dynamic>.from(
      await _asGuest('POST', '/rest/v1/rpc/sp_taxonomy', body: const {}) as Map,
    ),
  );

  Future<FeedPage> feed({
    String? category,
    int page = 1,
    int pageSize = 20,
  }) async => FeedPage.fromJson(
    await _rpc('sp_feed', {
      'p_category': category,
      'p_page': page,
      'p_page_size': pageSize,
    }),
  );

  Future<FeedPage> explore({
    String? query,
    String? category,
    String? domain,
    String? mode,
    DateTime? from,
    DateTime? to,
    int page = 1,
    int pageSize = 20,
  }) async {
    final filtered = mode != null || from != null || to != null;
    return FeedPage.fromJson(
      await _rpc(filtered ? 'sp_events_filtered' : 'sp_events', {
        'p_q': query,
        'p_category': category,
        'p_domain': domain,
        'p_page': page,
        'p_page_size': pageSize,
        if (filtered) ...{
          'p_mode': mode,
          'p_from': from?.toUtc().toIso8601String(),
          'p_to': to?.toUtc().toIso8601String(),
        },
      }),
    );
  }

  /// Closing or starting soon, soonest first. Only real dates.
  Future<FeedPage> calendar({
    int days = 60,
    int page = 1,
    int pageSize = 50,
  }) async => FeedPage.fromJson(
    await _rpc('sp_calendar', {
      'p_days': days,
      'p_page': page,
      'p_page_size': pageSize,
    }),
  );

  Future<FeedPage> bookmarks({
    String? category,
    int page = 1,
    int pageSize = 20,
  }) async => FeedPage.fromJson(
    await _rpc(category == null ? 'sp_saved_list' : 'sp_saved_filtered', {
      'p_page': page,
      'p_page_size': pageSize,
      'p_category': ?category,
    }),
  );

  Future<void> addBookmark(int eventId) => _rpc('sp_save', {'p_id': eventId});

  Future<void> removeBookmark(int eventId) =>
      _rpc('sp_unsave', {'p_id': eventId});

  Future<void> markSeen(int eventId) => _rpc('sp_mark_seen', {'p_id': eventId});

  Future<Event> event(int id) async =>
      Event.fromJson(await _rpc('sp_event', {'p_id': id}));

  /// New matching items since [afterId]. With no [afterId] the server returns
  /// only a starting cursor, so a fresh install is not flooded.
  Future<NewItems> newForMe({int? afterId, int limit = 5}) async =>
      NewItems.fromJson(
        await _rpc('sp_new_for_me', {'p_after_id': afterId, 'p_limit': limit}),
      );

  /// Instant push needs a server of our own; this version uses the phone's
  /// 15-minute background check instead.
  /// Push token for this phone (Firebase). The server moves a token to the
  /// latest account that registers it.
  Future<void> registerDevice(String token) async {
    await _rpc('sp_register_device', {'p_token': token, 'p_platform': 'android'});
  }

  Future<void> unregisterDevice(String token) async {
    await _rpc('sp_unregister_device', {'p_token': token});
  }

  /// Server-planned notifications that are due now (respects the student's
  /// frequency and quiet hours). Each row is delivered once.
  Future<List<Map<String, dynamic>>> myNotifications() async {
    final result = await _rpc('sp_my_notifications', {'p_limit': 20});
    return [
      for (final row in (result['items'] as List? ?? const []))
        if (row is Map) Map<String, dynamic>.from(row),
    ];
  }

  Future<Map<String, dynamic>> notifySettings() => _rpc('sp_notify_settings_get');

  /// "Notify me when available": one notification when the first new items
  /// arrive in [category], then the request ends by itself.
  Future<void> watchCategory(String category, {bool on = true}) async {
    await _rpc('sp_watch_category', {'p_category': category, 'p_on': on});
  }

  Future<Set<String>> myCategoryWatches() async {
    final result = await _asUser('POST', '/rest/v1/rpc/sp_my_category_watches', body: const {});
    return {for (final c in (result as List? ?? const [])) '$c'};
  }

  Future<Map<String, dynamic>> setNotifySettings(Map<String, dynamic> settings) =>
      _rpc('sp_notify_settings_set', {'p': settings});

  // --- plans and billing --------------------------------------------------------------

  /// Payments are not part of this version: Premium is shown as coming soon.
  Future<PlanCatalog> plans() async => PlanCatalog(
    paymentsEnabled: false,
    plans: const [],
    freeFeatures: const [
      'Hackathon, contest, research and news discovery',
      'Unlimited opportunity domains',
      'Notifications for new matches',
      'Event calendar, registration links and bookmarks',
    ],
    premiumFeatures: const [
      'Learning reports',
      'Custom deadline reminders and opportunity tracking',
    ],
  );

  // A legacy caller cannot open an external payment page.
  Future<String> startCheckout(String planCode) async =>
      throw ApiException('Payments are not available yet.');

  Future<Map<String, dynamic>> entitlementStatus() => _rpc('sp_billing_status');

  Future<SubscriptionStatus> billingStatus() async =>
      SubscriptionStatus.fromJson(await entitlementStatus());

  Future<Map<String, dynamic>> verifyPlayPurchase(String purchaseToken) async =>
      Map<String, dynamic>.from(await _asUser('POST', '/functions/v1/verify-play-purchase',
          body: {'purchase_token': purchaseToken}) as Map);

  Future<Map<String, dynamic>> refreshPlaySubscription() async =>
      Map<String, dynamic>.from(await _asUser('POST', '/functions/v1/refresh-subscription', body: {}) as Map);

  Future<FeedPage> proOpportunities({required int days, required bool match, required bool verified, int page=1}) async =>
      FeedPage.fromJson(await _rpc('sp_pro_opportunities', {'p_days':days,'p_match':match,'p_verified':verified,'p_page':page}));

  Future<Map<String, dynamic>> notificationPreferences() => _rpc('sp_notification_preferences_get');
  Future<Map<String, dynamic>> setNotificationPreferences(List<String> categories,bool verified) =>
      _rpc('sp_notification_preferences_set',{'p_categories':categories,'p_verified':verified});
  Future<Map<String, dynamic>> calendarExport(int id) => _rpc('sp_calendar_export',{'p_event':id});

  Future<Map<String, dynamic>> learningReport(int days) => _rpc('sp_learning_report', {'p_days': days});
  Future<Map<String, dynamic>> opportunityTracking(int event) =>
      _rpc('sp_opportunity_tracking_get', {'p_event': event});
  Future<Map<String, dynamic>> setOpportunityTracking(int event, {String? status, List<int>? offsets}) =>
      _rpc('sp_opportunity_tracking_set', {'p_event': event, 'p_status': status, 'p_offsets': offsets});
  Future<Map<String, dynamic>> dueDeadlineReminders() => _rpc('sp_due_deadline_reminders');

  /// Cheap reachability probe.
  Future<bool> ping() async => await diagnose() == null;

  /// Tries the server and explains, in plain words, why it could not be
  /// reached. Returns null when it answered correctly.
  Future<String?> diagnose() async {
    final uri = Uri.tryParse(baseUrl);
    if (baseUrl.isEmpty || anonKey.isEmpty) {
      return 'This copy of the app was built without its server details.';
    }
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return 'The server address in this build is not valid: $baseUrl';
    }
    try {
      final response = await _dio.get<dynamic>(
        '/auth/v1/health',
        options: Options(headers: {'apikey': anonKey}),
      );
      final status = response.statusCode ?? 0;
      if (status == 200) return null;
      if (status == 401 || status == 403) {
        return 'The server refused this app\'s key. The app needs rebuilding with the right key.';
      }
      if (status == 503 || status == 540 || status == 544) {
        return 'The server is paused or waking up. Try again in a minute.';
      }
      return 'The server answered unexpectedly (HTTP $status). Try again later.';
    } on DioException catch (e) {
      final inner = e.error;
      if (inner is HandshakeException ||
          inner is TlsException ||
          e.type == DioExceptionType.badCertificate) {
        return 'The secure connection failed. Check that the phone\'s date and '
            'time are correct, then try again.';
      }
      if (inner is SocketException) {
        final text = inner.message.toLowerCase();
        if (text.contains('lookup') ||
            text.contains('resolve') ||
            text.contains('no address')) {
          return 'Could not find the server. You may be offline, or this network '
              'blocks it. Try mobile data instead of Wi-Fi.';
        }
        return 'No connection to the server. This network may be blocking it. '
            'Try mobile data instead of Wi-Fi.';
      }
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
          return 'Timed out reaching the server. Check your connection and try again.';
        default:
          return 'Could not connect: ${e.message ?? 'unknown problem'}.';
      }
    }
  }
}
