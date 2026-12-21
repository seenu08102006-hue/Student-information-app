import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'models.dart';
import 'providers.dart';
import 'recommendations.dart';

/// Everything a screen may ask for about opportunities.
///
/// Screens depend on this, not on the Supabase client, so a different
/// backend means one new implementation here and no screen changes.
abstract class OpportunityRepository {
  /// The student's feed, ranked by the server (domains, categories, recency).
  Future<FeedPage> recommended({
    String? category,
    int page = 1,
    int pageSize = 20,
  });

  /// Everything, newest first, optionally narrowed. Not personalised.
  Future<FeedPage> search({
    String? query,
    String? category,
    String? domain,
    String? mode,
    DateTime? from,
    DateTime? to,
    int page = 1,
    int pageSize = 20,
  });

  /// Deadlines and start dates within [days], soonest first.
  Future<FeedPage> upcoming({int days = 30, int pageSize = 50});

  Future<FeedPage> saved({String? category, int page = 1, int pageSize = 20});

  Future<void> setSaved(int eventId, bool saved);
}

class SupabaseOpportunityRepository implements OpportunityRepository {
  SupabaseOpportunityRepository(this._api);

  final ApiClient _api;

  @override
  Future<FeedPage> recommended({
    String? category,
    int page = 1,
    int pageSize = 20,
  }) => _api.feed(category: category, page: page, pageSize: pageSize);

  @override
  Future<FeedPage> search({
    String? query,
    String? category,
    String? domain,
    String? mode,
    DateTime? from,
    DateTime? to,
    int page = 1,
    int pageSize = 20,
  }) => _api.explore(
    query: query,
    category: category,
    domain: domain,
    mode: mode,
    from: from,
    to: to,
    page: page,
    pageSize: pageSize,
  );

  @override
  Future<FeedPage> upcoming({int days = 30, int pageSize = 50}) =>
      _api.calendar(days: days, pageSize: pageSize);

  @override
  Future<FeedPage> saved({String? category, int page = 1, int pageSize = 20}) =>
      _api.bookmarks(category: category, page: page, pageSize: pageSize);

  @override
  Future<void> setSaved(int eventId, bool saved) =>
      saved ? _api.addBookmark(eventId) : _api.removeBookmark(eventId);
}

final opportunityRepositoryProvider = Provider<OpportunityRepository>(
  (ref) => SupabaseOpportunityRepository(ref.watch(apiProvider)),
);

/// Saves and unsaves made since the lists on screen were loaded, by event id.
/// Every card for the same item reads this, so Home, Explore and Saved agree
/// without reloading each other.
class SavedOverrides extends Notifier<Map<int, bool>> {
  @override
  Map<int, bool> build() {
    // A different student starts with a clean slate.
    ref.watch(sessionProvider.select((s) => s.user?.id));
    return const {};
  }

  bool isSaved(Event event) => state[event.id] ?? event.bookmarked;

  /// Remember what another screen (the detail page) already saved.
  void record(int eventId, bool saved) => state = {...state, eventId: saved};

  /// Flips the save, instantly on screen; rolls back and rethrows on failure.
  Future<void> toggle(Event event) async {
    final next = !isSaved(event);
    record(event.id, next);
    try {
      await ref.read(opportunityRepositoryProvider).setSaved(event.id, next);
    } on ApiException {
      record(event.id, !next);
      rethrow;
    }
  }
}

final savedOverridesProvider = NotifierProvider<SavedOverrides, Map<int, bool>>(
  SavedOverrides.new,
);

/// The blocks of the home dashboard.
enum HomeSection {
  recommended,
  upcoming,
  hackathons,
  internships,
  news,
  research,
}

/// One home block's items. Each loads (and fails) on its own, so one slow
/// source never blanks the whole screen.
final homeSectionProvider = FutureProvider.family<FeedPage, HomeSection>((
  ref,
  section,
) async {
  final repo = ref.watch(opportunityRepositoryProvider);
  switch (section) {
    case HomeSection.recommended:
      return repo.recommended(pageSize: 8);
    case HomeSection.upcoming:
      final user = ref.watch(sessionProvider.select((s) => s.user));
      final page = await repo.upcoming(days: 45, pageSize: 60);
      final ordered = user == null
          ? page.items.take(4).toList()
          : orderUpcoming(page.items, user, limit: 4);
      return FeedPage(
        items: ordered,
        page: 1,
        pageSize: 4,
        total: page.total,
        hasMore: page.total > 4,
      );
    case HomeSection.hackathons:
      return repo.recommended(category: 'hackathon', pageSize: 8);
    case HomeSection.internships:
      return repo.recommended(category: 'internship', pageSize: 8);
    case HomeSection.news:
      return repo.recommended(category: 'news', pageSize: 3);
    case HomeSection.research:
      return repo.recommended(category: 'research', pageSize: 3);
  }
});

/// What another screen asked Explore to show (a category, or the search box
/// focused). Explore applies it and clears it.
class ExploreRequest {
  const ExploreRequest({this.category, this.focusSearch = false});

  final String? category;
  final bool focusSearch;
}

class ExploreRequests extends Notifier<ExploreRequest?> {
  @override
  ExploreRequest? build() => null;

  void open({String? category, bool focusSearch = false}) =>
      state = ExploreRequest(category: category, focusSearch: focusSearch);

  void clear() => state = null;
}

final exploreRequestProvider =
    NotifierProvider<ExploreRequests, ExploreRequest?>(ExploreRequests.new);
