import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';

/// A Dio whose every request fails or answers the way a test dictates, so
/// each reason for "cannot reach the server" can be checked without a network.
Dio _dio({Object? error, DioExceptionType? type, int status = 200}) {
  final dio = Dio(BaseOptions(
      baseUrl: 'https://abc.supabase.co', validateStatus: (_) => true));
  dio.httpClientAdapter = _Fake(error: error, type: type, status: status);
  return dio;
}

class _Fake implements HttpClientAdapter {
  _Fake({this.error, this.type, this.status = 200});
  final Object? error;
  final DioExceptionType? type;
  final int status;
  String? lastPath;
  String? lastApiKey;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream,
      Future<void>? cancelFuture) async {
    lastPath = options.path;
    lastApiKey = options.headers['apikey'] as String?;
    if (type != null || error != null) {
      throw DioException(
          requestOptions: options, type: type ?? DioExceptionType.connectionError, error: error);
    }
    return ResponseBody.fromString('{"name":"GoTrue"}', status,
        headers: {Headers.contentTypeHeader: ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

Future<String?> _diagnose(Dio dio, {String url = 'https://abc.supabase.co', String key = 'anon'}) =>
    ApiClient(baseUrl: url, anonKey: key, dio: dio).diagnose();

void main() {
  test('a healthy server gives no problem, using the app key', () async {
    final dio = _dio();
    expect(await _diagnose(dio), isNull);
    final fake = dio.httpClientAdapter as _Fake;
    expect(fake.lastPath, '/auth/v1/health');
    expect(fake.lastApiKey, 'anon');
  });

  test('a build without server details says so before any request', () async {
    expect(await _diagnose(_dio(), url: ''), contains('built without'));
    expect(await _diagnose(_dio(), key: ''), contains('built without'));
    expect(await _diagnose(_dio(), url: 'http://abc.supabase.co'), contains('not valid'));
  });

  test('a rejected key and a paused project are named', () async {
    expect(await _diagnose(_dio(status: 401)), contains('key'));
    expect(await _diagnose(_dio(status: 503)), contains('paused'));
  });

  test('a TLS failure points at the phone clock', () async {
    final text = await _diagnose(_dio(error: const HandshakeException('bad cert')));
    expect(text, contains('date and time'));
  });

  test('DNS failure, refusal and timeouts each get their own explanation', () async {
    expect(
        await _diagnose(_dio(error: const SocketException('Failed host lookup: abc'))),
        contains('Could not find the server'));
    expect(
        await _diagnose(_dio(error: const SocketException('Connection refused'))),
        contains('No connection'));
    expect(await _diagnose(_dio(type: DioExceptionType.connectionTimeout)),
        contains('Timed out'));
  });
}
