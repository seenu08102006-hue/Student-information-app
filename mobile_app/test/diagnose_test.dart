import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';

/// A Dio whose every request fails or answers the way a test dictates, so
/// each reason for "cannot reach the server" can be checked without a network.
Dio _dio({Object? error, DioExceptionType? type, Object? body, int status = 200}) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = _Fake(error: error, type: type, body: body, status: status);
  return dio;
}

class _Fake implements HttpClientAdapter {
  _Fake({this.error, this.type, this.body, this.status = 200});
  final Object? error;
  final DioExceptionType? type;
  final Object? body;
  final int status;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream,
      Future<void>? cancelFuture) async {
    if (type != null || error != null) {
      throw DioException(
          requestOptions: options, type: type ?? DioExceptionType.connectionError, error: error);
    }
    return ResponseBody.fromString(
      body is String ? body as String : '{"ok":true}',
      status,
      headers: {
        Headers.contentTypeHeader: [body is String ? 'text/html' : 'application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<String?> _diagnose(String url, Dio dio) =>
    ApiClient(baseUrl: url, dio: dio).diagnose();

void main() {
  test('a healthy server gives no problem', () async {
    expect(await _diagnose('https://example.test', _dio()), isNull);
  });

  test('an address that is not a web address is explained before any request', () async {
    expect(await _diagnose('', _dio()), contains('not a web address'));
    expect(await _diagnose('example.test', _dio()), contains('http://'));
    expect(await _diagnose('ftp://example.test', _dio()), contains('not a web address'));
  });

  test('a web page instead of the API (tunnel notice, login wall) is named', () async {
    final text = await _diagnose(
        'https://example.test', _dio(body: '<!DOCTYPE html><html></html>'));
    expect(text, contains('web page'));
    expect(text, contains('https://example.test'));
  });

  test('a non-StudentPulse answer is named with its status', () async {
    final text = await _diagnose('https://example.test', _dio(status: 502));
    expect(text, contains('502'));
  });

  test('a TLS failure points at the phone clock', () async {
    final text = await _diagnose('https://example.test',
        _dio(error: const HandshakeException('bad certificate')));
    expect(text, contains('date and time'));
  });

  test('a DNS failure says the name could not be found', () async {
    final text = await _diagnose('https://example.test',
        _dio(error: const SocketException('Failed host lookup: example.test')));
    expect(text, contains('Could not find example.test'));
    expect(text, contains('mobile data'));
  });

  test('a refused connection says the server may not be running', () async {
    final text = await _diagnose('http://192.168.1.5:8000',
        _dio(error: const SocketException('Connection refused')));
    expect(text, contains('refused'));
    expect(text, contains('http://192.168.1.5:8000'));
  });

  test('an unreachable network suggests trying mobile data', () async {
    final text = await _diagnose('http://192.168.1.5:8000',
        _dio(error: const SocketException('Network is unreachable')));
    expect(text, contains('No route'));
    expect(text, contains('mobile data'));
  });

  test('a timeout is named as a timeout', () async {
    final text = await _diagnose(
        'https://example.test', _dio(type: DioExceptionType.connectionTimeout));
    expect(text, contains('Timed out'));
  });

  test('ping is true only when diagnose finds nothing wrong', () async {
    expect(await ApiClient(baseUrl: 'https://example.test', dio: _dio()).ping(), isTrue);
    expect(
        await ApiClient(
                baseUrl: 'https://example.test',
                dio: _dio(type: DioExceptionType.connectionTimeout))
            .ping(),
        isFalse);
  });
}
