import 'package:flutter/material.dart';

import '../tokens.dart';
import '../typography.dart';

/// A filter or choice chip: white with a hairline when off, light purple with
/// a purple outline (and an optional check) when on.
class CategoryChip extends StatelessWidget {
  const CategoryChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.showCheck = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final bool showCheck;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.purple : AppColors.textSecondary;
    return Semantics(
      selected: selected,
      button: true,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.curve,
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        decoration: BoxDecoration(
          color: selected ? AppColors.lightPurple : AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(
            color: selected ? AppColors.purple : AppColors.border,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              // The horizontal tab rail gives each chip a 48 dp target.
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (showCheck && selected) ...[
                    const Icon(
                      Icons.check_rounded,
                      size: 16,
                      color: AppColors.purple,
                    ),
                    const SizedBox(width: 5),
                  ] else if (icon != null) ...[
                    Icon(icon, size: 16, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Text(label, style: AppText.label.copyWith(color: fg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The older name, kept for screens that still use it.
class SelectChip extends StatelessWidget {
  const SelectChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CategoryChip(
    label: label,
    selected: selected,
    onTap: onTap,
    showCheck: true,
  );
}

/// A horizontal, scrollable row of single-choice chips.
class FilterTabs extends StatelessWidget {
  const FilterTabs({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.icons = const {},
  });

  final List<({String? key, String label})> options;
  final String? selected;
  final ValueChanged<String?> onSelected;

  /// Optional icon per option key.
  final Map<String?, IconData> icons;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.screen,
          vertical: 4,
        ),
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpace.xs),
        itemBuilder: (context, index) {
          final option = options[index];
          return CategoryChip(
            label: option.label,
            icon: icons[option.key],
            selected: option.key == selected,
            onTap: () => onSelected(option.key),
          );
        },
      ),
    );
  }
}

/// An icon tile with a label under it: the category shortcuts on Home.
class CategoryShortcut extends StatelessWidget {
  const CategoryShortcut({
    super.key,
    required this.categoryKey,
    required this.label,
    required this.onTap,
  });

  final String categoryKey;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.forCategory(categoryKey);
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.tile,
        child: SizedBox(
          width: 80,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: AppColors.tintForCategory(categoryKey),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Icon(
                    iconForCategory(categoryKey),
                    color: color,
                    size: 26,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: AppText.caption.copyWith(
                    color: AppColors.textPrimary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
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
