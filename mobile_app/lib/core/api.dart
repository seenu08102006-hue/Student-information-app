import 'dart:io';

import 'package:dio/dio.dart';

import 'models.dart';

/// Talks to the StudentPulse backend with Dio.
///
/// The base URL is not baked in: students run this against their own server,
/// and the emulator, a phone on the same Wi-Fi, and a deployed box all need
/// different addresses. Build-time default, overridable in Settings.
///
/// Dio asks for gzip and unpacks it, so the server's compression saves
/// students' mobile data with no extra code here.
class ApiClient {
  ApiClient({required String baseUrl, this.token, Dio? dio})
      : baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        _dio = dio ??
            Dio(BaseOptions(
              baseUrl: baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
              sendTimeout: const Duration(seconds: 20),
              headers: {
                'Accept': 'application/json',
                if (token != null && token.isNotEmpty)
                  'Authorization': 'Bearer $token',
              },
              // Handle every status ourselves so server messages reach the UI.
              validateStatus: (_) => true,
            ));

  static const defaultBaseUrl = String.fromEnvironment(
    'STUDENTPULSE_API',
    // 10.0.2.2 is how the Android emulator reaches the host machine.
    defaultValue: 'http://10.0.2.2:8000',
  );

  final String baseUrl;
  final String? token;
  final Dio _dio;

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
  }) async {
    final params = <String, dynamic>{};
    query?.forEach((key, value) {
      if (value != null && '$value'.isNotEmpty) params[key] = value;
    });

    Response<dynamic> response;
    try {
      response = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: params.isEmpty ? null : params,
        options: Options(method: method),
      );
    } on DioException catch (e) {
      throw ApiException(_friendly(e));
    }

    final status = response.statusCode ?? 0;
    if (status >= 200 && status < 300) return response.data;

    var message = 'Request failed ($status).';
    final data = response.data;
    if (data is Map && data['detail'] != null) {
      final detail = data['detail'];
      if (detail is String) {
        message = detail;
      } else if (detail is List && detail.isNotEmpty) {
        // FastAPI validation errors arrive as a list of field problems.
        final first = detail.first;
        if (first is Map && first['msg'] != null) message = '${first['msg']}';
      }
    }
    throw ApiException(message, statusCode: status);
  }

  static String _friendly(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'The server took too long to answer. Check that it is running.';
      case DioExceptionType.connectionError:
        return 'Cannot reach the server. Check the address in Settings and your network.';
      default:
        return 'Network error: ${e.message ?? 'unknown problem'}';
    }
  }

  Future<Map<String, dynamic>> _get(String path,
          [Map<String, dynamic>? query]) async =>
      Map<String, dynamic>.from(await _send('GET', path, query: query) as Map);

  Future<Map<String, dynamic>> _post(String path, {Object? body}) async {
    final result = await _send('POST', path, body: body);
    return result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{};
  }

  // --- auth ---------------------------------------------------------------

  Future<({String token, User user})> register({
    required String email,
    required String password,
    required String name,
    required String institution,
    int? graduationYear,
    required List<String> domains,
    required List<String> categories,
    String otp = '',
  }) async {
    final data = await _post('/api/auth/register', body: {
      'email': email,
      'password': password,
      'otp': otp,
      'name': name,
      'institution': institution,
      'graduation_year': graduationYear,
      'domains': domains,
      'categories': categories,
    });
    return (
      token: data['token'] as String,
      user: User.fromJson(data['user'] as Map<String, dynamic>),
    );
  }

  Future<void> requestEmailCode(String email) =>
      _post('/api/auth/otp/request', body: {'email': email});

  /// Checks a sign-up code without using it up.
  Future<void> verifyEmailCode(String email, String code) =>
      _post('/api/auth/otp/verify', body: {'email': email, 'code': code});

  /// Emails a reset code. The server answers the same whether or not the
  /// account exists, so its message is shown as-is.
  Future<String> forgotPassword(String email) async {
    final data =
        await _post('/api/auth/password/forgot', body: {'email': email});
    return (data['message'] ?? 'Check your email for a code.') as String;
  }

  Future<({String token, User user})> resetPassword(
      String email, String code, String newPassword) async {
    final data = await _post('/api/auth/password/reset',
        body: {'email': email, 'code': code, 'new_password': newPassword});
    return (
      token: data['token'] as String,
      user: User.fromJson(data['user'] as Map<String, dynamic>),
    );
  }

  Future<({String token, User user})> login(
      String email, String password) async {
    final data = await _post('/api/auth/login',
        body: {'email': email, 'password': password});
    return (
      token: data['token'] as String,
      user: User.fromJson(data['user'] as Map<String, dynamic>),
    );
  }

  Future<User> me() async => User.fromJson(await _get('/api/me'));

  Future<User> updateProfile({
    String? name,
    String? institution,
    int? graduationYear,
    List<String>? domains,
    List<String>? categories,
  }) async {
    final payload = <String, dynamic>{
      'name': ?name,
      'institution': ?institution,
      'graduation_year': ?graduationYear,
      'domains': ?domains,
      'categories': ?categories,
    };
    final result = await _send('PATCH', '/api/me', body: payload);
    return User.fromJson(Map<String, dynamic>.from(result as Map));
  }

  /// Changes the password and signs every other device out. Returns the new
  /// session for this device.
  Future<({String token, User user})> changePassword(
      String current, String next) async {
    final data = await _post('/api/me/password',
        body: {'current_password': current, 'new_password': next});
    return (
      token: data['token'] as String,
      user: User.fromJson(data['user'] as Map<String, dynamic>),
    );
  }

  Future<void> logoutEverywhere() => _post('/api/me/logout-all');

  Future<void> deleteAccount() async {
    await _send('DELETE', '/api/me');
  }

  // --- content ------------------------------------------------------------

  Future<Taxonomy> taxonomy() async =>
      Taxonomy.fromJson(await _get('/api/meta/taxonomy'));

  Future<FeedPage> feed({String? category, int page = 1, int pageSize = 20}) async =>
      FeedPage.fromJson(await _get('/api/feed',
          {'category': category, 'page': page, 'page_size': pageSize}));

  Future<FeedPage> explore({
    String? query,
    String? category,
    String? domain,
    int page = 1,
    int pageSize = 20,
  }) async =>
      FeedPage.fromJson(await _get('/api/events', {
        'q': query,
        'category': category,
        'domain': domain,
        'page': page,
        'page_size': pageSize,
      }));

  /// Closing or starting soon, soonest first. Only real dates.
  Future<FeedPage> calendar({int days = 60, int page = 1, int pageSize = 50}) async =>
      FeedPage.fromJson(await _get(
          '/api/calendar', {'days': days, 'page': page, 'page_size': pageSize}));

  Future<FeedPage> bookmarks({int page = 1, int pageSize = 20}) async =>
      FeedPage.fromJson(
          await _get('/api/bookmarks', {'page': page, 'page_size': pageSize}));

  Future<void> addBookmark(int eventId) =>
      _post('/api/events/$eventId/bookmark');

  Future<void> removeBookmark(int eventId) async {
    await _send('DELETE', '/api/events/$eventId/bookmark');
  }

  Future<void> markSeen(int eventId) => _post('/api/events/$eventId/seen');

  Future<Event> event(int id) async => Event.fromJson(await _get('/api/events/$id'));

  /// New matching items since [afterId]. With no [afterId] the server returns
  /// only a starting cursor, so a fresh install is not flooded.
  Future<NewItems> newForMe({int? afterId, int limit = 5}) async =>
      NewItems.fromJson(await _get(
          '/api/notifications/new', {'after_id': afterId, 'limit': limit}));

  Future<void> registerDevice(String token) =>
      _post('/api/me/device', body: {'token': token, 'platform': 'android'});

  // --- plans and billing --------------------------------------------------

  Future<PlanCatalog> plans() async =>
      PlanCatalog.fromJson(await _get('/api/meta/plans'));

  Future<SubscriptionStatus> billingStatus() async =>
      SubscriptionStatus.fromJson(await _get('/api/billing/status'));

  /// Starts a subscription and returns the payment provider's hosted checkout
  /// page. Premium switches on only after the provider confirms the payment
  /// to the server; nothing the app says can unlock it.
  Future<String> startCheckout(String planCode) async {
    final data = await _post('/api/billing/subscribe', body: {'plan': planCode});
    return (data['checkout_url'] ?? '') as String;
  }

  Future<void> cancelSubscription() => _post('/api/billing/cancel');

  Future<Map<String, dynamic>> status() => _get('/api/status');

  /// Cheap reachability probe.
  Future<bool> ping() async => await diagnose() == null;

  /// Tries the server and explains, in plain words, why it could not be
  /// reached. Returns null when it answered correctly.
  ///
  /// "Cannot reach the server" is useless when the real reason is a blocked
  /// network, a misspelt address or a wrong clock, so each is named, and the
  /// address that was tried is always included.
  Future<String?> diagnose() async {
    final shown = baseUrl.isEmpty ? '(no address)' : baseUrl;
    final uri = Uri.tryParse(baseUrl);
    if (baseUrl.isEmpty ||
        uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return 'That is not a web address. It should start with http:// or '
          'https://, for example https://your-server.example.com. You entered: $shown';
    }

    try {
      final response = await _dio.get<dynamic>('/healthz');
      final status = response.statusCode ?? 0;
      final data = response.data;
      if (status == 200 && data is Map && data['ok'] == true) return null;
      if (data is String && data.trimLeft().startsWith('<')) {
        return 'Reached $shown, but it answered with a web page, not StudentPulse '
            '(HTTP $status). A login page, filter or tunnel notice may be in the way.';
      }
      return 'Reached $shown, but it did not answer like a StudentPulse server (HTTP $status).';
    } on DioException catch (e) {
      final inner = e.error;
      if (inner is HandshakeException || inner is TlsException ||
          e.type == DioExceptionType.badCertificate) {
        return 'The secure connection to ${uri.host} failed. Check that the '
            "phone's date and time are correct, then try again. ($shown)";
      }
      if (inner is SocketException) {
        final text = inner.message.toLowerCase();
        if (text.contains('lookup') || text.contains('resolve') ||
            text.contains('no address')) {
          return 'Could not find ${uri.host}. The address may be misspelt, or this '
              "network blocks it. Try mobile data instead of Wi-Fi. ($shown)";
        }
        if (text.contains('refused')) {
          return '${uri.host} was found but refused the connection. The server may '
              "not be running, or the port is wrong. ($shown)";
        }
        return 'No route to ${uri.host}. This network may be blocking it. Try '
            'mobile data instead of Wi-Fi. ($shown)';
      }
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
          return 'Timed out waiting for ${uri.host}. The network may be blocking '
              'it, or the server is down. Try mobile data instead of Wi-Fi. ($shown)';
        default:
          return 'Could not connect to ${uri.host}: ${e.message ?? 'unknown problem'}. ($shown)';
      }
    }
  }
}
