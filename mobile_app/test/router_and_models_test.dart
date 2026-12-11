import 'package:flutter_test/flutter_test.dart';

import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/router.dart';

User _user({bool premium = false, int? limit = 3}) => User.fromJson({
      'id': 1,
      'email': 'asha@example.com',
      'name': 'Asha Rao',
      'institution': '',
      'domains': ['ai'],
      'categories': [],
      'created_at': '2026-12-04T00:00:00+00:00',
      'role': 'student',
      'is_premium': premium,
      'premium_until': premium ? '2027-01-01T00:00:00+00:00' : null,
      'domain_limit': limit,
    });

Event _event({String? deadline, bool verified = true, String shortSummary = ''}) =>
    Event.fromJson({
      'id': 1,
      'title': 'T',
      'summary': 'The long summary text.',
      'short_summary': shortSummary,
      'url': 'https://example.com',
      'source': 's',
      'category': 'hackathon',
      'category_label': 'Hackathons',
      'domains': [],
      'domain_labels': [],
      'organizer': '',
      'location': '',
      'mode': '',
      'prize': '',
      'verified': verified,
      'deadline': deadline,
      'first_seen_at': DateTime.now().toUtc().toIso8601String(),
    });

void main() {
  group('router redirects', () {
    const loading = SessionState();
    const signedOut = SessionState(ready: true, introSeen: true);
    const firstLaunch = SessionState(ready: true);
    final signedIn = SessionState(ready: true, token: 't', user: _user());

    test('nothing happens until the stored session has been checked', () {
      expect(redirectFor(session: loading, path: '/home'), '/splash');
      expect(redirectFor(session: loading, path: '/splash'), isNull);
    });

    test('signed-out people can only reach sign-in, settings and interests', () {
      expect(redirectFor(session: signedOut, path: '/home'), '/login');
      expect(redirectFor(session: signedOut, path: '/premium'), '/login');
      expect(redirectFor(session: signedOut, path: '/event/5'), '/login');
      expect(redirectFor(session: signedOut, path: '/splash'), '/login');
      for (final ok in ['/login', '/register', '/verify', '/forgot', '/settings', '/interests']) {
        expect(redirectFor(session: signedOut, path: ok), isNull, reason: ok);
      }
    });

    test('a first launch shows the onboarding slides before anything else', () {
      expect(redirectFor(session: firstLaunch, path: '/splash'), '/welcome');
      expect(redirectFor(session: firstLaunch, path: '/login'), '/welcome');
      expect(redirectFor(session: firstLaunch, path: '/home'), '/welcome');
      expect(redirectFor(session: firstLaunch, path: '/welcome'), isNull);
    });

    test('signed-in people are moved past the splash, onboarding and sign-in', () {
      expect(redirectFor(session: signedIn, path: '/splash'), '/home');
      expect(redirectFor(session: signedIn, path: '/login'), '/home');
      for (final done in ['/welcome', '/register', '/verify', '/forgot']) {
        expect(redirectFor(session: signedIn, path: done), '/home', reason: done);
      }
      for (final stay in ['/home', '/calendar', '/premium', '/event/9', '/for-you', '/notifications',
          '/profile/edit', '/interests']) {
        expect(redirectFor(session: signedIn, path: stay), isNull, reason: stay);
      }
    });

    test('a token without a loaded user is not "signed in"', () {
      final half = const SessionState(ready: true, token: 't', introSeen: true);
      expect(half.isSignedIn, isFalse);
      expect(redirectFor(session: half, path: '/home'), '/login');
    });
  });

  group('event deadlines and summaries', () {
    String inFuture(Duration d) => DateTime.now().toUtc().add(d).toIso8601String();

    test('labels read like a person wrote them', () {
      expect(_event().deadlineLabel, '');
      expect(_event(deadline: inFuture(const Duration(days: 5, hours: 1))).deadlineLabel, 'Closes in 5 days');
      expect(_event(deadline: inFuture(const Duration(hours: 10, minutes: 5))).deadlineLabel, 'Closes in 10 hours');
      expect(_event(deadline: inFuture(const Duration(minutes: 20))).deadlineLabel, 'Closes within the hour');
      expect(_event(deadline: inFuture(const Duration(days: -1))).deadlineLabel, 'Closed');
    });

    test('only open deadlines inside two days are urgent', () {
      expect(_event(deadline: inFuture(const Duration(hours: 30))).deadlineIsUrgent, isTrue);
      expect(_event(deadline: inFuture(const Duration(days: 5))).deadlineIsUrgent, isFalse);
      expect(_event(deadline: inFuture(const Duration(days: -1))).deadlineIsUrgent, isFalse);
      expect(_event().deadlineIsUrgent, isFalse);
    });

    test('cards prefer the short summary', () {
      expect(_event(shortSummary: 'Short.').blurb, 'Short.');
      expect(_event().blurb, 'The long summary text.');
    });

    test('links are unverified unless the server says so', () {
      expect(_event().verified, isTrue);
      expect(_event(verified: false).verified, isFalse);
      final legacy = Event.fromJson({..._eventJson()}..remove('verified'));
      expect(legacy.verified, isFalse);
    });
  });

  group('premium and billing models', () {
    test('free and premium users', () {
      expect(_user().isPremium, isFalse);
      expect(_user().domainLimit, 3);
      final pro = _user(premium: true, limit: null);
      expect(pro.isPremium, isTrue);
      expect(pro.domainLimit, isNull);
      expect(pro.premiumUntil, startsWith('2027'));
    });

    test('plan labels', () {
      Plan p(double rupees, int months) => Plan.fromJson({
            'code': 'x', 'name': 'X', 'price_rupees': rupees, 'period_months': months});
      expect(p(49, 1).priceLabel, '\u20b949');
      expect(p(49.5, 1).priceLabel, '\u20b949.50');
      expect(p(49, 1).periodLabel, 'per month');
      expect(p(129, 3).periodLabel, 'every 3 months');
      expect(p(499, 12).periodLabel, 'per year');
    });

    test('subscription status with and without a running subscription', () {
      final none = SubscriptionStatus.fromJson({
        'payments_enabled': true, 'is_premium': false, 'premium_until': null, 'subscription': null});
      expect(none.hasRunningSubscription, isFalse);
      final running = SubscriptionStatus.fromJson({
        'payments_enabled': true, 'is_premium': true, 'premium_until': '2027-01-01T00:00:00+00:00',
        'subscription': {
          'plan': 'monthly', 'status': 'active',
          'renews_or_ends': '2027-01-01T00:00:00+00:00', 'will_cancel_at_period_end': true}});
      expect(running.hasRunningSubscription, isTrue);
      expect(running.willCancel, isTrue);
      expect(running.plan, 'monthly');
    });

    test('a notification check can carry a reminder', () {
      final n = NewItems.fromJson({
        'cursor': 5, 'count': 0, 'items': [],
        'reminder': {'title': 'Deadline in 5 hours', 'body': 'Hack', 'payload': 'event:3'}});
      expect(n.reminder!.payload, 'event:3');
      expect(NewItems.fromJson({'cursor': 5, 'count': 0, 'items': []}).reminder, isNull);
    });
  });
}

Map<String, dynamic> _eventJson() => {
      'id': 1,
      'title': 'T',
      'summary': '',
      'url': 'https://example.com',
      'source': 's',
      'category': 'hackathon',
      'category_label': 'Hackathons',
      'domains': [],
      'domain_labels': [],
      'organizer': '',
      'location': '',
      'mode': '',
      'prize': '',
      'first_seen_at': '2026-12-04T00:00:00+00:00',
    };
