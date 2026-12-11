import 'package:flutter/material.dart';

import '../tokens.dart';
import '../typography.dart';

/// One study domain in the multi-select grid: icon, name, and a check when
/// chosen. [dimmed] shows it cannot be added (the free plan's limit).
class DomainSelectionCard extends StatelessWidget {
  const DomainSelectionCard({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.dimmed = false,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: AnimatedOpacity(
        duration: AppMotion.normal,
        opacity: dimmed ? 0.5 : 1,
        child: AnimatedContainer(
          duration: AppMotion.normal,
          curve: AppMotion.curve,
          decoration: BoxDecoration(
            color: selected ? AppColors.lightPurple : AppColors.surface,
            borderRadius: AppRadii.card,
            border: Border.all(
              color: selected ? AppColors.purple : AppColors.border,
              width: selected ? 1.6 : 1,
            ),
            boxShadow: selected ? null : AppShadows.card,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: AppRadii.card,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        AnimatedContainer(
                          duration: AppMotion.normal,
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: selected ? AppColors.purple : AppColors.surfaceAlt,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(icon,
                              size: 20, color: selected ? Colors.white : AppColors.navy),
                        ),
                        const Spacer(),
                        AnimatedSwitcher(
                          duration: AppMotion.fast,
                          transitionBuilder: (child, animation) =>
                              ScaleTransition(scale: animation, child: child),
                          child: selected
                              ? const Icon(Icons.check_circle_rounded,
                                  key: ValueKey('on'), size: 22, color: AppColors.purple)
                              : const Icon(Icons.radio_button_unchecked_rounded,
                                  key: ValueKey('off'), size: 22, color: AppColors.borderStrong),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.label.copyWith(
                        height: 1.25,
                        color: selected ? AppColors.navy : AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One entry in the bottom bar.
class NavItem {
  const NavItem({required this.icon, required this.activeIcon, required this.label});

  final IconData icon;
  final IconData activeIcon;
  final String label;
}

/// The five-tab bar: a purple pill slides behind the active icon.
class AppBottomNav extends StatelessWidget {
  const AppBottomNav({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
    this.badges = const {},
  });

  final List<NavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  /// Tab indexes that show a dot.
  final Set<int> badges;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        boxShadow: AppShadows.nav,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 68,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _NavButton(
                    item: items[i],
                    active: i == currentIndex,
                    showDot: badges.contains(i),
                    onTap: () => onTap(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.active,
    required this.showDot,
    required this.onTap,
  });

  final NavItem item;
  final bool active;
  final bool showDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.purple : AppColors.textMuted;
    return Semantics(
      button: true,
      selected: active,
      label: item.label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        highlightShape: BoxShape.rectangle,
        containedInkWell: true,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: AppMotion.normal,
              curve: AppMotion.curve,
              width: active ? 56 : 40,
              height: 30,
              decoration: BoxDecoration(
                color: active ? AppColors.lightPurple : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(active ? item.activeIcon : item.icon, size: 23, color: color),
                  if (showDot)
                    Positioned(
                      top: 3,
                      right: active ? 14 : 6,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: AppColors.danger,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  item.label,
                  maxLines: 1,
                  style: AppText.caption.copyWith(
                    fontSize: 11.5,
                    color: active ? AppColors.purple : AppColors.textSecondary,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
