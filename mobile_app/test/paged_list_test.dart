import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/screens/paged_list.dart';
import 'package:studentpulse/core/store.dart';
import 'package:studentpulse/ui/theme.dart';

Event _event(int id, String title, {bool bookmarked = true}) => Event.fromJson({
      'id': id,
      'title': title,
      'summary': '',
      'url': 'https://example.com/$id',
      'source': 'devpost',
      'source_label': 'Devpost hackathons',
      'category': 'hackathon',
      'category_label': 'Hackathons',
      'domains': ['ai'],
      'domain_labels': ['Artificial Intelligence'],
      'organizer': '',
      'location': '',
      'mode': '',
      'prize': '',
      'first_seen_at': DateTime.now().toUtc().toIso8601String(),
      'bookmarked': bookmarked,
    });

void main() {
  // Regression: the Saved tab lives in an IndexedStack and was built once at
  // sign-in, so items saved from Home never appeared until the app restarted.
  testWidgets('refreshSignal reloads the list with what is saved now',
      (tester) async {
    final saved = <Event>[];
    var loads = 0;
    final signal = ValueNotifier<int>(0);

    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: PagedEventList(
          state: AppState(),
          refreshSignal: signal,
          emptyTitle: 'Nothing saved yet',
          loader: (page) async {
            loads++;
            return FeedPage(
              items: List.of(saved),
              page: 1,
              pageSize: 20,
              total: saved.length,
              hasMore: false,
            );
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(loads, 1);
    expect(find.text('Nothing saved yet'), findsOneWidget);

    // Student bookmarks something on another tab, then opens Saved.
    saved.add(_event(1, 'National AI Hackathon'));
    signal.value++;
    await tester.pumpAndSettle();

    expect(loads, 2);
    expect(find.text('National AI Hackathon'), findsOneWidget);
    expect(find.text('Nothing saved yet'), findsNothing);
  });

  testWidgets('no signal means no surprise reloads', (tester) async {
    var loads = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: PagedEventList(
          state: AppState(),
          emptyTitle: 'Empty',
          loader: (page) async {
            loads++;
            return FeedPage.empty;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(loads, 1);
  });
}
