import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/brand.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/update.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'paged_list.dart';
import 'update_dialog.dart';

/// Tab positions, matching the order of the router's branches.
class Tabs {
  static const home = 0;
  static const explore = 1;
  static const calendar = 2;
  static const saved = 3;
  static const profile = 4;
}

/// The signed-in frame: bottom navigation around whichever tab is showing.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  @override
  void initState() {
    super.initState();
    // A tap that launched the app may already be waiting.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handlePendingOpen();
      _offerUpdate();
    });
  }

  /// Offered once per app start, so "Later" really means later.
  static bool _updateOffered = false;

  Future<void> _offerUpdate() async {
    if (_updateOffered) return;
    _updateOffered = true;
    final update = await ref.read(updateProvider.future);
    if (update != null && mounted) await showUpdateDialog(context, update);
  }

  /// Act on a tapped notification: open that event, or a tab for a summary.
  void _handlePendingOpen() {
    if (!mounted) return;
    final payload = ref.read(sessionProvider).pendingOpen;
    if (payload == null) return;
    ref.read(sessionProvider.notifier).consumePendingOpen();

    if (payload.startsWith('event:')) {
      final id = int.tryParse(payload.substring('event:'.length));
      widget.navigationShell.goBranch(Tabs.home);
      if (id != null) context.push('/event/$id');
    } else if (payload == 'saved') {
      _select(Tabs.saved);
    } else {
      widget.navigationShell.goBranch(Tabs.home);
    }
  }

  void _select(int index) {
    // Tabs stay alive once built, so the Saved tab must be told to reload
    // each time it is opened or it would show what was saved at sign-in.
    if (index == Tabs.saved && widget.navigationShell.currentIndex != Tabs.saved) {
      ref.read(savedRefreshProvider.notifier).bump();
    }
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(
      sessionProvider.select((s) => s.pendingOpen),
      (_, next) {
        if (next != null) _handlePendingOpen();
      },
    );

    return Scaffold(
      body: widget.navigationShell,
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: BottomNavigationBar(
          currentIndex: widget.navigationShell.currentIndex,
          onTap: _select,
          items: const [
            BottomNavigationBarItem(
                icon: Icon(Icons.home_outlined),
                activeIcon: Icon(Icons.home_rounded),
                label: 'Home'),
            BottomNavigationBarItem(
                icon: Icon(Icons.explore_outlined),
                activeIcon: Icon(Icons.explore_rounded),
                label: 'Explore'),
            BottomNavigationBarItem(
                icon: Icon(Icons.event_outlined),
                activeIcon: Icon(Icons.event_rounded),
                label: 'Calendar'),
            BottomNavigationBarItem(
                icon: Icon(Icons.bookmark_border_rounded),
                activeIcon: Icon(Icons.bookmark_rounded),
                label: 'Saved'),
            BottomNavigationBarItem(
                icon: Icon(Icons.person_outline_rounded),
                activeIcon: Icon(Icons.person_rounded),
                label: 'Profile'),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Home: the personalised feed
// ---------------------------------------------------------------------------

class FeedTab extends ConsumerStatefulWidget {
  const FeedTab({super.key});

  @override
  ConsumerState<FeedTab> createState() => _FeedTabState();
}

class _FeedTabState extends ConsumerState<FeedTab> {
  String? _category;
  int _total = 0;

  static const _filters = <({String? key, String label})>[
    (key: null, label: 'For you'),
    (key: 'hackathon', label: 'Hackathons'),
    (key: 'contest', label: 'Contests'),
    (key: 'quiz', label: 'Quizzes'),
    (key: 'internship', label: 'Internships'),
    (key: 'scholarship', label: 'Scholarships'),
    (key: 'research', label: 'Research'),
    (key: 'workshop', label: 'Workshops'),
    (key: 'news', label: 'News'),
  ];

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider.select((s) => s.user));

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        toolbarHeight: 66,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              user == null ? appName : 'Hi, ${user.displayName}',
              style: const TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.4),
            ),
            const SizedBox(height: 2),
            Text(
              _total > 0
                  ? '$_total updates matched to you'
                  : 'Your live opportunity feed',
              style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          FilterTabs(
            options: _filters,
            selected: _category,
            onSelected: (key) => setState(() => _category = key),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: PagedEventList(
              // The key makes a filter change rebuild the list from page 1.
              key: ValueKey('feed-${_category ?? 'all'}'),
              loader: (page) =>
                  ref.read(apiProvider).feed(category: _category, page: page),
              onCountChanged: (total) {
                if (mounted && _category == null) setState(() => _total = total);
              },
              emptyIcon: Icons.auto_awesome_outlined,
              emptyTitle: _category == null
                  ? 'Nothing matched yet'
                  : 'No ${_filters.firstWhere((f) => f.key == _category).label.toLowerCase()} right now',
              emptyMessage: _category == null
                  ? 'The collector is still gathering, or your interests are very narrow. Add a few more in Profile.'
                  : 'Pull down to refresh, or try another filter.',
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Explore: search everything, personalisation aside
// ---------------------------------------------------------------------------

class ExploreTab extends ConsumerStatefulWidget {
  const ExploreTab({super.key});

  @override
  ConsumerState<ExploreTab> createState() => _ExploreTabState();
}

class _ExploreTabState extends ConsumerState<ExploreTab> {
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _domain;
  Taxonomy? _taxonomy;

  @override
  void initState() {
    super.initState();
    _loadTaxonomy();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadTaxonomy() async {
    try {
      final taxonomy = await ref.read(apiProvider).taxonomy();
      if (mounted) setState(() => _taxonomy = taxonomy);
    } on ApiException {
      // Filters are a convenience; search still works without them.
    }
  }

  void _onQueryChanged(String value) {
    // Waiting for a pause in typing avoids a request per keystroke.
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  @override
  Widget build(BuildContext context) {
    final domainFilters = <({String? key, String label})>[
      (key: null, label: 'All domains'),
      ...?_taxonomy?.domains.map((d) => (key: d.key, label: d.label)),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Explore'), titleSpacing: 20),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: TextField(
              controller: _controller,
              onChanged: _onQueryChanged,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search hackathons, papers, scholarships…',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _controller.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _controller.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
            ),
          ),
          if (domainFilters.length > 1)
            FilterTabs(
              options: domainFilters,
              selected: _domain,
              onSelected: (key) => setState(() => _domain = key),
            ),
          const SizedBox(height: 4),
          Expanded(
            child: PagedEventList(
              key: ValueKey('explore-$_query-${_domain ?? 'all'}'),
              loader: (page) => ref.read(apiProvider).explore(
                    query: _query.isEmpty ? null : _query,
                    domain: _domain,
                    page: page,
                  ),
              emptyIcon: Icons.search_off_rounded,
              emptyTitle: _query.isEmpty
                  ? 'Nothing here yet'
                  : 'No results for "$_query"',
              emptyMessage: _query.isEmpty
                  ? 'The collector gathers new items around the clock. Pull down to refresh.'
                  : 'Try a different word, or clear the domain filter.',
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Saved
// ---------------------------------------------------------------------------

class SavedTab extends ConsumerWidget {
  const SavedTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Saved'), titleSpacing: 20),
      body: PagedEventList(
        loader: (page) => ref.read(apiProvider).bookmarks(page: page),
        removeOnUnbookmark: true,
        refreshOn: savedRefreshProvider,
        emptyIcon: Icons.bookmark_border_rounded,
        emptyTitle: 'Nothing saved yet',
        emptyMessage:
            'Tap the bookmark icon on any update to keep it here for later.',
      ),
    );
  }
}
