import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/repository.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

typedef EventLoader = Future<FeedPage> Function(int page);

/// Infinite-scrolling list of events with pull to refresh.
///
/// Feed, Explore and Saved all need the same paging, bookmark toggling and
/// error handling, so it lives here once.
class PagedEventList extends ConsumerStatefulWidget {
  const PagedEventList({
    super.key,
    required this.loader,
    required this.emptyTitle,
    this.emptyMessage = '',
    this.emptyIcon = Icons.inbox_rounded,
    this.emptyActionLabel,
    this.onEmptyAction,
    this.emptySecondaryLabel,
    this.onEmptySecondary,
    this.onCountChanged,
    this.removeOnUnbookmark = false,
    this.refreshOn,
  });

  final EventLoader loader;
  final String emptyTitle;
  final String emptyMessage;
  final IconData emptyIcon;

  /// Replaces "Refresh" on the empty state (for example "Suggest an opportunity").
  final String? emptyActionLabel;
  final VoidCallback? onEmptyAction;
  final String? emptySecondaryLabel;
  final VoidCallback? onEmptySecondary;
  final ValueChanged<int>? onCountChanged;

  /// On the Saved tab, un-bookmarking should drop the row immediately.
  final bool removeOnUnbookmark;

  /// Every change of this value reloads the list from page 1. Tabs are kept
  /// alive and built once, so without this the Saved tab would keep showing
  /// whatever was saved at sign-in.
  final ProviderListenable<int>? refreshOn;

  @override
  ConsumerState<PagedEventList> createState() => PagedEventListState();
}

class PagedEventListState extends ConsumerState<PagedEventList> {
  final _scroll = ScrollController();
  final List<Event> _items = [];

  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  String? _error;
  int _generation = 0;
  bool _pageFailed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    final refreshOn = widget.refreshOn;
    if (refreshOn != null) {
      ref.listenManual<int>(refreshOn, (_, _) {
        if (mounted) _load();
      });
    }
    _load();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final nearBottom =
        _scroll.position.pixels >= _scroll.position.maxScrollExtent - 400;
    if (nearBottom &&
        _hasMore &&
        !_loadingMore &&
        !_loading &&
        !_pageFailed &&
        _error == null) {
      _loadMore();
    }
  }

  /// An expired or revoked login ends the session instead of showing an
  /// error nobody can fix.
  bool _handledAuthError(ApiException e) {
    if (!e.isAuthError) return false;
    ref.read(sessionProvider.notifier).signOut();
    return true;
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loadingMore = false;
      _pageFailed = false;
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.loader(1);
      if (!mounted || generation != _generation) return;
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
      if (!mounted || generation != _generation || _handledAuthError(e)) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _error != null) return;
    final generation = _generation;
    setState(() {
      _loadingMore = true;
      _pageFailed = false;
    });
    try {
      final page = await widget.loader(_page + 1);
      if (!mounted || generation != _generation) return;
      setState(() {
        final existing = _items.map((e) => e.id).toSet();
        _items.addAll(page.items.where((e) => existing.add(e.id)));
        _page += 1;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } on ApiException catch (e) {
      if (!mounted || generation != _generation || _handledAuthError(e)) return;
      // Keep page 1 visible and allow retry.
      setState(() {
        _loadingMore = false;
        _pageFailed = true;
      });
    }
  }

  /// Called by parent screens when a filter changes.
  Future<void> reload() => _load();

  /// Saves go through [savedOverridesProvider], so every other card for the
  /// same item (Home, Explore, Saved) flips too. Instant on screen, rolled
  /// back if the server refuses.
  Future<void> _toggleBookmark(Event event) async {
    final saved = ref.read(savedOverridesProvider.notifier);
    final wasSaved = saved.isSaved(event);
    try {
      await saved.toggle(event);
      if (wasSaved && widget.removeOnUnbookmark && mounted) {
        setState(() => _items.removeWhere((e) => e.id == event.id));
      }
    } on ApiException catch (e) {
      if (!mounted || _handledAuthError(e)) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _openDetail(Event event) async {
    final updated = await context.push<Event>(
      '/event/${event.id}',
      extra: event,
    );
    if (!mounted || updated == null) return;
    ref
        .read(savedOverridesProvider.notifier)
        .record(updated.id, updated.bookmarked);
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
    if (_loading && _items.isEmpty) {
      return const SingleChildScrollView(
        physics: NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(top: 8),
        child: LoadingSkeleton.rows(count: 5),
      );
    }

    if (_error != null && _items.isEmpty) {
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
              actionLabel: widget.emptyActionLabel ?? 'Refresh',
              onAction: widget.onEmptyAction ?? _load,
              secondaryLabel: widget.emptySecondaryLabel,
              onSecondary: widget.onEmptySecondary,
            ),
          ],
        ),
      );
    }

    final overrides = ref.watch(savedOverridesProvider);
    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.accent,
      backgroundColor: AppColors.surface,
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8, bottom: 24),
        itemCount:
            _items.length +
            (_hasMore && _error == null && !_loading ? 1 : 0) +
            (_error != null ? 1 : 0),
        itemBuilder: (context, index) {
          if (_error != null && index == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screen,
                0,
                AppSpace.screen,
                AppSpace.sm,
              ),
              child: Semantics(
                liveRegion: true,
                child: MaterialBanner(
                  content: const Text(
                    'Could not refresh. Showing previously loaded items.',
                  ),
                  actions: [
                    TextButton(onPressed: _load, child: const Text('Retry')),
                  ],
                ),
              ),
            );
          }
          final itemIndex = index - (_error != null ? 1 : 0);
          if (itemIndex >= _items.length) {
            if (!_loadingMore) {
              return Center(
                child: TextButton(
                  onPressed: _loadMore,
                  child: Text(_pageFailed ? 'Retry loading more' : 'Load more'),
                ),
              );
            }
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
          final event = _items[itemIndex];
          if (event.category == 'news' || event.category == 'research') {
            final saved = overrides[event.id] ?? event.bookmarked;
            return Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screen,
                4,
                AppSpace.screen,
                8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (event.category == 'news')
                    NewsCard(event: event, onTap: () => _openDetail(event))
                  else
                    ResearchCard(event: event, onTap: () => _openDetail(event)),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => _toggleBookmark(event),
                      icon: Icon(
                        saved ? Icons.bookmark : Icons.bookmark_border,
                      ),
                      label: Text(saved ? 'Saved' : 'Save'),
                    ),
                  ),
                ],
              ),
            );
          }
          return EventCard(
            event: event,
            saved: overrides[event.id] ?? event.bookmarked,
            onTap: () => _openDetail(event),
            onToggleBookmark: () => _toggleBookmark(event),
          );
        },
      ),
    );
  }
}
