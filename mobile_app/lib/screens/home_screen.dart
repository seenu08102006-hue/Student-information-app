import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'event_detail.dart';
import 'paged_list.dart';
import 'profile_tab.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.state});

  final AppState state;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _savedTab = 2;

  int _tab = 0;
  // Bumped every time the Saved tab is opened, so it always shows what was
  // bookmarked from the other tabs in the meantime.
  final _savedRefresh = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_handlePendingOpen);
    // A tap that launched the app may already be waiting.
    WidgetsBinding.instance.addPostFrameCallback((_) => _handlePendingOpen());
  }

  @override
  void dispose() {
    widget.state.removeListener(_handlePendingOpen);
    _savedRefresh.dispose();
    super.dispose();
  }

  /// Act on a tapped notification: open that event, or the feed for a summary.
  Future<void> _handlePendingOpen() async {
    if (!mounted) return;
    final payload = widget.state.takePendingOpen();
    if (payload == null) return;

    if (_tab != 0) setState(() => _tab = 0);
    if (!payload.startsWith('event:')) return;
    final id = int.tryParse(payload.substring('event:'.length));
    if (id == null) return;

    try {
      final event = await widget.state.api.event(id);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => EventDetailScreen(state: widget.state, event: event),
      ));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _selectTab(int index) {
    if (index == _savedTab && _tab != _savedTab) _savedRefresh.value++;
    setState(() => _tab = index);
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      FeedTab(state: widget.state),
      ExploreTab(state: widget.state),
      SavedTab(state: widget.state, refreshSignal: _savedRefresh),
      ProfileTab(state: widget.state),
    ];

    return Scaffold(
      body: IndexedStack(index: _tab, children: tabs),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: BottomNavigationBar(
          currentIndex: _tab,
          onTap: _selectTab,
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

class FeedTab extends StatefulWidget {
  const FeedTab({super.key, required this.state});

  final AppState state;

  @override
  State<FeedTab> createState() => _FeedTabState();
}

class _FeedTabState extends State<FeedTab> {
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
    final user = widget.state.user;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        toolbarHeight: 66,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              user == null ? 'StudentPulse' : 'Hi, ${user.displayName}',
              style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4),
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
              state: widget.state,
              loader: (page) =>
                  widget.state.api.feed(category: _category, page: page),
              onCountChanged: (total) {
                if (mounted && _category == null) {
                  setState(() => _total = total);
                }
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

class ExploreTab extends StatefulWidget {
  const ExploreTab({super.key, required this.state});

  final AppState state;

  @override
  State<ExploreTab> createState() => _ExploreTabState();
}

class _ExploreTabState extends State<ExploreTab> {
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
      final taxonomy = await widget.state.api.taxonomy();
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
              state: widget.state,
              loader: (page) => widget.state.api.explore(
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

class SavedTab extends StatelessWidget {
  const SavedTab({super.key, required this.state, this.refreshSignal});

  final AppState state;
  final Listenable? refreshSignal;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Saved'), titleSpacing: 20),
      body: PagedEventList(
        state: state,
        loader: (page) => state.api.bookmarks(page: page),
        removeOnUnbookmark: true,
        refreshSignal: refreshSignal,
        emptyIcon: Icons.bookmark_border_rounded,
        emptyTitle: 'Nothing saved yet',
        emptyMessage:
            'Tap the bookmark icon on any update to keep it here for later.',
      ),
    );
  }
}
