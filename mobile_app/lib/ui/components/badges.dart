import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../tokens.dart';
import '../typography.dart';

/// "Closes in 3 days": amber when under two days, purple within a week,
/// grey after that. Nothing when the source gave no deadline.
class DeadlineBadge extends StatelessWidget {
  const DeadlineBadge({super.key, required this.event, this.dense = false});

  final Event event;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final label = event.deadlineLabel;
    if (label.isEmpty) return const SizedBox.shrink();
    final due = event.deadlineTime;
    final days = due?.difference(DateTime.now()).inDays;

    final (Color fg, Color bg) = switch (label) {
      'Closed' => (AppColors.textMuted, AppColors.surfaceAlt),
      _ when event.deadlineIsUrgent => (AppColors.warningText, AppColors.warningBg),
      _ when days != null && days < 7 => (AppColors.purple, AppColors.lightPurple),
      _ => (AppColors.textSecondary, AppColors.surfaceAlt),
    };

    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 4 : 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadii.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.schedule_rounded, size: dense ? 12 : 13, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: fg, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small grey pill with an icon: mode, location, prize, source.
class MetaPill extends StatelessWidget {
  const MetaPill({
    super.key,
    required this.icon,
    required this.label,
    this.color = AppColors.textSecondary,
    this.background = AppColors.surfaceAlt,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Month and day stacked, for date-led rows: "DEC / 14".
class DateBlock extends StatelessWidget {
  const DateBlock({super.key, required this.date, this.highlight = false});

  final DateTime date;
  final bool highlight;

  static const _months = [
    'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
    'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
  ];

  @override
  Widget build(BuildContext context) {
    final fg = highlight ? AppColors.purple : AppColors.navy;
    return Container(
      width: 52,
      height: 56,
      decoration: BoxDecoration(
        color: highlight ? AppColors.lightPurple : AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(_months[date.month - 1],
              style: AppText.overline.copyWith(color: fg, letterSpacing: 0.6)),
          Text('${date.day}',
              style: AppText.title.copyWith(color: fg, fontSize: 19, height: 1.15)),
        ],
      ),
    );
  }
}

/// Why something is on the student's screen ("Matches your AI interest").
class ReasonLine extends StatelessWidget {
  const ReasonLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.auto_awesome_rounded, size: 14, color: AppColors.purple),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.caption.copyWith(color: AppColors.purple, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// The category's icon on its tint: the visual anchor of every card.
class CategoryIconTile extends StatelessWidget {
  const CategoryIconTile({super.key, required this.category, this.size = 40});

  final String category;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.tintForCategory(category),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(iconForCategory(category),
          size: size * 0.5, color: AppColors.forCategory(category)),
    );
  }
}
