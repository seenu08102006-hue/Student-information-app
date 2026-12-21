import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../tokens.dart';
import '../typography.dart';
import 'badges.dart';

/// The save toggle on every card. Filled purple when saved.
class BookmarkButton extends StatelessWidget {
  const BookmarkButton({
    super.key,
    required this.active,
    required this.onPressed,
  });

  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      visualDensity: VisualDensity.standard,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      tooltip: active ? 'Remove from saved' : 'Save',
      icon: AnimatedSwitcher(
        duration: AppMotion.fast,
        transitionBuilder: (child, animation) =>
            ScaleTransition(scale: animation, child: child),
        child: Icon(
          active ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
          key: ValueKey(active),
          size: 22,
          color: active ? AppColors.purple : AppColors.textMuted,
        ),
      ),
    );
  }
}

/// White card with border and soft shadow; the shell of every card below.
class _CardShell extends StatelessWidget {
  const _CardShell({
    required this.onTap,
    required this.child,
    this.radius = AppRadii.card,
    this.padding = const EdgeInsets.all(AppSpace.md),
    this.width,
    this.height,
  });

  final VoidCallback onTap;
  final Widget child;
  final BorderRadius radius;
  final EdgeInsets padding;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: radius,
          border: Border.all(color: AppColors.border),
          boxShadow: AppShadows.card,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Full-width card for lists: feed, search results, saved.
class OpportunityCard extends StatelessWidget {
  const OpportunityCard({
    super.key,
    required this.event,
    required this.onTap,
    required this.onToggleBookmark,
    this.saved,
    this.reason,
  });

  final Event event;
  final VoidCallback onTap;
  final VoidCallback onToggleBookmark;

  /// Overrides [Event.bookmarked] when the student toggled it since loading.
  final bool? saved;

  /// Why this item is shown, when it was recommended.
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.forCategory(event.category);
    final isSaved = saved ?? event.bookmarked;
    final hasMeta =
        event.deadlineLabel.isNotEmpty ||
        event.prize.isNotEmpty ||
        event.location.isNotEmpty ||
        event.modeLabel.isNotEmpty ||
        !event.verified;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.screen,
        0,
        AppSpace.screen,
        AppSpace.sm,
      ),
      child: _CardShell(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(
          AppSpace.md,
          AppSpace.md,
          AppSpace.xs,
          AppSpace.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CategoryIconTile(category: event.category, size: 44),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        event.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        event.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.cardTitle,
                      ),
                    ],
                  ),
                ),
                BookmarkButton(active: isSaved, onPressed: onToggleBookmark),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: AppSpace.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (event.blurb.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      event.blurb,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodySecondary.copyWith(
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                    ),
                  ],
                  if (reason != null) ...[
                    const SizedBox(height: 10),
                    ReasonLine(reason!),
                  ],
                  if (hasMeta) ...[
                    const SizedBox(height: AppSpace.sm),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        DeadlineBadge(event: event, dense: true),
                        if (event.prize.isNotEmpty)
                          MetaPill(
                            icon: Icons.emoji_events_outlined,
                            label: event.prize,
                            color: AppColors.warningText,
                            background: AppColors.warningBg,
                          ),
                        if (event.location.isNotEmpty)
                          MetaPill(
                            icon: Icons.place_outlined,
                            label: event.location,
                          ),
                        if (event.modeLabel.isNotEmpty)
                          MetaPill(
                            icon: Icons.wifi_tethering_rounded,
                            label: event.modeLabel,
                          ),
                        if (!event.verified)
                          const MetaPill(
                            icon: Icons.info_outline_rounded,
                            label: 'Link not checked',
                            color: AppColors.warningText,
                            background: AppColors.warningBg,
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: AppSpace.sm),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            event.sourceLabel,
                            event.relativeTime,
                          ].where((s) => s.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                      Text(
                        'View details',
                        style: AppText.caption.copyWith(
                          color: AppColors.purple,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: AppColors.purple,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The name the list screens and tests use.
typedef EventCard = OpportunityCard;

/// Wide carousel card for "Recommended for you".
class FeatureCard extends StatelessWidget {
  const FeatureCard({
    super.key,
    required this.event,
    required this.saved,
    required this.onTap,
    required this.onToggleSave,
    this.reason,
    this.width = 288,
    this.height = 206,
  });

  final Event event;
  final bool saved;
  final VoidCallback onTap;
  final VoidCallback onToggleSave;
  final String? reason;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.forCategory(event.category);
    return _CardShell(
      onTap: onTap,
      width: width,
      height: height,
      radius: AppRadii.feature,
      padding: const EdgeInsets.fromLTRB(
        AppSpace.md,
        AppSpace.md,
        AppSpace.xs,
        AppSpace.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryIconTile(category: event.category, size: 38),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      event.categoryLabel.isEmpty
                          ? event.category
                          : event.categoryLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(
                        color: accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      event.sourceLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(
                        color: AppColors.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              BookmarkButton(active: saved, onPressed: onToggleSave),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Padding(
            padding: const EdgeInsets.only(right: AppSpace.xs),
            child: Text(
              event.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.cardTitle,
            ),
          ),
          if (event.organizer.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              event.organizer,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption,
            ),
          ],
          const Spacer(),
          if (reason != null) ...[
            Padding(
              padding: const EdgeInsets.only(right: AppSpace.xs),
              child: ReasonLine(reason!),
            ),
            const SizedBox(height: 10),
          ],
          Padding(
            padding: const EdgeInsets.only(right: AppSpace.xs),
            child: Row(
              children: [
                if (event.deadlineLabel.isNotEmpty)
                  DeadlineBadge(event: event, dense: true)
                else
                  Flexible(
                    child: Text(
                      event.relativeTime,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                if (event.modeLabel.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: MetaPill(
                      icon: Icons.wifi_tethering_rounded,
                      label: event.modeLabel,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Narrow carousel card: hackathons, internships.
class CompactOpportunityCard extends StatelessWidget {
  const CompactOpportunityCard({
    super.key,
    required this.event,
    required this.saved,
    required this.onTap,
    required this.onToggleSave,
    this.width = 232,
    this.height = 184,
  });

  final Event event;
  final bool saved;
  final VoidCallback onTap;
  final VoidCallback onToggleSave;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.forCategory(event.category);
    final byline = event.organizer.isNotEmpty
        ? event.organizer
        : event.sourceLabel;
    return _CardShell(
      onTap: onTap,
      width: width,
      height: height,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 58,
            padding: const EdgeInsets.fromLTRB(12, 0, 2, 0),
            decoration: BoxDecoration(
              color: AppColors.tintForCategory(event.category),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppRadii.lg - 1),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    iconForCategory(event.category),
                    size: 18,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    event.modeLabel.isNotEmpty
                        ? event.modeLabel
                        : event.categoryLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                BookmarkButton(active: saved, onPressed: onToggleSave),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(
                      fontSize: 14,
                      height: 1.35,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    byline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption,
                  ),
                  const Spacer(),
                  if (event.deadlineLabel.isNotEmpty)
                    DeadlineBadge(event: event, dense: true)
                  else if (event.prize.isNotEmpty)
                    MetaPill(
                      icon: Icons.emoji_events_outlined,
                      label: event.prize,
                      color: AppColors.warningText,
                      background: AppColors.warningBg,
                    )
                  else
                    Text(
                      event.relativeTime,
                      style: AppText.caption.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A news story: source and time, headline, a short description, a tile with
/// the topic's icon (the sources give no images we may reuse), Read more.
class NewsCard extends StatelessWidget {
  const NewsCard({super.key, required this.event, required this.onTap});

  final Event event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final domain = event.domains.isNotEmpty ? event.domains.first : '';
    return _CardShell(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    event.sourceLabel,
                    event.relativeTime,
                  ].where((s) => s.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption.copyWith(color: AppColors.textMuted),
                ),
                const SizedBox(height: 5),
                Text(
                  event.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(
                    fontSize: 14.5,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (event.blurb.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    event.blurb,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption,
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Read more',
                      style: AppText.caption.copyWith(
                        color: AppColors.purple,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Icon(
                      Icons.arrow_forward_rounded,
                      size: 14,
                      color: AppColors.purple,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppColors.tintForCategory('news'),
                  AppColors.lightPurple,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              domain.isEmpty ? Icons.newspaper_rounded : iconForDomain(domain),
              color: AppColors.deepBlue,
              size: 28,
            ),
          ),
        ],
      ),
    );
  }
}

/// A research paper: where it was published, title, authors, abstract.
class ResearchCard extends StatelessWidget {
  const ResearchCard({super.key, required this.event, required this.onTap});

  final Event event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CategoryIconTile(category: 'research', size: 30),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  event.sourceLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption.copyWith(
                    color: AppColors.deepBlue,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                event.relativeTime,
                style: AppText.caption.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            event.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppText.label.copyWith(
              fontSize: 14.5,
              height: 1.35,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (event.organizer.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(
                  Icons.person_outline_rounded,
                  size: 14,
                  color: AppColors.textMuted,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    event.organizer,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption,
                  ),
                ),
              ],
            ),
          ],
          if (event.blurb.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              event.blurb,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(height: 1.45),
            ),
          ],
          if (event.domainLabels.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final label in event.domainLabels.take(2))
                  MetaPill(icon: Icons.sell_outlined, label: label),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Date first: for deadlines and the calendar.
class DeadlineRow extends StatelessWidget {
  const DeadlineRow({
    super.key,
    required this.event,
    required this.onTap,
    this.reason,
  });

  final Event event;
  final VoidCallback onTap;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final date =
        event.deadlineTime ??
        (event.startsAt == null
            ? null
            : DateTime.tryParse(event.startsAt!)?.toLocal());
    final byline = [
      event.categoryLabel,
      if (event.organizer.isNotEmpty) event.organizer else event.sourceLabel,
    ].where((s) => s.isNotEmpty).join(' · ');

    return _CardShell(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          if (date != null)
            DateBlock(date: date, highlight: event.deadlineIsUrgent),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(
                    fontSize: 14,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  byline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
                if (event.deadlineLabel.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  DeadlineBadge(event: event, dense: true),
                ] else if (reason != null) ...[
                  const SizedBox(height: 6),
                  ReasonLine(reason!),
                ],
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
        ],
      ),
    );
  }
}

/// One line in the notifications list: what happened, the item, when.
class NotificationTile extends StatelessWidget {
  const NotificationTile({
    super.key,
    required this.event,
    required this.headline,
    required this.onTap,
  });

  final Event event;

  /// "New hackathon · Matches your AI interest".
  final String headline;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CategoryIconTile(category: event.category, size: 42),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption.copyWith(
                    color: AppColors.purple,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  event.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(fontSize: 14, height: 1.35),
                ),
                const SizedBox(height: 4),
                Text(
                  event.relativeTime,
                  style: AppText.caption.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
