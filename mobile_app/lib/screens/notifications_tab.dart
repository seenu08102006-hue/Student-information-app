import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/recommendations.dart';
import '../core/repository.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'home_screen.dart' show Tabs;

/// What deserves the student's attention now, built from real data: saved
/// items closing this week, and new matches from the last three days.
typedef Inbox = ({List<Event> closing, List<Event> fresh});

final inboxProvider = FutureProvider<Inbox>((ref) async {
  final repo = ref.watch(opportunityRepositoryProvider);
  final results = await Future.wait([
    repo.saved(pageSize: 50),
    repo.recommended(pageSize: 40),
  ]);
  final now = DateTime.now();
  final closing = results[0].items.where((e) {
    final due = e.deadlineTime;
    return due != null && due.isAfter(now) && due.difference(now).inDays < 7;
  }).toList()..sort((a, b) => a.deadlineTime!.compareTo(b.deadlineTime!));
  final fresh = results[1].items.where((e) {
    final at = e.timestamp;
    return at != null &&
        !at.isAfter(now) &&
        now.difference(at).inHours < 72 &&
        !closing.any((saved) => saved.id == e.id);
  }).toList()..sort((a, b) => b.timestamp!.compareTo(a.timestamp!));
  return (closing: closing, fresh: fresh.take(12).toList());
});

class NotificationsTab extends ConsumerWidget {
  const NotificationsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inbox = ref.watch(inboxProvider);
    final user = ref.watch(sessionProvider.select((s) => s.user));
    // Saving elsewhere changes "closing soon".
    ref.listen(savedRefreshProvider, (_, _) => ref.invalidate(inboxProvider));
    ref.listen(
      sessionProvider.select((s) => s.user),
      (_, _) => ref.invalidate(inboxProvider),
    );

    Future<void> open(Event e) async {
      final updated = await context.push<Event>('/event/${e.id}', extra: e);
      if (updated != null) {
        ref
            .read(savedOverridesProvider.notifier)
            .record(updated.id, updated.bookmarked);
      }
    }

    String headline(Event e) {
      final reason = user == null ? null : reasonsFor(e, user).firstOrNull;
      if (reason != null && reason.kind != ReasonKind.fresh) return reason.text;
      return e.categoryLabel.isEmpty
          ? 'New update'
          : 'New in ${e.categoryLabel}';
    }

    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Notifications'),
          titleSpacing: AppSpace.screen,
        ),
        body: RefreshIndicator(
          color: AppColors.purple,
          onRefresh: () =>
              ref.refresh(inboxProvider.future).then((_) {}, onError: (_) {}),
          child: inbox.when(
            skipLoadingOnRefresh: true,
            loading: () => const SingleChildScrollView(
              child: LoadingSkeleton.rows(count: 4),
            ),
            error: (error, _) => ListView(
              children: [
                const SizedBox(height: 80),
                EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: 'Could not load',
                  message: error is ApiException
                      ? error.message
                      : 'Check your connection.',
                  actionLabel: 'Try again',
                  onAction: () => ref.invalidate(inboxProvider),
                ),
              ],
            ),
            data: (data) => ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(
                top: AppSpace.xs,
                bottom: AppSpace.xxl,
              ),
              children: [
                if (data.closing.isEmpty && data.fresh.isEmpty) ...[
                  const SizedBox(height: 40),
                  const EmptyState(
                    icon: Icons.notifications_none_rounded,
                    title: 'You are all caught up',
                    message: 'New matches and deadlines for your saved items will show up here.',
                  ),
                ],
                if (data.closing.isNotEmpty) ...[
                  const SectionHeader(
                    title: 'Closing soon',
                    subtitle: 'From your saved list, this week',
                  ),
                  for (final e in data.closing)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.screen,
                        0,
                        AppSpace.screen,
                        10,
                      ),
                      child: DeadlineRow(event: e, onTap: () => open(e)),
                    ),
                  const SizedBox(height: AppSpace.md),
                ],
                if (data.fresh.isNotEmpty) ...[
                  const SectionHeader(
                    title: 'New for you',
                    subtitle: 'Matches from the last three days',
                  ),
                  for (final e in data.fresh)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.screen,
                        0,
                        AppSpace.screen,
                        10,
                      ),
                      child: NotificationTile(
                        event: e,
                        headline: headline(e),
                        onTap: () => open(e),
                      ),
                    ),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.screen,
                    AppSpace.lg,
                    AppSpace.screen,
                    0,
                  ),
                  child: EmptyState(
                    compact: true,
                    icon: Icons.tune_rounded,
                    title: 'Alerts on your phone',
                    message:
                        'StudentSphere checks for new matches periodically (typically every 15 minutes) '
                        'when Android permits. Turn alerts on or off in Profile.',
                    actionLabel: 'Notification settings',
                    onAction: () =>
                        StatefulNavigationShell.maybeOf(context)
                            ?.goBranch(Tabs.profile),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
