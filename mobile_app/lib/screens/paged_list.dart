import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'event_detail.dart';

typedef EventLoader = Future<FeedPage> Function(int page);

/// Infinite-scrolling list of events with pull to refresh.
///
/// Feed, Explore and Saved all need the same paging, bookmark toggling and
/// error handling, so it lives here once.
class PagedEventList extends StatefulWidget {
  const PagedEventList({
    super.key,
    required this.state,
    required this.loader,
    required this.emptyTitle,
    this.emptyMessage = '',
    this.emptyIcon = Icons.inbox_rounded,
    this.onCountChanged,
    this.removeOnUnbookmark = false,
    this.refreshSignal,
  });

  final AppState state;
  final EventLoader loader;
  final String emptyTitle;
  final String emptyMessage;
  final IconData emptyIcon;
  final ValueChanged<int>? onCountChanged;

  /// On the Saved tab, un-bookmarking should drop the row immediately.
  final bool removeOnUnbookmark;

  /// Each change reloads the list from page 1. Tabs live in an IndexedStack
  /// and are built once, so without this the Saved tab would keep showing
  /// whatever was saved at sign-in.
  final Listenable? refreshSignal;

  @override
  State<PagedEventList> createState() => PagedEventListState();
}

class PagedEventListState extends State<PagedEventList> {
  final _scroll = ScrollController();
  final List<Event> _items = [];

  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    widget.refreshSignal?.addListener(_onRefreshSignal);
    _load();
  }

  void _onRefreshSignal() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRefreshSignal);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final nearBottom =
        _scroll.position.pixels >= _scroll.position.maxScrollExtent - 400;
    if (nearBottom && _hasMore && !_loadingMore && !_loading) {
      _loadMore();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.loader(1);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _page = 1;
        _hasMore = page.hasMore;
        _loading = false;
      });
      widget.onCountChanged?.call(page.total);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    setState(() => _loadingMore = true);
    try {
      final page = await widget.loader(_page + 1);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _page += 1;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } on ApiException {
      if (!mounted) return;
      // A failed page-2 should not wipe page 1. Stop paging quietly.
      setState(() {
        _loadingMore = false;
        _hasMore = false;
      });
    }
  }

  /// Called by parent screens when a filter changes.
  Future<void> reload() => _load();

  Future<void> _toggleBookmark(Event event) async {
    final index = _items.indexWhere((e) => e.id == event.id);
    if (index < 0) return;
    final wasSaved = event.bookmarked;

    // Optimistic: the tap should feel instant, and we roll back on failure.
    setState(() => _items[index] = event.copyWith(bookmarked: !wasSaved));

    try {
      if (wasSaved) {
        await widget.state.api.removeBookmark(event.id);
        if (widget.removeOnUnbookmark && mounted) {
          setState(() => _items.removeWhere((e) => e.id == event.id));
        }
      } else {
        await widget.state.api.addBookmark(event.id);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      final current = _items.indexWhere((el) => el.id == event.id);
      if (current >= 0) {
        setState(() => _items[current] = event.copyWith(bookmarked: wasSaved));
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _openDetail(Event event) async {
    final updated = await Navigator.of(context).push<Event>(
      MaterialPageRoute(
        builder: (_) => EventDetailScreen(state: widget.state, event: event),
      ),
    );
    if (!mounted || updated == null) return;
    // The detail screen may have saved or unsaved it. Mirror that on the card.
    final index = _items.indexWhere((e) => e.id == updated.id);
    if (index < 0) return;
    setState(() {
      if (widget.removeOnUnbookmark && !updated.bookmarked) {
        _items.removeAt(index);
      } else {
        _items[index] = updated;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingView();

    if (_error != null) {
      return StateMessage(
        icon: Icons.cloud_off_rounded,
        title: 'Could not load',
        message: _error!,
        actionLabel: 'Try again',
        onAction: _load,
      );
    }

    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        color: AppColors.accent,
        backgroundColor: AppColors.surface,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: MediaQuery.of(context).size.height * 0.18),
            StateMessage(
              icon: widget.emptyIcon,
              title: widget.emptyTitle,
              message: widget.emptyMessage,
              actionLabel: 'Refresh',
              onAction: _load,
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.accent,
      backgroundColor: AppColors.surface,
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8, bottom: 24),
        itemCount: _items.length + (_hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _items.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 26),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
              ),
            );
          }
          final event = _items[index];
          return EventCard(
            event: event,
            onTap: () => _openDetail(event),
            onToggleBookmark: () => _toggleBookmark(event),
          );
        },
      ),
    );
  }
}
