import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Opportunities with a real date, soonest first, grouped by day.
///
/// Dates come only from the source's own fields or from text that explicitly
/// calls something a deadline. Nothing is guessed to make the calendar look
/// fuller, so an item with no stated date simply isn't here.
class CalendarTab extends ConsumerStatefulWidget {
  const CalendarTab({super.key});

  @override
  ConsumerState<CalendarTab> createState() => _CalendarTabState();
}

class _CalendarTabState extends ConsumerState<CalendarTab> {
  List<Event> _events = const [];
  bool _loading = true;
  String? _error;
  int _days = 30;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref.read(apiProvider).calendar(days: _days);
      if (!mounted) return;
      setState(() {
        _events = page.items;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.isAuthError) {
        ref.read(sessionProvider.notifier).signOut();
        return;
      }
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  /// The date an item is placed on: its deadline, else its start.
  DateTime _day(Event e) {
    final t = e.deadlineTime ?? DateTime.tryParse(e.startsAt ?? '')?.toLocal();
    final when = t ?? DateTime.now();
    return DateTime(when.year, when.month, when.day);
  }

  String _dayLabel(DateTime day) {
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final diff = day.difference(start).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return '${weekdays[day.weekday - 1]}, ${day.day} ${months[day.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Upcoming dates'), titleTextStyle: AppText.title),
      body: Column(
        children: [
          FilterTabs(
            options: const [
              (key: '7', label: 'Next 7 days'),
              (key: '30', label: 'Next 30 days'),
              (key: '90', label: 'Next 90 days'),
            ],
            selected: '$_days',
            onSelected: (key) {
              if (key == null) return;
              setState(() => _days = int.parse(key));
              _load();
            },
          ),
          const SizedBox(height: 6),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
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
    if (_events.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: MediaQuery.of(context).size.height * 0.15),
            const StateMessage(
              icon: Icons.event_busy_outlined,
              title: 'Nothing dated in this window',
              message:
                  'Only items with a real deadline or start date appear here. Try a longer window, or check Home.',
            ),
          ],
        ),
      );
    }

    // Group consecutive events by day (the server already sorts by date).
    final children = <Widget>[];
    DateTime? current;
    for (final event in _events) {
      final day = _day(event);
      if (current != day) {
        current = day;
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          child: Text(
            _dayLabel(day).toUpperCase(),
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
            ),
          ),
        ));
      }
      children.add(_CalendarRow(
        event: event,
        onTap: () async {
          final updated =
              await context.push<Event>('/event/${event.id}', extra: event);
          if (updated != null && mounted) {
            setState(() {
              _events = [
                for (final e in _events) e.id == updated.id ? updated : e,
              ];
            });
          }
        },
      ));
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.accent,
      backgroundColor: AppColors.surface,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 28),
        children: children,
      ),
    );
  }
}

class _CalendarRow extends StatelessWidget {
  const _CalendarRow({required this.event, required this.onTap});

  final Event event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.forCategory(event.category);
    final isDeadline = event.deadline != null;
    final tag = isDeadline ? event.deadlineLabel : 'Starts';
    final urgent = isDeadline && event.deadlineIsUrgent;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(iconForCategory(event.category),
                      size: 18, color: accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        event.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${event.categoryLabel}  ·  $tag',
                        style: TextStyle(
                          color: urgent ? AppColors.warning : AppColors.textMuted,
                          fontSize: 12,
                          fontWeight: urgent ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    size: 20, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
