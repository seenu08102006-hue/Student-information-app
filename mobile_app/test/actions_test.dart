import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/actions.dart';
import 'package:studentpulse/core/models.dart';

Event _event(String category, {bool verified = true, String? deadline, String? published,
    String? updated, String? checked, String status = ''}) => Event.fromJson({
  'id': 1, 'title': 'Sample', 'url': 'https://example.com/a', 'category': category,
  'first_seen_at': '2026-12-22T09:00:00Z', 'verified': verified, 'deadline': deadline,
  'published_at': published, 'updated_at': updated, 'last_verified_at': checked,
  'status': status,
});

void main() {
  final now = DateTime.utc(2026, 12, 22, 10, 0);

  test('each category gets its own official action', () {
    final labels = {
      for (final c in ['hackathon', 'internship', 'contest', 'quiz', 'research', 'news',
          'workshop', 'conference', 'scholarship'])
        c: officialAction(_event(c), now: now).label,
    };
    expect(labels, {
      'hackathon': 'Register now', 'internship': 'Apply now', 'contest': 'Participate now',
      'quiz': 'Register now', 'research': 'Read paper', 'news': 'Read full article',
      'workshop': 'Register now', 'conference': 'View conference', 'scholarship': 'Apply now',
    });
  });

  test('a passed deadline closes registration but keeps the details', () {
    final action = officialAction(_event('internship', deadline: '2026-12-01T00:00:00Z'), now: now);
    expect(action.closed, isTrue);
    expect(action.label, 'View official details');
    // Papers and news have no registration to close.
    expect(officialAction(_event('research', deadline: '2026-12-01T00:00:00Z'), now: now).closed, isFalse);
  });

  test('an unconfirmed link never says Apply', () {
    expect(officialAction(_event('internship', verified: false), now: now).label, 'View official details');
  });

  test('publication time is shown only when the source gave one', () {
    final published = _event('news', published: '2026-12-22T09:55:00Z');
    expect(freshnessLine(published, now: now), startsWith('Published 5 min ago'));
    final discovered = _event('news');
    expect(freshnessLine(discovered, now: now), startsWith('Found 1 h ago'));
    expect(freshnessLine(discovered, now: now), isNot(contains('Published')));
  });

  test('recent updates and the last check are shown', () {
    final e = _event('hackathon', published: '2026-12-20T10:00:00Z',
        updated: '2026-12-22T09:30:00Z', checked: '2026-12-22T09:50:00Z');
    expect(freshnessLine(e, now: now), 'Published 2 d ago · Updated 30 min ago · Last checked 10 min ago');
  });

  test('server status closes, pauses and labels items', () {
    expect(officialAction(_event('internship', status: 'registration_closed'), now: now).closed, isTrue);
    expect(officialAction(_event('workshop', status: 'cancelled'), now: now).closed, isTrue);
    final postponed = officialAction(_event('hackathon', status: 'postponed'), now: now);
    expect(postponed.closed, isFalse);
    expect(postponed.label, 'View official details');
    expect(statusLabel(_event('hackathon', status: 'closing_soon')), 'Closing soon');
    expect(statusLabel(_event('news', status: 'published')), '');
  });
}
