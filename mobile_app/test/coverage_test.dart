import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/coverage.dart';

CategoryStatus _status({int sources = 1, int healthy = 1, int failing = 0, int pending = 0, int items = 0}) =>
    CategoryStatus(
      category: 'internship',
      sources: sources,
      healthy: healthy,
      failing: failing,
      pending: pending,
      items: items,
      lastSuccessAt: DateTime(2026, 12, 22, 10, 0),
    );

void main() {
  final now = DateTime(2026, 12, 22, 10, 20);

  test('no connected source is said only when the backend says so', () {
    final s = emptyStateFor(label: 'Internships', status: _status(sources: 0, healthy: 0), now: now);
    expect(s.title, 'No source connected for internships yet');
    expect(s.noSource, isTrue);
    final pending = emptyStateFor(label: 'Internships', status: _status(sources: 0, healthy: 0, pending: 2), now: now);
    expect(pending.message, contains('awaiting permission'));
  });

  test('connected but nothing current is not called "not connected"', () {
    final s = emptyStateFor(label: 'Internships', status: _status(), now: now);
    expect(s.title, 'No open internships right now');
    expect(s.message, contains('Last checked 20 min ago'));
    expect(s.noSource, isFalse);
  });

  test('all sources failing is reported as unavailable', () {
    final s = emptyStateFor(label: 'Hackathons', status: _status(sources: 2, healthy: 0, failing: 2), now: now);
    expect(s.title, 'Sources are temporarily unavailable');
  });

  test('the student\'s own search and filters come first', () {
    expect(emptyStateFor(label: 'News', status: _status(sources: 0), query: 'rust').title, 'No results for "rust"');
    expect(emptyStateFor(label: 'News', status: _status(sources: 0), filtered: true).title,
        'Nothing matches these filters');
  });

  test('unknown backend status makes no claim about sources', () {
    final s = emptyStateFor(label: 'Quizzes', status: null);
    expect(s.title, 'Nothing here yet');
    expect(s.message, isNot(contains('connected')));
  });

  test('status rows parse defensively', () {
    final s = CategoryStatus.fromJson({
      'category': 'contest', 'sources': 1, 'healthy': 1, 'failing': 0, 'pending': 0, 'items': 7,
      'last_success_at': '2026-12-22T10:00:00+00:00',
    });
    expect(s.items, 7);
    expect(s.lastSuccessAt, isNotNull);
    final bad = CategoryStatus.fromJson({'category': 'quiz', 'last_success_at': 'nonsense'});
    expect(bad.sources, 0);
    expect(bad.lastSuccessAt, isNull);
  });
}
