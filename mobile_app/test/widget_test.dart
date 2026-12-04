import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/ui/theme.dart';
import 'package:studentpulse/ui/widgets.dart';

Map<String, dynamic> _eventJson({
  String? publishedAt,
  bool bookmarked = false,
  List<String> domains = const ['ai'],
  List<String> labels = const ['Artificial Intelligence'],
}) =>
    {
      'id': 7,
      'title': 'National AI Hackathon',
      'summary': 'Build AI solutions for real-world problems.',
      'url': 'https://example.com/hack',
      'source': 'devpost',
      'source_label': 'Devpost hackathons',
      'category': 'hackathon',
      'category_label': 'Hackathons',
      'domains': domains,
      'domain_labels': labels,
      'organizer': 'Example Org',
      'location': 'Online',
      'mode': 'online',
      'prize': r'$5,000',
      'deadline': null,
      'starts_at': null,
      'published_at': publishedAt,
      'first_seen_at': DateTime.now().toUtc().toIso8601String(),
      'bookmarked': bookmarked,
      'score': 31.0,
    };

void main() {
  group('Event', () {
    test('parses the API shape', () {
      final event = Event.fromJson(_eventJson());
      expect(event.id, 7);
      expect(event.category, 'hackathon');
      expect(event.domains, ['ai']);
      expect(event.score, 31.0);
      expect(event.bookmarked, isFalse);
    });

    test('subtitle joins category and first domain', () {
      final event = Event.fromJson(_eventJson());
      expect(event.subtitle, 'Hackathons · Artificial Intelligence');
    });

    test('subtitle falls back to category alone', () {
      final event = Event.fromJson(_eventJson(domains: [], labels: []));
      expect(event.subtitle, 'Hackathons');
    });

    test('relative time reads like a person wrote it', () {
      final now = DateTime.now().toUtc();
      expect(Event.fromJson(_eventJson(publishedAt: now.toIso8601String()))
          .relativeTime, 'Just announced');
      expect(
          Event.fromJson(_eventJson(
                  publishedAt: now
                      .subtract(const Duration(minutes: 5))
                      .toIso8601String()))
              .relativeTime,
          '5 minutes ago');
      expect(
          Event.fromJson(_eventJson(
                  publishedAt:
                      now.subtract(const Duration(hours: 1)).toIso8601String()))
              .relativeTime,
          '1 hour ago');
      expect(
          Event.fromJson(_eventJson(
                  publishedAt:
                      now.subtract(const Duration(days: 3)).toIso8601String()))
              .relativeTime,
          '3 days ago');
    });

    test('mode label is hidden when it only repeats the location', () {
      // Fixture has location "Online" and mode "online".
      expect(Event.fromJson(_eventJson()).modeLabel, '');
      final hybrid = Event.fromJson(
          {..._eventJson(), 'location': 'Bengaluru', 'mode': 'hybrid'});
      expect(hybrid.modeLabel, 'Hybrid');
    });

    test('readable source name, falling back to the key', () {
      expect(Event.fromJson(_eventJson()).sourceLabel, 'Devpost hackathons');
      final legacy = Event.fromJson({..._eventJson()}..remove('source_label'));
      expect(legacy.sourceLabel, 'devpost');
    });

    test('copyWith toggles the bookmark and keeps everything else', () {
      final event = Event.fromJson(_eventJson());
      final saved = event.copyWith(bookmarked: true);
      expect(saved.bookmarked, isTrue);
      expect(saved.title, event.title);
      expect(saved.id, event.id);
    });
  });

  group('User', () {
    test('initials from a full name', () {
      final user = User.fromJson({
        'id': 1,
        'email': 'asha@example.com',
        'name': 'Asha Rao',
        'institution': '',
        'domains': ['ai'],
        'categories': [],
        'created_at': '2026-12-04T00:00:00+00:00',
      });
      expect(user.initials, 'AR');
      expect(user.displayName, 'Asha Rao');
    });

    test('falls back to the email when no name is set', () {
      final user = User.fromJson({
        'id': 1,
        'email': 'asha@example.com',
        'name': '',
        'institution': '',
        'domains': [],
        'categories': [],
        'created_at': '2026-12-04T00:00:00+00:00',
      });
      expect(user.displayName, 'asha');
      expect(user.initials, 'A');
    });
  });

  testWidgets('EventCard shows the title, subtitle and prize',
      (WidgetTester tester) async {
    var tapped = false;
    var bookmarked = false;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: EventCard(
          event: Event.fromJson(_eventJson()),
          onTap: () => tapped = true,
          onToggleBookmark: () => bookmarked = true,
        ),
      ),
    ));

    expect(find.text('National AI Hackathon'), findsOneWidget);
    expect(find.text('Hackathons · Artificial Intelligence'), findsOneWidget);
    expect(find.text(r'$5,000'), findsOneWidget);
    expect(find.text('View details'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.bookmark_border_rounded));
    expect(bookmarked, isTrue);

    await tester.tap(find.text('National AI Hackathon'));
    expect(tapped, isTrue);
  });
}
