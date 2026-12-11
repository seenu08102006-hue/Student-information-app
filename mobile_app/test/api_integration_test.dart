// Drives the app's real ApiClient against a running backend.
//
// Skipped unless a server address is passed in:
//   flutter test test/api_integration_test.dart \
//     --dart-define=STUDENTPULSE_IT_URL=http://127.0.0.1:8000
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/notifications.dart';

const _url = String.fromEnvironment('STUDENTPULSE_IT_URL');

void main() {
  final skip = _url.isEmpty ? 'set STUDENTPULSE_IT_URL to run' : null;

  test('full student journey through the app client', () async {
    final guest = ApiClient(baseUrl: _url);
    expect(await guest.ping(), isTrue, reason: 'server must be reachable');

    // Taxonomy drives the interests screen.
    final taxonomy = await guest.taxonomy();
    expect(taxonomy.domains.map((d) => d.key), contains('ai'));
    expect(taxonomy.categories.map((c) => c.key), contains('hackathon'));

    // Sign up exactly as the app does.
    final email = 'app-it-${Random().nextInt(1 << 30)}@example.com';
    final session = await guest.register(
      email: email,
      password: 'app-integration-pass',
      name: 'Integration Student',
      institution: 'Test College',
      graduationYear: 2027,
      domains: ['ai', 'cse'],
      categories: ['hackathon', 'contest'],
    );
    expect(session.user.domains, ['ai', 'cse']);

    final api = ApiClient(baseUrl: _url, token: session.token);

    // Feed parses into the app's models without a single field mismatch.
    final feed = await api.feed(pageSize: 10);
    expect(feed.items, isNotEmpty);
    final first = feed.items.first;
    expect(first.title, isNotEmpty);
    expect(first.subtitle, isNotEmpty);
    expect(first.relativeTime, isNotEmpty);

    // Paging works.
    if (feed.hasMore) {
      final page2 = await api.feed(page: 2, pageSize: 10);
      expect(page2.items.first.id, isNot(first.id));
    }

    // The phone's HTTP stack (dart:io) asks for gzip by default and unpacks
    // it, so the server's compression saves data with no app changes.
    final io = HttpClient();
    final request = await io.getUrl(Uri.parse('$_url/api/feed?page_size=20'));
    request.headers.set('Authorization', 'Bearer ${session.token}');
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    expect(response.compressionState,
        HttpClientResponseCompressionState.decompressed,
        reason: 'feed should arrive gzipped and be unpacked');
    expect((jsonDecode(body) as Map)['items'], isNotEmpty);
    io.close();

    // Category tab.
    final hacks = await api.feed(category: 'hackathon');
    expect(hacks.items.every((e) => e.category == 'hackathon'), isTrue);

    // Explore search.
    final search = await api.explore(query: 'learning');
    expect(search.total, greaterThan(0));

    // Bookmark round trip.
    await api.addBookmark(first.id);
    final saved = await api.bookmarks();
    expect(saved.items.single.id, first.id);
    expect(saved.items.single.bookmarked, isTrue);
    await api.removeBookmark(first.id);
    expect((await api.bookmarks()).items, isEmpty);

    // The background notification check, exactly as the phone calls it.
    final start = await api.newForMe();
    expect(start.items, isEmpty, reason: 'first check must not flood');
    expect(start.cursor, greaterThan(0));
    // Clamped: a young server may hold fewer than 40 items.
    final missed =
        await api.newForMe(afterId: max(0, start.cursor - 40), limit: 3);
    expect(missed.cursor, start.cursor);
    expect(missed.items.length, lessThanOrEqualTo(3));
    if (missed.items.isNotEmpty) {
      final message = buildMessage(missed.count, missed.items);
      expect(message.title, isNotEmpty);
    }

    // Edit interests from the profile.
    final updated = await api.updateProfile(domains: ['medical']);
    expect(updated.domains, ['medical']);

    // Errors surface as readable messages, not stack traces.
    try {
      await guest.login(email, 'definitely-wrong');
      fail('wrong password must throw');
    } on ApiException catch (e) {
      expect(e.statusCode, 401);
      expect(e.message, 'Incorrect email or password.');
    }

    // An unreachable server produces a friendly message.
    final dead = ApiClient(baseUrl: 'http://127.0.0.1:1');
    expect(await dead.ping(), isFalse);

    // Delete account.
    await api.deleteAccount();
    try {
      await api.me();
      fail('token must die with the account');
    } on ApiException catch (e) {
      expect(e.isAuthError, isTrue);
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
}
