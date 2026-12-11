import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/recommendations.dart';

// Sample data for tests only.
final _now = DateTime(2026, 12, 12, 10);

Event _event({
  int id = 1,
  String category = 'hackathon',
  String categoryLabel = 'Hackathons',
  List<String> domains = const ['ai'],
  List<String> domainLabels = const ['Artificial Intelligence'],
  DateTime? deadline,
  DateTime? firstSeen,
}) =>
    Event.fromJson({
      'id': id,
      'title': 'Sample $id',
      'url': 'https://example.com/$id',
      'category': category,
      'category_label': categoryLabel,
      'domains': domains,
      'domain_labels': domainLabels,
      'first_seen_at': (firstSeen ?? _now.subtract(const Duration(days: 10))).toUtc().toIso8601String(),
      'deadline': deadline?.toUtc().toIso8601String(),
    });

User _user({List<String> domains = const ['ai'], List<String> categories = const []}) => User.fromJson({
      'id': 'u1',
      'email': 'student@example.com',
      'name': 'Sample Student',
      'domains': domains,
      'categories': categories,
    });

void main() {
  group('reasons', () {
    test('a shared domain is named, briefly', () {
      final reasons = reasonsFor(_event(), _user(), now: _now);
      expect(reasons.first.kind, ReasonKind.domain);
      expect(reasons.first.text, 'Matches your AI interest');
    });

    test('a followed category, a close deadline and freshness each count', () {
      final event = _event(
        domains: const ['web'],
        domainLabels: const ['Web Development'],
        deadline: _now.add(const Duration(days: 3)),
        firstSeen: _now.subtract(const Duration(hours: 5)),
      );
      final kinds = reasonsFor(event, _user(categories: ['hackathon']), now: _now).map((r) => r.kind);
      expect(kinds, [ReasonKind.category, ReasonKind.deadline, ReasonKind.fresh]);
    });

    test('nothing in common means no invented reason', () {
      final event = _event(domains: const ['law'], domainLabels: const ['Law']);
      expect(reasonsFor(event, _user(), now: _now), isEmpty);
      expect(reasonLine(event, _user(), now: _now), isNull);
    });

    test('open-to-all items say so when nothing else matches', () {
      final event = _event(domains: const ['general'], domainLabels: const ['General']);
      expect(reasonLine(event, _user(), now: _now), 'Open to students of any field');
    });

    test('the card line is the strongest reason; a deadline only when it is the only one', () {
      final soon = DateTime.now().add(const Duration(days: 2, hours: 2));
      expect(reasonLine(_event(deadline: soon), _user()), 'Matches your AI interest');
      final unrelated = _event(domains: const ['law'], domainLabels: const ['Law'], deadline: soon);
      expect(reasonLine(unrelated, _user()), 'Closes in 2 days');
    });
  });

  group('upcoming dates', () {
    test('matches come first, each group soonest first, past dates dropped', () {
      final other = _event(id: 1, domains: const ['law'], deadline: _now.add(const Duration(days: 1)));
      final laterMatch = _event(id: 2, deadline: _now.add(const Duration(days: 9)));
      final soonMatch = _event(id: 3, deadline: _now.add(const Duration(days: 4)));
      final past = _event(id: 4, deadline: _now.subtract(const Duration(days: 1)));
      final ordered = orderUpcoming([other, laterMatch, soonMatch, past], _user(), now: _now);
      expect(ordered.map((e) => e.id), [3, 2, 1]);
    });

    test('the limit applies after ordering', () {
      final events = [for (var i = 1; i <= 8; i++) _event(id: i, deadline: _now.add(Duration(days: i)))];
      expect(orderUpcoming(events, _user(), now: _now, limit: 3).map((e) => e.id), [1, 2, 3]);
    });
  });

  group('profile details', () {
    test('are read from the server and summarised', () {
      final user = User.fromJson({
        'id': 'u1',
        'email': 'student@example.com',
        'degree': 'B.Tech / B.E.',
        'academic_year': '3rd year',
        'department': 'Computer Science',
        'skills': ['Python', 'Flutter'],
      });
      expect(user.studySummary, 'B.Tech / B.E. · 3rd year · Computer Science');
      expect(user.skills, ['Python', 'Flutter']);
      expect(user.profileIncomplete, isFalse);
    });

    test('an older server without them means an incomplete profile, not a crash', () {
      final user = _user();
      expect(user.degree, '');
      expect(user.skills, isEmpty);
      expect(user.studySummary, '');
      expect(user.profileIncomplete, isTrue);
    });
  });

  test('greeting follows the time of day', () {
    expect(greetingFor(DateTime(2026, 1, 1, 8)), 'Good morning');
    expect(greetingFor(DateTime(2026, 1, 1, 13)), 'Good afternoon');
    expect(greetingFor(DateTime(2026, 1, 1, 20)), 'Good evening');
  });
}
