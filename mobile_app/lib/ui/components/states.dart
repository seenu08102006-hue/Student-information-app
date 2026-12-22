import 'package:flutter/material.dart';

import '../tokens.dart';
import '../typography.dart';

/// Empty, error and "not available yet" states. Always says what happened and,
/// when there is one, offers the next step.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message = '',
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// A quieter second choice under the main action (full size only).
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// A card-sized version for one section of a screen.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final action = actionLabel != null && onAction != null
        ? OutlinedButton(onPressed: onAction, child: Text(actionLabel!))
        : null;

    if (compact) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadii.card,
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _IconBadge(icon: icon, size: 40),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.label.copyWith(fontSize: 14)),
                  if (message.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      message,
                      style: AppText.caption.copyWith(height: 1.45),
                    ),
                  ],
                  if (action != null) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 48,
                      child: TextButton(
                        onPressed: onAction,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(48, 48),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                        child: Text(actionLabel!),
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

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _IconBadge(icon: icon, size: 72),
            const SizedBox(height: AppSpace.lg),
            Text(title, textAlign: TextAlign.center, style: AppText.title),
            if (message.isNotEmpty) ...[
              const SizedBox(height: AppSpace.xs),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppText.bodySecondary,
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: AppSpace.lg),
              action,
            ],
            if (secondaryLabel != null && onSecondary != null) ...[
              const SizedBox(height: AppSpace.xs),
              TextButton(onPressed: onSecondary, child: Text(secondaryLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// The name the older screens use.
typedef StateMessage = EmptyState;

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon, required this.size});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: AppColors.lightPurple,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: size * 0.44, color: AppColors.purple),
    );
  }
}

class LoadingView extends StatelessWidget {
  const LoadingView({super.key});

  @override
  Widget build(BuildContext context) => const Center(
    child: SizedBox(
      width: 26,
      height: 26,
      child: CircularProgressIndicator(strokeWidth: 2.4),
    ),
  );
}

/// A soft light sweeping across grey shapes while content loads.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});

  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Respect "remove animations" in Android's accessibility settings.
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = _controller.value * 2 - 0.5;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            colors: const [
              Color(0xFFEDEFF5),
              Color(0xFFF8F9FC),
              Color(0xFFEDEFF5),
            ],
            stops: [t - 0.3, t, t + 0.3].map((s) => s.clamp(0.0, 1.0)).toList(),
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}

/// One grey placeholder shape. Wrap a group of these in a [Shimmer].
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: const Color(0xFFEDEFF5),
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// Placeholders shaped like the content they stand in for.
class LoadingSkeleton extends StatelessWidget {
  const LoadingSkeleton.cards({
    super.key,
    this.count = 2,
    this.width = 288,
    this.height = 206,
  }) : horizontal = true;

  const LoadingSkeleton.rows({super.key, this.count = 3})
    : horizontal = false,
      width = double.infinity,
      height = null;

  final bool horizontal;
  final int count;
  final double width;

  /// Fixed for carousel cards; rows take the height of their content.
  final double? height;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: horizontal ? AppRadii.feature : AppRadii.card,
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!horizontal) ...[
            const SkeletonBox(width: 48, height: 48, radius: 12),
            const SizedBox(width: AppSpace.sm),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (horizontal) ...[
                  const SkeletonBox(width: 36, height: 36, radius: 10),
                  const SizedBox(height: 14),
                ],
                const SkeletonBox(width: 90, height: 10),
                const SizedBox(height: 10),
                const SkeletonBox(height: 14),
                const SizedBox(height: 8),
                const SkeletonBox(width: 150, height: 14),
                if (horizontal) ...[
                  const Spacer(),
                  const SkeletonBox(width: 120, height: 22, radius: 999),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    return Semantics(
      label: 'Loading opportunities',
      liveRegion: true,
      child: ExcludeSemantics(
        child: Shimmer(
          child: horizontal
              ? SizedBox(
                  height: height! + 16,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.screen,
                      2,
                      AppSpace.screen,
                      14,
                    ),
                    itemCount: count,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: AppSpace.sm),
                    itemBuilder: (_, _) => card,
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.screen,
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < count; i++) ...[
                        if (i > 0) const SizedBox(height: AppSpace.sm),
                        card,
                      ],
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// A small, non-blocking "5 new opportunities" pill. Tapping it shows the
/// latest results; the student's place in the list is untouched until then.
class NewItemsBanner extends StatelessWidget {
  const NewItemsBanner({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Semantics(
          liveRegion: true,
          button: true,
          label: '$label. Tap to show.',
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size(48, 40),
              tapTargetSize: MaterialTapTargetSize.padded,
              shape: const StadiumBorder(),
            ),
            onPressed: onTap,
            icon: const Icon(Icons.arrow_upward_rounded, size: 18),
            label: Text(label),
          ),
        ),
      ),
    );
  }
}
