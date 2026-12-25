import 'package:flutter/material.dart';
import '../features/ai_assistant/assistant_entry.dart';
import '../features/ai_assistant/assistant_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/actions.dart';
import '../core/brand.dart';
import '../core/details.dart';
import '../core/live_feed.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../ui/theme.dart';
import '../features/subscriptions/pro_tools.dart';
import '../ui/widgets.dart';

/// One announcement in full. Opened with an [Event] already in hand (from a
/// list), or with only an id (from a notification), in which case it loads.
class EventDetailScreen extends ConsumerStatefulWidget {
  const EventDetailScreen({super.key, required this.eventId, this.initial});

  final int eventId;
  final Event? initial;

  @override
  ConsumerState<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends ConsumerState<EventDetailScreen> {
  Event? _event;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _event = widget.initial;
    if (_event == null) {
      _load();
    }
    // Fire and forget: a failed read-marker is not worth interrupting anyone.
    ref.read(apiProvider).markSeen(widget.eventId).catchError((_) {});
  }

  Future<void> _load() async {
    try {
      final event = await ref.read(apiProvider).event(widget.eventId);
      if (mounted) setState(() => _event = event);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _toggleBookmark() async {
    final event = _event;
    if (event == null || _saving) return;
    setState(() => _saving = true);
    final api = ref.read(apiProvider);
    try {
      if (event.bookmarked) {
        await api.removeBookmark(event.id);
      } else {
        await api.addBookmark(event.id);
      }
      if (!mounted) return;
      setState(() => _event = event.copyWith(bookmarked: !event.bookmarked));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Uri? _sourceUri(Event event) {
    final uri = Uri.tryParse(event.url);
    return uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  Uri? _applyUri(Event event) {
    if (event.applicationUrl.isEmpty) return null;
    final uri = Uri.tryParse(event.applicationUrl);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty
        ? uri
        : null;
  }

  Future<void> _openUri(Uri uri) async {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open that link.')),
      );
    }
  }

  Future<void> _share(Event event) async {
    final uri = _sourceUri(event);
    if (uri == null) return;
    final text = '${event.title}\n$uri';
    try {
      await const MethodChannel('studentsphere/share')
          .invokeMethod<void>('share', text);
    } on PlatformException {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Link copied')));
      }
    } on MissingPluginException {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Link copied')));
      }
    }
  }

  Future<void> _more(Event event, String choice) async {
    final messenger = ScaffoldMessenger.of(context);
    if (choice == 'copy') {
      final uri = _sourceUri(event);
      if (uri == null) return;
      await Clipboard.setData(ClipboardData(text: uri.toString()));
      messenger.showSnackBar(const SnackBar(content: Text('Official link copied')));
      return;
    }
    try {
      await ref.read(apiProvider).reportEvent(event.id, choice);
      messenger.showSnackBar(const SnackBar(
        content: Text('Thanks. The report was sent for review.'),
      ));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _open(Event event) async {
    final uri = _sourceUri(event);
    if (uri == null) return;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open that link.')),
      );
    }
  }

  String _formatDate(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final local = parsed.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} ${local.year}, $hh:$mm';
  }

  /// Hand the (possibly re-bookmarked) event back to the list that opened
  /// this screen, however the student leaves: app-bar arrow or system back.
  void _leave() => context.pop(_event);

  @override
  Widget build(BuildContext context) {
    ref.listen<LiveFeed>(liveFeedProvider, (_, next) {
      if (next.updatedIds.contains(widget.eventId) && mounted) _load();
    });
    return _build(context);
  }

  Widget _build(BuildContext context) {
    final event = _event;
    return PopScope<Event>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _leave),
          title: Text(event?.categoryLabel ?? 'Details'),
          actions: [
            if (event?.bookmarked == true&&(event?.deadline!=null||event?.startsAt!=null))
              IconButton(onPressed:()=>exportOpportunityCalendar(context,ref,event!),tooltip:'Add to calendar · Pro',icon:const Icon(Icons.event_available_outlined)),
            if (event?.bookmarked == true)
              IconButton(onPressed:()=>openOpportunityTracking(context,ref,event!), tooltip:'Track & reminders · Pro',icon:const Icon(Icons.assignment_outlined)),
            if (event != null)
              IconButton(
                onPressed: _toggleBookmark,
                tooltip: event.bookmarked ? 'Remove from saved' : 'Save',
                icon: Icon(
                  event.bookmarked
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  color: event.bookmarked ? AppColors.accent : null,
                ),
              ),
            if (event != null)
              IconButton(
                onPressed: _sourceUri(event) == null
                    ? null
                    : () => _share(event),
                tooltip: 'Share official link',
                icon: const Icon(Icons.share_outlined),
              ),
            if (event != null)
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (choice) => _more(event, choice),
                itemBuilder: (_) => [
                  if (_sourceUri(event) != null)
                    const PopupMenuItem(value: 'copy', child: Text('Copy official link')),
                  const PopupMenuItem(value: 'broken_link', child: Text('Report broken link')),
                  const PopupMenuItem(value: 'incorrect_info', child: Text('Report incorrect information')),
                ],
              ),
            const SizedBox(width: 4),
          ],
        ),
        body: event != null
            ? _body(event)
            : _error != null
            ? StateMessage(
                icon: Icons.error_outline_rounded,
                title: 'Could not open this',
                message: _error!,
                actionLabel: 'Try again',
                onAction: () {
                  setState(() => _error = null);
                  _load();
                },
              )
            : const LoadingView(),
        bottomNavigationBar: event == null
            ? null
            : Container(
                padding: EdgeInsets.fromLTRB(
                  20,
                  14,
                  20,
                  14 + MediaQuery.of(context).padding.bottom,
                ),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: Builder(builder: (context) {
                  final action = officialAction(event);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (action.closed || event.status == 'postponed')
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            event.status == 'cancelled'
                                ? 'This was cancelled. The official page may have details.'
                                : event.status == 'postponed'
                                ? 'Postponed. Check the official page for new dates.'
                                : 'Registration closed. The official page may still have details.',
                            style: AppText.caption.copyWith(color: AppColors.textSecondary),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      action.closed
                          ? OutlinedButton.icon(
                              onPressed: _sourceUri(event) == null ? null : () => _open(event),
                              icon: const Icon(Icons.open_in_new_rounded, size: 18),
                              label: Text(action.label),
                            )
                          : _applyUri(event) != null && event.verified
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FilledButton.icon(
                                  onPressed: () => _openUri(_applyUri(event)!),
                                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                                  label: Text(action.label),
                                ),
                                if (_sourceUri(event) != null)
                                  TextButton(
                                    onPressed: () => _open(event),
                                    child: const Text('View official announcement'),
                                  ),
                              ],
                            )
                          : FilledButton.icon(
                              onPressed: _sourceUri(event) == null ? null : () => _open(event),
                              icon: const Icon(Icons.open_in_new_rounded, size: 18),
                              label: Text(
                                _sourceUri(event) == null ? 'Secure link unavailable' : action.label,
                              ),
                            ),
                    ],
                  );
                }),
              ),
      ),
    );
  }

  Widget _body(Event event) {
    final accent = AppColors.forCategory(event.category);
    final freshness = freshnessLine(event);
    final lifecycle = statusLabel(event);
    final links = extraLinks(event);
    final categoryRows = categoryFacts(event);
    // For papers the "organiser" is the author list again: show it once.
    final hasAuthors = categoryRows.any((f) => f.label == 'Authors');
    final facts = <({IconData icon, String label, String value, Color? color})>[
      for (final f in categoryRows) (icon: f.icon, label: f.label, value: f.value, color: null),
      if (lifecycle.isNotEmpty)
        (
          icon: Icons.flag_outlined,
          label: 'Status',
          value: lifecycle,
          color: null,
        ),
      if (freshness.isNotEmpty)
        (
          icon: Icons.update_rounded,
          label: 'Freshness',
          value: freshness,
          color: null,
        ),
      if (event.organizer.isNotEmpty && !hasAuthors)
        (
          icon: Icons.apartment_rounded,
          label: 'Organiser',
          value: event.organizer,
          color: null,
        ),
      if (event.eligibility.isNotEmpty)
        (
          icon: Icons.school_outlined,
          label: 'Who can join',
          value: event.eligibility,
          color: null,
        ),
      if (event.prize.isNotEmpty)
        (
          icon: Icons.emoji_events_outlined,
          label: 'Prize',
          value: event.prize,
          color: null,
        ),
      if (event.location.isNotEmpty)
        (
          icon: Icons.place_outlined,
          label: 'Location',
          value: event.location,
          color: null,
        ),
      if (event.modeLabel.isNotEmpty)
        (
          icon: Icons.sensors_rounded,
          label: 'Mode',
          value: event.modeLabel,
          color: null,
        ),
      if (_formatDate(event.startsAt).isNotEmpty)
        (
          icon: Icons.play_circle_outline_rounded,
          label: 'Starts',
          value: _formatDate(event.startsAt),
          color: null,
        ),
      if (_formatDate(event.deadline).isNotEmpty)
        (
          icon: Icons.timer_outlined,
          label: 'Deadline',
          value: '${_formatDate(event.deadline)}  ·  ${event.deadlineLabel}',
          color: event.deadlineIsUrgent ? AppColors.warning : null,
        ),
      (
        icon: Icons.rss_feed_rounded,
        label: 'Source',
        value: event.sourceLabel,
        color: null,
      ),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 110),
      children: [
        Container(
          padding: const EdgeInsets.all(AppSpace.lg),
          decoration: BoxDecoration(
            color: AppColors.tintForCategory(event.category),
            borderRadius: AppRadii.feature,
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(
                    iconForCategory(event.category),
                    size: 24,
                    color: accent,
                  ),
                  Text(
                    event.categoryLabel,
                    style: AppText.label.copyWith(color: accent),
                  ),
                  if (event.relativeTime.isNotEmpty)
                    Text(event.relativeTime, style: AppText.caption),
                ],
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(event.title, style: AppText.headline),
              ),
              if (event.organizer.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(event.organizer, style: AppText.bodySecondary),
              ],
              if (event.deadlineLabel.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  event.deadlineLabel,
                  style: AppText.label.copyWith(color: AppColors.warningText),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        _VerificationNotice(event: event),
        if (event.verified) AssistantEntry(compact: true, title: 'Ask AI', initial: AssistantContext(eventId: event.id, label: event.title, mode: event.category == 'research' ? 'research' : event.category == 'news' ? 'news' : 'opportunity')),

        if (event.summary.isNotEmpty || event.shortSummary.isNotEmpty) ...[
          const SizedBox(height: 24),
          Semantics(
            header: true,
            child: Text(
              event.category == 'research' ? 'Abstract / summary' : 'Overview',
              style: AppText.title,
            ),
          ),
          const SizedBox(height: 10),
          SelectableText(
            event.summary.isNotEmpty ? event.summary : event.shortSummary,
            style: AppText.body,
          ),
        ],
        if (event.domainLabels.isNotEmpty) ...[
          const SizedBox(height: 22),
          const SectionLabel('Topics'),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final label in event.domainLabels)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceAlt,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        const SectionLabel('Details'),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              for (var i = 0; i < facts.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 13,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        facts[i].icon,
                        size: 16,
                        color: facts[i].color ?? AppColors.textMuted,
                      ),
                      const SizedBox(width: 11),
                      SizedBox(
                        width: 82,
                        child: Text(
                          facts[i].label,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          facts[i].value,
                          style: TextStyle(
                            color: facts[i].color ?? AppColors.textPrimary,
                            fontSize: 13.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (links.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final link in links)
                OutlinedButton.icon(
                  onPressed: () => _openUri(link.uri),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(link.label),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        const Text(
          '$appName collects announcements automatically from public '
          'sources. Always confirm dates, eligibility and fees on the '
          "organiser's own page before you apply.",
          style: TextStyle(
            color: AppColors.textMuted,
            fontSize: 12,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

/// Says where the link points, in plain words. It checks provenance (is this
/// link on the website of the source that reported it), not accuracy.
class _VerificationNotice extends StatelessWidget {
  const _VerificationNotice({required this.event});

  final Event event;

  @override
  Widget build(BuildContext context) {
    final ok = event.verified;
    final color = ok ? AppColors.successText : AppColors.warningText;
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok ? Icons.verified_outlined : Icons.warning_amber_rounded,
            size: 19,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ok ? 'Link checked' : 'Link not checked',
                  style: TextStyle(
                    color: color,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (event.verificationNote.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    event.verificationNote,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                ],
                if (!ok) ...[
                  const SizedBox(height: 3),
                  const Text(
                    'Be careful with links that leave the original website.',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12.5,
                      height: 1.4,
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
