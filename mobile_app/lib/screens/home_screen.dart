import 'package:flutter/material.dart';
import '../features/ai_assistant/assistant_entry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/coverage.dart';
import '../core/live_feed.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/recommendations.dart';
import '../core/repository.dart';
import '../core/update.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'update_dialog.dart';

/// Tab positions, matching the order of the router's branches.
class Tabs {
  static const home = 0;
  static const explore = 1;
  static const saved = 2;
  static const notifications = 3;
  static const profile = 4;
}

/// The signed-in frame: the five-tab bar around whichever tab is showing.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  static const _items = [
    NavItem(
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      label: 'Home',
    ),
    NavItem(
      icon: Icons.explore_outlined,
      activeIcon: Icons.explore_rounded,
      label: 'Explore',
    ),
    NavItem(
      icon: Icons.bookmark_border_rounded,
      activeIcon: Icons.bookmark_rounded,
      label: 'Saved',
    ),
    NavItem(
      icon: Icons.notifications_none_rounded,
      activeIcon: Icons.notifications_rounded,
      label: 'Notifications',
    ),
    NavItem(
      icon: Icons.person_outline_rounded,
      activeIcon: Icons.person_rounded,
      label: 'Profile',
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A tap that launched the app may already be waiting.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handlePendingOpen();
      _offerUpdate();
    });
  }

  final _updateGate = UpdatePromptGate();
  bool _notificationUpdateRequested = false;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _offerUpdate();
  }

  Future<void> _offerUpdate({bool force = false}) async {
    if (!mounted) return;
    // A notification tap can arrive while a resume-triggered fetch is already
    // running. Keep the request so the result still opens the update dialog.
    if (force) _notificationUpdateRequested = true;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (!_updateGate.begin(
      DateTime.now(),
      force: _notificationUpdateRequested,
    )) {
      return;
    }
    try {
      ref.invalidate(updateProvider);
      final update = await ref.read(updateProvider.future);
      if (!mounted ||
          update == null ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final requested = _notificationUpdateRequested;
      _notificationUpdateRequested = false;
      if (!_updateGate.shouldOffer(update.build, force: requested)) return;
      await showUpdateDialog(context, update);
    } catch (e) {
      debugPrint('Update check unavailable: $e');
    } finally {
      _updateGate.finish();
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _notificationUpdateRequested = false;
      }
    }
  }

  /// Act on a tapped notification: open that event, or a tab for a summary.
  void _handlePendingOpen() {
    if (!mounted) return;
    final payload = ref.read(sessionProvider).pendingOpen;
    if (payload == null) return;
    ref.read(sessionProvider.notifier).consumePendingOpen();

    if (payload == 'app-update') {
      _offerUpdate(force: true);
    } else if (payload == 'goals') {
      context.push('/goals');
    } else if (payload.startsWith('event:')) {
      final id = int.tryParse(payload.substring('event:'.length));
      widget.navigationShell.goBranch(Tabs.home);
      if (id != null) context.push('/event/$id');
    } else if (payload == 'saved') {
      _select(Tabs.saved);
    } else if (payload == 'tab:notifications') {
      _select(Tabs.notifications);
    } else {
      widget.navigationShell.goBranch(Tabs.home);
    }
  }

  void _select(int index) {
    // Tabs stay alive once built, so the Saved tab must be told to reload
    // each time it is opened or it would show what was saved at sign-in.
    if (index == Tabs.saved &&
        widget.navigationShell.currentIndex != Tabs.saved) {
      ref.read(savedRefreshProvider.notifier).bump();
    }
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(sessionProvider.select((s) => s.pendingOpen), (
      _,
      next,
    ) {
      if (next != null) _handlePendingOpen();
    });

    return Scaffold(
      body: widget.navigationShell,
      bottomNavigationBar: AppBottomNav(
        items: _items,
        currentIndex: widget.navigationShell.currentIndex,
        onTap: _select,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Home: the personalised dashboard
// ---------------------------------------------------------------------------

/// The category shortcuts under the search bar.
const _shortcuts = <(String, String)>[
  ('hackathon', 'Hackathons'),
  ('internship', 'Internships'),
  ('quiz', 'Quizzes'),
  ('contest', 'Contests'),
  ('news', 'Tech News'),
  ('research', 'Research'),
];

class HomeTab extends ConsumerWidget {
  const HomeTab({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(categoryStatusProvider);
    await Future.wait([
      for (final section in HomeSection.values)
        ref
            .refresh(homeSectionProvider(section).future)
            .then((_) {}, onError: (_) {}),
    ]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider.select((s) => s.user));
    final statuses = ref.watch(categoryStatusProvider).value ?? const {};
    final live = ref.watch(liveFeedProvider);
    final hackathonsEmpty = emptyStateFor(label: 'Hackathons', status: statuses['hackathon']);
    final internshipsEmpty = emptyStateFor(label: 'Internships', status: statuses['internship']);
    final shell = StatefulNavigationShell.maybeOf(context);

    void openExplore({String? category, bool focusSearch = false}) {
      ref
          .read(exploreRequestProvider.notifier)
          .open(category: category, focusSearch: focusSearch);
      shell?.goBranch(Tabs.explore);
    }

    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        body: RefreshIndicator(
          onRefresh: () => _refresh(ref),
          color: AppColors.purple,
          backgroundColor: AppColors.surface,
          edgeOffset: MediaQuery.paddingOf(context).top,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: SafeArea(
                  bottom: false,
                  child: _Header(
                    user: user,
                    onNotifications: () => shell?.goBranch(Tabs.notifications),
                    onProfile: () => shell?.goBranch(Tabs.profile),
                  ),
                ),
              ),
              if (live.hasNews)
                SliverToBoxAdapter(
                  child: NewItemsBanner(
                    label: live.bannerText,
                    onTap: () {
                      ref.read(liveFeedProvider.notifier).consume();
                      _refresh(ref);
                    },
                  ),
                ),
              const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.symmetric(horizontal: 20), child: AssistantEntry())),
              if (user != null && user.profileIncomplete)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.screen,
                      AppSpace.md,
                      AppSpace.screen,
                      0,
                    ),
                    child: _CompleteProfileCard(
                      onTap: () => context.push('/profile/edit'),
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.screen,
                    AppSpace.md,
                    AppSpace.screen,
                    0,
                  ),
                  child: SearchLauncher(
                    hint: 'Find your next opportunity...',
                    onTap: () => openExplore(focusSearch: true),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, AppSpace.md, 12, 0),
                  child: Row(
                    children: [
                      for (final (key, label) in _shortcuts)
                        CategoryShortcut(
                          categoryKey: key,
                          label: label,
                          onTap: () => openExplore(category: key),
                        ),
                    ],
                  ),
                ),
              ),
              _sectionGap,
              _HomeSectionView(
                section: HomeSection.recommended,
                title: 'Recommended for you',
                subtitle: 'Ranked by your domains',
                onSeeAll: () => context.push('/for-you'),
                layout: _Layout.feature,
                emptyTitle: 'Nothing matched yet',
                emptyMessage: 'Add a few more domains in Profile, or pull down to refresh.',
              ),
              _sectionGap,
              _HomeSectionView(
                section: HomeSection.upcoming,
                title: 'Upcoming deadlines',
                subtitle: 'Your matches first, soonest first',
                onSeeAll: () => context.push('/calendar'),
                layout: _Layout.deadlines,
                emptyTitle: 'No dates in the next weeks',
                emptyMessage: 'Deadlines appear here as sources publish them.',
              ),
              _sectionGap,
              _HomeSectionView(
                section: HomeSection.hackathons,
                title: 'Latest hackathons',
                onSeeAll: () => openExplore(category: 'hackathon'),
                layout: _Layout.compact,
                emptyTitle: hackathonsEmpty.title,
                emptyMessage: hackathonsEmpty.message,
              ),
              _sectionGap,
              _HomeSectionView(
                section: HomeSection.internships,
                title: 'Internship opportunities',
                onSeeAll: () => openExplore(category: 'internship'),
                layout: _Layout.compact,
                emptyIcon: Icons.work_outline_rounded,
                emptyTitle: internshipsEmpty.title,
                emptyMessage: internshipsEmpty.message,
              ),
              _sectionGap,
              _HomeSectionView(
                section: HomeSection.news,
                title: 'Latest technology news',
                onSeeAll: () => openExplore(category: 'news'),
                layout: _Layout.news,
                emptyTitle: 'No news right now',
                emptyMessage: 'Pull down to refresh.',
              ),
              _sectionGap,
              _HomeSectionView(
                section: HomeSection.research,
                title: 'Research and publications',
                onSeeAll: () => openExplore(category: 'research'),
                layout: _Layout.research,
                emptyTitle: 'No papers right now',
                emptyMessage: 'Pull down to refresh.',
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.xxl,
                    AppSpace.xl,
                    AppSpace.xxl,
                    AppSpace.xxl,
                  ),
                  child: Text(
                    'Collected automatically from public sources. Always confirm dates, '
                    "eligibility and fees on the organiser's page.",
                    textAlign: TextAlign.center,
                    style: AppText.caption.copyWith(
                      color: AppColors.textMuted,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _sectionGap = SliverToBoxAdapter(child: SizedBox(height: 28));

/// Shown until the student adds a degree, year or skills.
class _CompleteProfileCard extends StatelessWidget {
  const _CompleteProfileCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.lightPurple,
      borderRadius: AppRadii.card,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.card,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.school_rounded,
                  color: AppColors.purple,
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Complete your profile',
                      style: AppText.label.copyWith(
                        color: AppColors.navy,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Add your degree, year and skills. It takes a minute.',
                      style: AppText.caption.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.purple),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.user,
    required this.onNotifications,
    required this.onProfile,
  });

  final User? user;
  final VoidCallback onNotifications;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = user?.displayName.split(RegExp(r'\s+')).first ?? '';
    final recommended = ref
        .watch(homeSectionProvider(HomeSection.recommended))
        .value;
    final first = recommended?.items.firstOrNull;
    final matched =
        user != null && first != null && matchesStudent(first, user!);
    final summary = recommended == null
        ? 'Your personalised opportunity feed'
        : matched
        ? '${recommended.total} opportunit${recommended.total == 1 ? 'y matches' : 'ies match'} your interests'
        : 'Here is what is new across all domains';

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.screen,
        AppSpace.sm,
        AppSpace.md,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const BrandMark(logoSize: 32, fontSize: 18),
              const Spacer(),
              HeaderIconButton(
                icon: Icons.notifications_none_rounded,
                tooltip: 'Notifications',
                onPressed: onNotifications,
              ),
              const SizedBox(width: 10),
              Semantics(
                button: true,
                label: 'Profile',
                excludeSemantics: true,
                child: InkResponse(
                  onTap: onProfile,
                  radius: 24,
                  child: UserAvatar(initials: user?.initials ?? '?', size: 42),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.lg),
          Text(
            name.isEmpty
                ? greetingFor(DateTime.now())
                : '${greetingFor(DateTime.now())}, $name',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.headline.copyWith(fontSize: 24),
          ),
          const SizedBox(height: 4),
          AnimatedSwitcher(
            duration: AppMotion.normal,
            child: Text(
              summary,
              key: ValueKey(summary),
              style: AppText.bodySecondary,
            ),
          ),
        ],
      ),
    );
  }
}

enum _Layout { feature, compact, deadlines, news, research }

/// One dashboard block: header, then its own loading, error, empty or
/// content state.
class _HomeSectionView extends ConsumerWidget {
  const _HomeSectionView({
    required this.section,
    required this.title,
    required this.layout,
    required this.emptyTitle,
    required this.emptyMessage,
    this.subtitle,
    this.onSeeAll,
    this.emptyIcon = Icons.inbox_outlined,
  });

  final HomeSection section;
  final String title;
  final String? subtitle;
  final VoidCallback? onSeeAll;
  final _Layout layout;
  final String emptyTitle;
  final String emptyMessage;
  final IconData emptyIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = homeSectionProvider(section);
    // An expired login ends the session instead of showing an error nobody can fix.
    ref.listen(provider, (_, next) {
      final error = next.error;
      if (error is ApiException && error.isAuthError) {
        ref.read(sessionProvider.notifier).signOut();
      }
    });
    final async = ref.watch(provider);
    final user = ref.watch(sessionProvider.select((s) => s.user));
    final overrides = ref.watch(savedOverridesProvider);

    // Carousel cards have a fixed height; give them room when text is large.
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final featureHeight = textScale <= 1 ? 206.0 : 80 + 126 * textScale;
    final compactHeight = textScale <= 1 ? 184.0 : 84 + 80 * textScale;

    Widget padded(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.screen),
      child: child,
    );

    final body = async.when(
      skipLoadingOnRefresh: true,
      loading: () => switch (layout) {
        _Layout.feature => LoadingSkeleton.cards(height: featureHeight),
        _Layout.compact => LoadingSkeleton.cards(
          width: 232,
          height: compactHeight,
        ),
        _ => const LoadingSkeleton.rows(count: 2),
      },
      error: (error, _) => padded(
        EmptyState(
          compact: true,
          icon: Icons.cloud_off_rounded,
          title: 'Could not load this section',
          message: error is ApiException
              ? error.message
              : 'Check your connection.',
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(provider),
        ),
      ),
      data: (page) {
        if (page.items.isEmpty) {
          return padded(
            EmptyState(
              compact: true,
              icon: emptyIcon,
              title: emptyTitle,
              message: emptyMessage,
            ),
          );
        }
        return _content(
          context,
          ref,
          page.items,
          user,
          overrides,
          featureHeight: featureHeight,
          compactHeight: compactHeight,
        );
      },
    );

    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: title,
            subtitle: subtitle,
            onAction: (async.value?.items.isEmpty ?? true) ? null : onSeeAll,
          ),
          AnimatedSwitcher(duration: AppMotion.normal, child: body),
        ],
      ),
    );
  }

  Widget _content(
    BuildContext context,
    WidgetRef ref,
    List<Event> items,
    User? user,
    Map<int, bool> overrides, {
    required double featureHeight,
    required double compactHeight,
  }) {
    bool saved(Event e) => overrides[e.id] ?? e.bookmarked;
    String? why(Event e) => user == null ? null : reasonLine(e, user);

    Future<void> open(Event e) async {
      final updated = await context.push<Event>('/event/${e.id}', extra: e);
      if (updated != null) {
        ref
            .read(savedOverridesProvider.notifier)
            .record(updated.id, updated.bookmarked);
      }
    }

    Future<void> toggle(Event e) async {
      try {
        await ref.read(savedOverridesProvider.notifier).toggle(e);
      } on ApiException catch (error) {
        if (error.isAuthError) {
          ref.read(sessionProvider.notifier).signOut();
        } else if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.message)));
        }
      }
    }

    Widget carousel(double height, Widget Function(Event) card) => SizedBox(
      height: height + 16,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: const EdgeInsets.fromLTRB(
          AppSpace.screen,
          2,
          AppSpace.screen,
          14,
        ),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (_, i) => card(items[i]),
      ),
    );

    Widget column(Widget Function(Event) row) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.screen),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            row(items[i]),
          ],
        ],
      ),
    );

    return switch (layout) {
      _Layout.feature => carousel(
        featureHeight,
        (e) => FeatureCard(
          event: e,
          height: featureHeight,
          saved: saved(e),
          reason: why(e),
          onTap: () => open(e),
          onToggleSave: () => toggle(e),
        ),
      ),
      _Layout.compact => carousel(
        compactHeight,
        (e) => CompactOpportunityCard(
          event: e,
          height: compactHeight,
          saved: saved(e),
          onTap: () => open(e),
          onToggleSave: () => toggle(e),
        ),
      ),
      _Layout.deadlines => column(
        (e) => DeadlineRow(event: e, reason: why(e), onTap: () => open(e)),
      ),
      _Layout.news => column((e) => NewsCard(event: e, onTap: () => open(e))),
      _Layout.research => column(
        (e) => ResearchCard(event: e, onTap: () => open(e)),
      ),
    };
  }
}
