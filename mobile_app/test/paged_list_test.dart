import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/screens/paged_list.dart';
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
  'verified': true,
  'first_seen_at': DateTime.now().toUtc().toIso8601String(),
  'bookmarked': bookmarked,
});

/// The list opens events through the router, so tests host it in one.
Widget _host(Widget child) => ProviderScope(
  child: MaterialApp.router(
    theme: buildTheme(),
    routerConfig: GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(body: child),
        ),
        GoRoute(
          path: '/event/:id',
          builder: (_, state) =>
              Scaffold(body: Text('detail ${state.pathParameters['id']}')),
        ),
      ],
    ),
  ),
);

void main() {
  // Regression: the Saved tab is kept alive and was built once at sign-in, so
  // items saved from Home never appeared until the app restarted.
  testWidgets('refreshOn reloads the list with what is saved now', (
    tester,
  ) async {
    final saved = <Event>[];
    var loads = 0;

    await tester.pumpWidget(
      _host(
        PagedEventList(
          refreshOn: savedRefreshProvider,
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
    );
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text('Nothing saved yet'), findsOneWidget);

    // Student bookmarks something on another tab, then opens Saved.
    saved.add(_event(1, 'National AI Hackathon'));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(PagedEventList)),
    );
    container.read(savedRefreshProvider.notifier).bump();
    await tester.pumpAndSettle();

    expect(loads, 2);
    expect(find.text('National AI Hackathon'), findsOneWidget);
    expect(find.text('Nothing saved yet'), findsNothing);
  });

  testWidgets('no signal means no surprise reloads', (tester) async {
    var loads = 0;
    await tester.pumpWidget(
      _host(
        PagedEventList(
          emptyTitle: 'Empty',
          loader: (page) async {
            loads++;
            return FeedPage.empty;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(loads, 1);
  });

  testWidgets('tapping a card opens its detail route', (tester) async {
    await tester.pumpWidget(
      _host(
        PagedEventList(
          emptyTitle: 'Empty',
          loader: (page) async => FeedPage(
            items: [_event(7, 'Open me', bookmarked: false)],
            page: 1,
            pageSize: 20,
            total: 1,
            hasMore: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open me'));
    await tester.pumpAndSettle();
    expect(find.text('detail 7'), findsOneWidget);
  });

  testWidgets('refresh failure retains content and retry recovers', (
    tester,
  ) async {
    var fail = false;
    var version = 1;
    await tester.pumpWidget(
      _host(
        PagedEventList(
          emptyTitle: 'Empty',
          loader: (page) async {
            if (fail) throw ApiException('Check your connection.');
            return FeedPage(
              items: [_event(version, 'Event $version')],
              page: 1,
              pageSize: 20,
              total: 1,
              hasMore: false,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Event 1'), findsOneWidget);
    final state = tester.state<PagedEventListState>(
      find.byType(PagedEventList),
    );
    fail = true;
    await state.reload();
    await tester.pumpAndSettle();
    expect(find.text('Event 1'), findsOneWidget);
    expect(
      find.text('Could not refresh. Showing previously loaded items.'),
      findsOneWidget,
    );
    fail = false;
    version = 2;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Event 2'), findsOneWidget);
    expect(find.text('Event 1'), findsNothing);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets(
    'short first page can load more; errors retry without duplicate cards',
    (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        _host(
          PagedEventList(
            emptyTitle: 'Empty',
            loader: (page) async {
              if (page == 2 && attempts++ == 0) {
                throw ApiException('Check your connection.');
              }
              return FeedPage(
                items: page == 1
                    ? [_event(1, 'First')]
                    : [_event(1, 'First'), _event(2, 'Second')],
                page: page,
                pageSize: 20,
                total: 2,
                hasMore: page == 1,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('First'), findsOneWidget);
      await tester.tap(find.text('Retry loading more'));
      await tester.pumpAndSettle();
      expect(find.text('First'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
    },
  );
}
