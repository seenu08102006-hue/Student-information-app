import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class EventDetailScreen extends StatefulWidget {
  const EventDetailScreen({
    super.key,
    required this.state,
    required this.event,
  });

  final AppState state;
  final Event event;

  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends State<EventDetailScreen> {
  late Event _event = widget.event;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Fire and forget: a failed read-marker is not worth interrupting anyone.
    widget.state.api.markSeen(_event.id).catchError((_) {});
  }

  Future<void> _toggleBookmark() async {
    if (_saving) return;
    setState(() => _saving = true);
    final wasSaved = _event.bookmarked;
    try {
      if (wasSaved) {
        await widget.state.api.removeBookmark(_event.id);
      } else {
        await widget.state.api.addBookmark(_event.id);
      }
      if (!mounted) return;
      setState(() => _event = _event.copyWith(bookmarked: !wasSaved));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _open() async {
    final uri = Uri.tryParse(_event.url);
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
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} ${local.year}, $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.forCategory(_event.category);
    final facts = <({IconData icon, String label, String value})>[
      if (_event.organizer.isNotEmpty)
        (icon: Icons.apartment_rounded, label: 'Organiser', value: _event.organizer),
      if (_event.prize.isNotEmpty)
        (icon: Icons.emoji_events_outlined, label: 'Prize', value: _event.prize),
      if (_event.location.isNotEmpty)
        (icon: Icons.place_outlined, label: 'Location', value: _event.location),
      if (_event.modeLabel.isNotEmpty)
        (icon: Icons.sensors_rounded, label: 'Mode', value: _event.modeLabel),
      if (_formatDate(_event.startsAt).isNotEmpty)
        (icon: Icons.play_circle_outline_rounded, label: 'Starts', value: _formatDate(_event.startsAt)),
      if (_formatDate(_event.deadline).isNotEmpty)
        (icon: Icons.timer_outlined, label: 'Deadline', value: _formatDate(_event.deadline)),
      (icon: Icons.rss_feed_rounded, label: 'Source', value: _event.sourceLabel),
    ];

    // Hand the (possibly re-bookmarked) event back to the list that opened
    // this screen, however the student leaves: app-bar arrow or system back.
    return PopScope<Event>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_event);
      },
      child: _buildScaffold(accent, facts),
    );
  }

  Widget _buildScaffold(
      Color accent, List<({IconData icon, String label, String value})> facts) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_event.categoryLabel),
        actions: [
          IconButton(
            onPressed: _toggleBookmark,
            tooltip: _event.bookmarked ? 'Remove from saved' : 'Save',
            icon: Icon(
              _event.bookmarked
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              color: _event.bookmarked ? AppColors.accent : null,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 110),
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(iconForCategory(_event.category),
                        size: 14, color: accent),
                    const SizedBox(width: 6),
                    Text(
                      _event.categoryLabel,
                      style: TextStyle(
                          color: accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(_event.relativeTime,
                  style: const TextStyle(
                      color: AppColors.textMuted, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            _event.title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 23,
              fontWeight: FontWeight.w800,
              height: 1.28,
              letterSpacing: -0.4,
            ),
          ),
          if (_event.summary.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              _event.summary,
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 15, height: 1.6),
            ),
          ],
          if (_event.domainLabels.isNotEmpty) ...[
            const SizedBox(height: 22),
            const SectionLabel('Matched to'),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final label in _event.domainLabels)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(label,
                        style: const TextStyle(
                            color: AppColors.textSecondary, fontSize: 12.5)),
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
                        horizontal: 14, vertical: 13),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(facts[i].icon,
                            size: 16, color: AppColors.textMuted),
                        const SizedBox(width: 11),
                        SizedBox(
                          width: 78,
                          child: Text(facts[i].label,
                              style: const TextStyle(
                                  color: AppColors.textMuted, fontSize: 13)),
                        ),
                        Expanded(
                          child: Text(
                            facts[i].value,
                            style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 13.5,
                                height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        padding: EdgeInsets.fromLTRB(
            20, 14, 20, 14 + MediaQuery.of(context).padding.bottom),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: FilledButton.icon(
          onPressed: _open,
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: const Text('Open original page'),
        ),
      ),
    );
  }
}
