import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/models.dart';

/// A pretend Supabase: answers by path, records every request.
class FakeSupabase implements HttpClientAdapter {
  final routes = <String, List<(int, Object?)>>{};
  final requests = <RequestOptions>[];
  final bodies = <dynamic>[];

  /// Queue answers for a path; the last one repeats.
  void on(String path, int status, Object? body) =>
      (routes[path] ??= []).add((status, body));

  List<String> get paths => requests.map((r) => r.path).toList();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    bodies.add(options.data);
    final queue = routes[options.path];
    if (queue == null || queue.isEmpty) {
      return ResponseBody.fromString(
        '{"message":"no route ${options.path}"}',
        404,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    final (status, body) = queue.length > 1 ? queue.removeAt(0) : queue.first;
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _url = 'https://abc.supabase.co';
const _key = 'anon-key';

int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

Map<String, dynamic> _authOk(
  String access,
  String refresh, {
  int inSeconds = 3600,
}) => {
  'access_token': access,
  'refresh_token': refresh,
  'expires_in': inSeconds,
  'expires_at': _now() + inSeconds,
  'token_type': 'bearer',
  'user': {'id': 'u1'},
};

final _me = {
  'id': '6f1c2a9e-0000-4000-8000-000000000001',
  'email': 'a@example.com',
  'name': 'Asha',
  'institution': '',
  'graduation_year': null,
  'domains': ['ai'],
  'categories': [],
  'created_at': '2026-12-11T10:00:00+00:00',
  'role': 'student',
  'is_premium': false,
  'premium_until': null,
  'domain_limit': 3,
};

(ApiClient, FakeSupabase, List<String>) _client({
  String? token,
  String key = _key,
  Future<String?> Function()? stored,
}) {
  final fake = FakeSupabase();
  final dio = Dio(BaseOptions(baseUrl: _url, validateStatus: (_) => true));
  dio.httpClientAdapter = fake;
  final saved = <String>[];
  final api = ApiClient(
    baseUrl: _url,
    anonKey: key,
    token: token,
    dio: dio,
    onSessionChanged: saved.add,
    readStoredSession: stored,
  );
  return (api, fake, saved);
}

String _session({
  required String access,
  String refresh = 'r1',
  int inSeconds = 3600,
}) => AuthSession(
  accessToken: access,
  refreshToken: refresh,
  expiresAt: _now() + inSeconds,
).encode();

void main() {
  test(
    'filtered discovery and saved use additive RPCs and preserve old calls',
    () async {
      final (api, fake, _) = _client(token: _session(access: 't'));
      for (final name in [
        'sp_events',
        'sp_events_filtered',
        'sp_saved_list',
        'sp_saved_filtered',
      ]) {
        fake.on('/rest/v1/rpc/$name', 200, {
          'items': [],
          'page': 1,
          'page_size': 20,
          'total': 0,
          'has_more': false,
        });
      }
      await api.explore();
      await api.explore(
        category: 'hackathon',
        mode: 'online',
        from: DateTime.utc(2026, 12, 1),
        to: DateTime.utc(2026, 12, 22),
      );
      await api.bookmarks();
      await api.bookmarks(category: 'research');
      expect(fake.paths, [
        '/rest/v1/rpc/sp_events',
        '/rest/v1/rpc/sp_events_filtered',
        '/rest/v1/rpc/sp_saved_list',
        '/rest/v1/rpc/sp_saved_filtered',
      ]);
      expect(fake.bodies[1]['p_mode'], 'online');
      expect(fake.bodies[1]['p_from'], '2026-12-01T00:00:00.000Z');
      expect(fake.bodies[3]['p_category'], 'research');
    },
  );

  group('AuthSession', () {
    test('round-trips and ignores old-server tokens', () {
      final s = AuthSession(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAt: 123,
      );
      final back = AuthSession.decode(s.encode())!;
      expect(
        [back.accessToken, back.refreshToken, back.expiresAt],
        ['a', 'r', 123],
      );
      expect(
        AuthSession.decode('eyJhbGciOiJIUzI1NiJ9.old.server.token'),
        isNull,
      );
      expect(AuthSession.decode(null), isNull);
      expect(AuthSession.decode('{broken'), isNull);
    });

    test('is due for renewal a minute before it expires', () {
      expect(
        AuthSession(
          accessToken: 'a',
          refreshToken: 'r',
          expiresAt: _now() + 30,
        ).expiresSoon,
        isTrue,
      );
      expect(
        AuthSession(
          accessToken: 'a',
          refreshToken: 'r',
          expiresAt: _now() + 600,
        ).expiresSoon,
        isFalse,
      );
    });
  });

  group('requests', () {
    test(
      'sign-in sends the key, then data calls carry the student login',
      () async {
        final (api, fake, _) = _client();
        fake.on('/auth/v1/token', 200, _authOk('acc1', 'ref1'));
        fake.on('/rest/v1/rpc/sp_me', 200, _me);
        final session = await api.login('a@example.com', 'pw-123456');
        expect(session.accessToken, 'acc1');
        expect(fake.requests.first.queryParameters, {'grant_type': 'password'});
        expect(fake.requests.first.headers['apikey'], _key);
        // A publishable key is not a token: it must not be sent as one.
        expect(
          fake.requests.first.headers.containsKey('Authorization'),
          isFalse,
        );

        final user = await api.me();
        expect(user.id, _me['id']);
        expect(fake.requests.last.headers['Authorization'], 'Bearer acc1');
        expect(fake.requests.last.headers['apikey'], _key);
      },
    );

    test('rpc arguments use the database parameter names', () async {
      final (api, fake, _) = _client(token: _session(access: 'acc'));
      fake.on('/rest/v1/rpc/sp_feed', 200, {
        'items': [],
        'page': 2,
        'page_size': 10,
        'total': 0,
        'has_more': false,
      });
      fake.on('/rest/v1/rpc/sp_save', 200, {'message': 'Saved.'});
      fake.on('/rest/v1/rpc/sp_new_for_me', 200, {
        'cursor': 9,
        'count': 0,
        'items': [],
        'reminder': null,
      });
      await api.feed(category: 'hackathon', page: 2, pageSize: 10);
      expect(fake.bodies.last, {
        'p_category': 'hackathon',
        'p_page': 2,
        'p_page_size': 10,
      });
      await api.addBookmark(42);
      expect(fake.bodies.last, {'p_id': 42});
      final next = await api.newForMe();
      expect(fake.bodies.last, {'p_after_id': null, 'p_limit': 5});
      expect(next.cursor, 9);
    });

    test('taxonomy works before sign-in', () async {
      final (api, fake, _) = _client();
      fake.on('/rest/v1/rpc/sp_taxonomy', 200, {
        'free_domain_limit': 3,
        'domains': [
          {'key': 'ai', 'label': 'Artificial Intelligence'},
        ],
        'categories': [
          {'key': 'hackathon', 'label': 'Hackathons'},
        ],
      });
      final taxonomy = await api.taxonomy();
      expect(taxonomy.domains.single.key, 'ai');
      expect(
        fake.requests.single.headers.containsKey('Authorization'),
        isFalse,
      );
    });

    test(
      'signed-out data calls fail as an auth error without a request',
      () async {
        final (api, fake, _) = _client();
        await expectLater(
          api.me(),
          throwsA(
            isA<ApiException>().having((e) => e.isAuthError, 'auth', isTrue),
          ),
        );
        expect(fake.requests, isEmpty);
      },
    );

    test('a build without server details gives a clear message', () async {
      final api = ApiClient(baseUrl: '', anonKey: '');
      await expectLater(
        api.taxonomy(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'msg',
            contains('built without'),
          ),
        ),
      );
    });
  });

  group('session renewal', () {
    test(
      'an expiring login is renewed first and the new one is handed back',
      () async {
        final (api, fake, saved) = _client(
          token: _session(access: 'old', inSeconds: 10),
        );
        fake.on('/auth/v1/token', 200, _authOk('new', 'ref2'));
        fake.on('/rest/v1/rpc/sp_me', 200, _me);
        await api.me();
        expect(fake.paths, ['/auth/v1/token', '/rest/v1/rpc/sp_me']);
        expect(fake.requests.first.queryParameters, {
          'grant_type': 'refresh_token',
        });
        expect(fake.bodies.first, {'refresh_token': 'r1'});
        expect(fake.requests.last.headers['Authorization'], 'Bearer new');
        expect(AuthSession.decode(saved.single)!.refreshToken, 'ref2');
      },
    );

    test('a 401 is retried once after renewal', () async {
      final (api, fake, saved) = _client(token: _session(access: 'stale'));
      fake.on('/rest/v1/rpc/sp_me', 401, {
        'code': 'PGRST301',
        'message': 'JWT expired',
      });
      fake.on('/rest/v1/rpc/sp_me', 200, _me);
      fake.on('/auth/v1/token', 200, _authOk('fresh', 'ref3'));
      final user = await api.me();
      expect(user.email, 'a@example.com');
      expect(fake.paths, [
        '/rest/v1/rpc/sp_me',
        '/auth/v1/token',
        '/rest/v1/rpc/sp_me',
      ]);
      expect(saved, hasLength(1));
    });

    test('a login the background check already renewed is taken up, not renewed again', () async {
      // The open app still holds r1; the background check spent it and stored r2.
      final newer = _session(access: 'bg', refresh: 'r2');
      final (api, fake, saved) = _client(
        token: _session(access: 'old', inSeconds: 10),
        stored: () async => newer,
      );
      fake.on('/rest/v1/rpc/sp_me', 200, _me);
      await api.me();
      expect(fake.paths, [
        '/rest/v1/rpc/sp_me',
      ], reason: 'r1 must never be sent again');
      expect(fake.requests.single.headers['Authorization'], 'Bearer bg');
      expect(saved, [newer]);
    });

    test('a newer stored login that is itself expiring is renewed with its own token', () async {
      final (api, fake, saved) = _client(
        token: _session(access: 'old', inSeconds: 10),
        stored: () async => _session(access: 'bg', refresh: 'r2', inSeconds: 5),
      );
      fake.on('/auth/v1/token', 200, _authOk('new', 'r3'));
      fake.on('/rest/v1/rpc/sp_me', 200, _me);
      await api.me();
      expect(fake.bodies.first, {'refresh_token': 'r2'});
      expect(AuthSession.decode(saved.last)!.refreshToken, 'r3');
    });

    test('an unchanged or unreadable store renews as before', () async {
      final mine = _session(access: 'old', inSeconds: 10);
      for (final stored in <Future<String?> Function()>[
        () async => mine,
        () async => null,
        () async => throw Exception('keystore'),
      ]) {
        final (api, fake, _) = _client(token: mine, stored: stored);
        fake.on('/auth/v1/token', 200, _authOk('new', 'r9'));
        fake.on('/rest/v1/rpc/sp_me', 200, _me);
        await api.me();
        expect(fake.bodies.first, {'refresh_token': 'r1'});
      }
    });

    test('a revoked refresh token means signing in again', () async {
      final (api, fake, saved) = _client(
        token: _session(access: 'old', inSeconds: 5),
      );
      fake.on('/auth/v1/token', 400, {
        'code': 400,
        'error_code': 'refresh_token_not_found',
        'msg': 'Invalid Refresh Token',
      });
      await expectLater(
        api.me(),
        throwsA(
          isA<ApiException>().having((e) => e.isAuthError, 'auth', isTrue),
        ),
      );
      expect(saved, isEmpty);
    });
  });

  group('errors', () {
    test('Supabase Auth codes become plain sentences', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/token', 400, {
        'code': 400,
        'error_code': 'invalid_credentials',
        'msg': 'Invalid login credentials',
      });
      await expectLater(
        api.login('a@example.com', 'wrong-pass'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.message, 'msg', 'Incorrect email or password.')
              .having((e) => e.code, 'code', 'invalid_credentials'),
        ),
      );
    });

    test('an unconfirmed account is recognisable', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/token', 400, {
        'code': 400,
        'error_code': 'email_not_confirmed',
        'msg': 'Email not confirmed',
      });
      await expectLater(
        api.login('a@example.com', 'pw-123456'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'email_not_confirmed',
          ),
        ),
      );
    });

    test('database messages pass through unchanged', () async {
      final (api, fake, _) = _client(token: _session(access: 'acc'));
      fake.on('/rest/v1/rpc/sp_update_profile', 400, {
        'code': '22023',
        'message': 'Free accounts can follow up to 3 study domains. Upgrade to Premium to follow more.',
      });
      await expectLater(
        api.updateProfile(domains: ['ai', 'cse', 'ece', 'law']),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'msg',
            startsWith('Free accounts can follow up to 3'),
          ),
        ),
      );
    });

    test('a failed email send is explained, not shown raw', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/signup', 500, {
        'code': 500,
        'error_code': 'unexpected_failure',
        'msg': 'Error sending confirmation email',
      });
      fake.on('/auth/v1/recover', 500, {
        'code': 500,
        'error_code': 'unexpected_failure',
        'msg': 'Error sending recovery email',
      });
      for (final call in [
        () => api.register(
          email: 'a@example.com',
          password: 'longenough1',
          name: 'Asha',
          institution: '',
          domains: const [],
          categories: const [],
        ),
        () => api.forgotPassword('a@example.com'),
      ]) {
        await expectLater(
          call(),
          throwsA(
            isA<ApiException>()
                .having((e) => e.message, 'msg', contains('could not send'))
                .having((e) => e.message, 'no raw text', isNot(contains('Error sending'))),
          ),
        );
      }
    });

    test('a weak password says what the server requires', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/signup', 422, {
        'code': 422,
        'error_code': 'weak_password',
        'msg': 'Password should contain at least one character of each',
      });
      await expectLater(
        api.register(
          email: 'a@example.com',
          password: 'mypassword1',
          name: 'Asha',
          institution: '',
          domains: const [],
          categories: const [],
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'msg',
            allOf(contains('8 characters'), contains('letters and numbers')),
          ),
        ),
      );
    });

    test('other server faults keep their own message', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/recover', 500, {'msg': 'database is down'});
      await expectLater(
        api.forgotPassword('a@example.com'),
        throwsA(
          isA<ApiException>().having((e) => e.message, 'msg', 'database is down'),
        ),
      );
    });

    test('rate limits are explained', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/recover', 429, {'code': 429, 'msg': 'slow down'});
      await expectLater(
        api.forgotPassword('a@example.com'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'msg',
            contains('Wait a minute'),
          ),
        ),
      );
    });
  });

  group('sign-up', () {
    Future<SignUpResult> signUp(FakeSupabase fake, ApiClient api) =>
        api.register(
          email: 'a@example.com',
          password: 'pw-123456',
          name: 'Asha',
          institution: 'IIT',
          graduationYear: 2027,
          domains: ['ai'],
          categories: ['hackathon'],
        );

    test(
      'with email confirmation on, a code is needed and interests ride along',
      () async {
        final (api, fake, _) = _client();
        fake.on('/auth/v1/signup', 200, {
          'id': 'u1',
          'email': 'a@example.com',
          'identities': [
            {'id': 'i1'},
          ],
        });
        final result = await signUp(fake, api);
        expect(result.needsCode, isTrue);
        expect(result.session, isNull);
        final body = fake.bodies.single as Map;
        expect(body['data'], {
          'name': 'Asha',
          'institution': 'IIT',
          'graduation_year': 2027,
          'domains': ['ai'],
          'categories': ['hackathon'],
          // Profile setup is optional: empty unless the student filled it in.
          'degree': '',
          'department': '',
          'academic_year': '',
          'skills': <String>[],
        });
      },
    );

    test('an existing email is reported', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/signup', 200, {
        'id': 'u1',
        'email': 'a@example.com',
        'identities': [],
      });
      await expectLater(
        signUp(fake, api),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'msg',
            contains('already exists'),
          ),
        ),
      );
    });

    test('with confirmation off, the account is signed in at once', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/signup', 200, _authOk('acc', 'ref'));
      final result = await signUp(fake, api);
      expect(result.needsCode, isFalse);
      expect(result.session!.accessToken, 'acc');
    });

    test('the emailed code is verified as an email OTP', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/verify', 200, _authOk('acc', 'ref'));
      final session = await api.verifyEmailCode('a@example.com', '123456');
      expect(session.accessToken, 'acc');
      expect(fake.bodies.single, {
        'type': 'email',
        'email': 'a@example.com',
        'token': '123456',
      });
    });
  });

  group('passwords', () {
    test(
      'reset: code, then new password, then other devices signed out',
      () async {
        final (api, fake, _) = _client();
        fake.on('/auth/v1/verify', 200, _authOk('acc', 'ref'));
        fake.on('/auth/v1/user', 200, {'id': 'u1'});
        fake.on('/auth/v1/logout', 204, null);
        final session = await api.resetPassword(
          'a@example.com',
          '654321',
          'new-pass-99',
        );
        expect(session.accessToken, 'acc');
        expect(fake.paths, [
          '/auth/v1/verify',
          '/auth/v1/user',
          '/auth/v1/logout',
        ]);
        expect(fake.bodies[0], {
          'type': 'recovery',
          'email': 'a@example.com',
          'token': '654321',
        });
        expect(fake.requests[1].method, 'PUT');
        expect(fake.bodies[1], {'password': 'new-pass-99'});
        expect(fake.requests[2].queryParameters, {'scope': 'others'});
        expect(fake.requests[2].headers['Authorization'], 'Bearer acc');
      },
    );

    test(
      'change: a wrong current password is refused before anything changes',
      () async {
        final (api, fake, _) = _client(token: _session(access: 'acc'));
        fake.on('/auth/v1/token', 400, {
          'code': 400,
          'error_code': 'invalid_credentials',
          'msg': 'Invalid login credentials',
        });
        await expectLater(
          api.changePassword('a@example.com', 'wrong', 'new-pass-99'),
          throwsA(
            isA<ApiException>().having(
              (e) => e.message,
              'msg',
              'Current password is incorrect.',
            ),
          ),
        );
        expect(fake.paths, ['/auth/v1/token']);
      },
    );

    test('forgot password never reveals whether the account exists', () async {
      final (api, fake, _) = _client();
      fake.on('/auth/v1/recover', 200, {});
      expect(
        await api.forgotPassword('nobody@example.com'),
        contains('If an account exists'),
      );
    });
  });

  test('category coverage comes from sp_category_status', () async {
    final (api, fake, _) = _client(token: _session(access: 'a1'));
    fake.on('/rest/v1/rpc/sp_category_status', 200, [
      {'category': 'internship', 'sources': 0, 'healthy': 0, 'failing': 0, 'pending': 1, 'items': 0},
      {'category': 'contest', 'sources': 1, 'healthy': 1, 'failing': 0, 'pending': 0, 'items': 9},
    ]);
    final rows = await api.categoryStatus();
    expect(rows.map((r) => r.category), ['internship', 'contest']);
    expect(rows.last.items, 9);
    expect(fake.paths.last, '/rest/v1/rpc/sp_category_status');
  });

  test('sign-out everywhere uses the global scope', () async {
    final (api, fake, _) = _client(token: _session(access: 'acc'));
    fake.on('/auth/v1/logout', 204, null);
    await api.logoutEverywhere();
    expect(fake.requests.single.queryParameters, {'scope': 'global'});
  });

  test('payments are switched off cleanly in this version', () async {
    final (api, _, _) = _client(token: _session(access: 'acc'));
    final plans = await api.plans();
    expect(plans.paymentsEnabled, isFalse);
    await expectLater(
      api.startCheckout('monthly'),
      throwsA(isA<ApiException>()),
    );
  });

  group('keys', () {
    test(
      'a legacy JWT anon key is still sent as the signed-out bearer',
      () async {
        const jwt = 'eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.sig';
        final (api, fake, _) = _client(key: jwt);
        fake.on('/rest/v1/rpc/sp_taxonomy', 200, {
          'free_domain_limit': 3,
          'domains': [],
          'categories': [],
        });
        await api.taxonomy();
        expect(fake.requests.single.headers['apikey'], jwt);
        expect(fake.requests.single.headers['Authorization'], 'Bearer $jwt');
      },
    );
  });

  group('setup', () {
    test(
      'a database without the app functions says it is being set up',
      () async {
        final (api, fake, _) = _client();
        fake.on('/rest/v1/rpc/sp_taxonomy', 404, {
          'code': 'PGRST202',
          'message': 'Could not find the function public.sp_taxonomy',
        });
        await expectLater(
          api.taxonomy(),
          throwsA(
            isA<ApiException>().having(
              (e) => e.message,
              'message',
              contains('being set up'),
            ),
          ),
        );
      },
    );
  });
}
