// Drives the app's real ApiClient against the live Supabase project.
//
// Skipped unless the project and a confirmed test account are passed in:
//   flutter test test/api_integration_test.dart \
//     --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
//     --dart-define=SUPABASE_ANON_KEY=<anon key> \
//     --dart-define=SP_IT_EMAIL=<test account> \
//     --dart-define=SP_IT_PASSWORD=<its password>
//
// The test account is left as it was found (interests restored, bookmark
// removed). Run the Collect workflow at least once first so there is data.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/notifications.dart';

const _email = String.fromEnvironment('SP_IT_EMAIL');
const _password = String.fromEnvironment('SP_IT_PASSWORD');

void main() {
  final skip = !ApiClient.isConfigured || _email.isEmpty || _password.isEmpty
      ? 'pass SUPABASE_URL, SUPABASE_ANON_KEY, SP_IT_EMAIL and SP_IT_PASSWORD'
      : null;

  test('full student journey through the app client', () async {
    final guest = ApiClient();
    expect(await guest.diagnose(), isNull, reason: 'project must be reachable');

    // The interests screen works before sign-in.
    final taxonomy = await guest.taxonomy();
    expect(taxonomy.domains.map((d) => d.key), contains('ai'));
    expect(taxonomy.categories.map((c) => c.key), contains('hackathon'));

    // Wrong password: a readable message, not a stack trace.
    try {
      await ApiClient().login(_email, 'definitely-wrong-${Random().nextInt(1 << 20)}');
      fail('wrong password must throw');
    } on ApiException catch (e) {
      expect(e.message, 'Incorrect email or password.');
    }

    final session = await guest.login(_email, _password);
    final renewed = <String>[];
    final api = ApiClient(token: session.encode(), onSessionChanged: renewed.add);
    final me = await api.me();
    expect(me.email, _email.toLowerCase());
    final originalDomains = me.domains;
    final originalCategories = me.categories;

    try {
      // Feed parses into the app's models without a single field mismatch.
      final feed = await api.feed(pageSize: 10);
      expect(feed.items, isNotEmpty, reason: 'run the Collect workflow first');
      final first = feed.items.first;
      expect(first.title, isNotEmpty);
      expect(first.relativeTime, isNotEmpty);
      if (feed.hasMore) {
        final page2 = await api.feed(page: 2, pageSize: 10);
        expect(page2.items.first.id, isNot(first.id));
      }

      final hacks = await api.feed(category: 'hackathon');
      expect(hacks.items.every((e) => e.category == 'hackathon'), isTrue);

      final search = await api.explore(query: 'a');
      expect(search.total, greaterThan(0));
      await api.calendar();

      // Bookmark round trip.
      await api.addBookmark(first.id);
      final saved = await api.bookmarks();
      expect(saved.items.map((e) => e.id), contains(first.id));
      expect((await api.event(first.id)).bookmarked, isTrue);
      await api.removeBookmark(first.id);
      expect((await api.event(first.id)).bookmarked, isFalse);
      await api.markSeen(first.id);

      // The background notification check, exactly as the phone calls it.
      final start = await api.newForMe();
      expect(start.items, isEmpty, reason: 'first check must not flood');
      expect(start.cursor, greaterThan(0));
      final missed = await api.newForMe(afterId: max(0, start.cursor - 40), limit: 3);
      expect(missed.cursor, start.cursor);
      expect(missed.items.length, lessThanOrEqualTo(3));
      if (missed.items.isNotEmpty) {
        expect(buildMessage(missed.count, missed.items).title, isNotEmpty);
      }

      // Edit interests; the free limit is enforced by the database.
      final updated = await api.updateProfile(domains: ['medical']);
      expect(updated.domains, ['medical']);
      if (!me.isPremium) {
        try {
          await api.updateProfile(domains: ['ai', 'cse', 'ece', 'law']);
          fail('free limit must hold');
        } on ApiException catch (e) {
          expect(e.message, contains('Free accounts'));
        }
      }
    } finally {
      await api.updateProfile(domains: originalDomains, categories: originalCategories);
    }

    // Payments are off in this version, cleanly.
    expect((await api.plans()).paymentsEnabled, isFalse);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
}
