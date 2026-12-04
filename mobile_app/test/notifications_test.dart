import 'package:flutter_test/flutter_test.dart';

import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/notifications.dart';

Event _e(int id, String title, String category, {String organizer = ''}) =>
    Event.fromJson({
      'id': id,
      'title': title,
      'summary': '',
      'url': 'https://example.com/$id',
      'source': 'devpost',
      'category': category,
      'category_label': category,
      'domains': ['ai'],
      'domain_labels': ['Artificial Intelligence'],
      'organizer': organizer,
      'location': '',
      'mode': '',
      'prize': '',
      'first_seen_at': '2026-12-04T10:00:00+00:00',
    });

void main() {
  group('buildMessage', () {
    test('one item names its kind and organiser, and opens that event', () {
      final m = buildMessage(
          1, [_e(42, 'National AI Hackathon', 'hackathon', organizer: 'AI Club')]);
      expect(m.title, 'New hackathon · AI Club');
      expect(m.body, 'National AI Hackathon');
      expect(m.payload, 'event:42');
    });

    test('contest and research read naturally', () {
      expect(buildMessage(1, [_e(1, 'Round 9', 'contest')]).title,
          'New coding contest');
      expect(buildMessage(1, [_e(1, 'A paper', 'research')]).title,
          'New research paper');
    });

    test('very long organiser names are trimmed', () {
      final m = buildMessage(1, [_e(1, 'X', 'hackathon', organizer: 'O' * 90)]);
      expect(m.title.length, lessThanOrEqualTo('New hackathon · '.length + 40));
    });

    test('several items become one summary that opens the feed', () {
      final m = buildMessage(5, [
        _e(1, 'AI Hackathon', 'hackathon'),
        _e(2, 'ML Paper', 'research'),
        _e(3, 'Third', 'contest'),
      ]);
      expect(m.title, '5 new opportunities for you');
      expect(m.body, 'AI Hackathon; ML Paper and 3 more');
      expect(m.payload, 'feed');
    });

    test('exactly two items has no "and N more"', () {
      final m = buildMessage(
          2, [_e(1, 'First', 'hackathon'), _e(2, 'Second', 'contest')]);
      expect(m.body, 'First; Second');
    });

    test('nothing to say means nothing to show', () {
      final m = buildMessage(0, []);
      expect(m.title, isEmpty);
    });
  });

  test('instant push is off in a build without Firebase settings', () {
    expect(firebaseConfigured, isFalse);
  });
}
