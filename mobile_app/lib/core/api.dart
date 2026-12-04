import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Talks to the StudentPulse backend.
///
/// The base URL is not baked in: students run this against their own server,
/// and the emulator, a phone on the same Wi-Fi, and a deployed box all need
/// different addresses. Build-time default, overridable in Settings.
class ApiClient {
  ApiClient({required this.baseUrl, this.token});

  static const defaultBaseUrl = String.fromEnvironment(
    'STUDENTPULSE_API',
    // 10.0.2.2 is how the Android emulator reaches the host machine.
    defaultValue: 'http://10.0.2.2:8000',
  );

  final String baseUrl;
  final String? token;

  static const _timeout = Duration(seconds: 20);

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (token != null && token!.isNotEmpty)
          'Authorization': 'Bearer $token',
      };

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final cleaned = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final params = <String, String>{};
    query?.forEach((key, value) {
      if (value != null && '$value'.isNotEmpty) params[key] = '$value';
    });
    return Uri.parse('$cleaned$path')
        .replace(queryParameters: params.isEmpty ? null : params);
  }

  Future<dynamic> _send(Future<http.Response> Function() request) async {
    http.Response response;
    try {
      response = await request().timeout(_timeout);
    } on TimeoutException {
      throw ApiException(
          'The server took too long to answer. Check that it is running.');
    } on SocketException {
      throw ApiException(
          'Cannot reach the server. Check the address in Settings and your network.');
    } on http.ClientException catch (e) {
      throw ApiException('Network error: ${e.message}');
    }

    final body = response.body.isEmpty ? null : jsonDecode(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return body;
    }

    var message = 'Request failed (${response.statusCode}).';
    if (body is Map && body['detail'] != null) {
      final detail = body['detail'];
      if (detail is String) {
        message = detail;
      } else if (detail is List && detail.isNotEmpty) {
        // FastAPI validation errors arrive as a list of field problems.
        final first = detail.first;
        if (first is Map && first['msg'] != null) {
          message = '${first['msg']}';
        }
      }
    }
    throw ApiException(message, statusCode: response.statusCode);
  }

  Future<Map<String, dynamic>> _get(String path,
          [Map<String, dynamic>? query]) async =>
      await _send(() => http.get(_uri(path, query), headers: _headers))
          as Map<String, dynamic>;

  Future<Map<String, dynamic>> _post(String path,
      {Object? body, Map<String, dynamic>? query}) async {
    final result = await _send(() => http.post(
          _uri(path, query),
          headers: _headers,
          body: body == null ? null : jsonEncode(body),
        ));
    return (result as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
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
  }) async {
    final data = await _post('/api/auth/register', body: {
      'email': email,
      'password': password,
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
    final payload = <String, dynamic>{};
    if (name != null) payload['name'] = name;
    if (institution != null) payload['institution'] = institution;
    if (graduationYear != null) payload['graduation_year'] = graduationYear;
    if (domains != null) payload['domains'] = domains;
    if (categories != null) payload['categories'] = categories;

    final result = await _send(() => http.patch(
          _uri('/api/me'),
          headers: _headers,
          body: jsonEncode(payload),
        ));
    return User.fromJson((result as Map).cast<String, dynamic>());
  }

  Future<void> deleteAccount() async {
    await _send(() => http.delete(_uri('/api/me'), headers: _headers));
  }

  // --- content ------------------------------------------------------------

  Future<Taxonomy> taxonomy() async =>
      Taxonomy.fromJson(await _get('/api/meta/taxonomy'));

  Future<FeedPage> feed({String? category, int page = 1, int pageSize = 20}) async =>
      FeedPage.fromJson(await _get('/api/feed', {
        'category': category,
        'page': page,
        'page_size': pageSize,
      }));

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

  Future<FeedPage> bookmarks({int page = 1, int pageSize = 20}) async =>
      FeedPage.fromJson(
          await _get('/api/bookmarks', {'page': page, 'page_size': pageSize}));

  Future<void> addBookmark(int eventId) =>
      _post('/api/events/$eventId/bookmark');

  Future<void> removeBookmark(int eventId) async {
    await _send(() => http.delete(_uri('/api/events/$eventId/bookmark'),
        headers: _headers));
  }

  Future<void> markSeen(int eventId) => _post('/api/events/$eventId/seen');

  Future<Event> event(int id) async => Event.fromJson(await _get('/api/events/$id'));

  /// New matching items since [afterId]. With no [afterId] the server returns
  /// only a starting cursor, so a fresh install is not flooded.
  Future<({int cursor, int count, List<Event> items})> newForMe(
      {int? afterId, int limit = 5}) async {
    final data =
        await _get('/api/notifications/new', {'after_id': afterId, 'limit': limit});
    return (
      cursor: data['cursor'] as int,
      count: data['count'] as int,
      items: (data['items'] as List<dynamic>)
          .map((e) => Event.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Future<void> registerDevice(String token) =>
      _post('/api/me/device', body: {'token': token, 'platform': 'android'});

  Future<Map<String, dynamic>> status() => _get('/api/status');

  /// Cheap reachability probe used by the Settings screen.
  Future<bool> ping() async {
    try {
      await _get('/healthz');
      return true;
    } on ApiException {
      return false;
    }
  }
}
