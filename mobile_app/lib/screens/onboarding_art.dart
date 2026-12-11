import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ui/theme.dart';

/// The three onboarding illustrations, drawn in code in the logo's language:
/// a soft glow, a dashed orbit, and icon bubbles on it. Each plays a short
/// staggered entrance when its slide becomes the current one.
class OnboardingArt extends StatefulWidget {
  const OnboardingArt({super.key, required this.index, required this.active});

  final int index;
  final bool active;

  @override
  State<OnboardingArt> createState() => _OnboardingArtState();
}

class _OnboardingArtState extends State<OnboardingArt> with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    if (widget.active) _controller.forward();
  }

  @override
  void didUpdateWidget(OnboardingArt old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) _controller.value = 1;
    final children = switch (widget.index) {
      0 => _discover(),
      1 => _interests(),
      _ => _grow(),
    };
    return AspectRatio(
      aspectRatio: 1,
      child: FittedBox(
        child: SizedBox(
          width: 320,
          height: 320,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              const Positioned.fill(child: CustomPaint(painter: _OrbitPainter())),
              ...children,
            ],
          ),
        ),
      ),
    );
  }

  /// Places [child] centred on ([x], [y]) and pops it in after [delay] (0-1).
  Widget _at(double x, double y, double delay, Widget child) {
    final curve = CurvedAnimation(
      parent: _controller,
      curve: Interval(delay, math.min(delay + 0.45, 1), curve: Curves.easeOutBack),
    );
    return Positioned(
      left: x,
      top: y,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: AnimatedBuilder(
          animation: curve,
          child: child,
          builder: (_, child) => Opacity(
            opacity: curve.value.clamp(0.0, 1.0),
            child: Transform.scale(scale: 0.6 + 0.4 * curve.value, child: child),
          ),
        ),
      ),
    );
  }

  // Slide 1: opportunities gathered from everywhere into one place.
  List<Widget> _discover() => [
        _at(160, 166, 0.05, Transform.rotate(angle: -0.09, child: const _MiniCard(category: 'research'))),
        _at(166, 150, 0.15, Transform.rotate(angle: 0.05, child: const _MiniCard(category: 'hackathon', badge: true))),
        _at(58, 92, 0.3, const _Bubble(category: 'hackathon')),
        _at(266, 96, 0.38, const _Bubble(category: 'contest')),
        _at(56, 236, 0.46, const _Bubble(category: 'news')),
        _at(262, 240, 0.54, const _Bubble(category: 'research')),
        _at(238, 42, 0.62, const _Sparkle(size: 30)),
        _at(92, 292, 0.7, const _Sparkle(size: 18)),
      ];

  // Slide 2: the student's domains around them.
  List<Widget> _interests() => [
        _at(160, 160, 0.05, const _Hub(icon: Icons.person_rounded)),
        _at(160, 46, 0.22, const _DomainPill(label: 'AI & ML', icon: Icons.psychology_rounded, selected: true)),
        _at(268, 116, 0.3, const _DomainPill(label: 'Web', icon: Icons.language_rounded)),
        _at(260, 222, 0.38, const _DomainPill(label: 'Data science', icon: Icons.insights_rounded, selected: true)),
        _at(160, 286, 0.46, const _DomainPill(label: 'Robotics', icon: Icons.precision_manufacturing_rounded)),
        _at(58, 222, 0.54, const _DomainPill(label: 'Design', icon: Icons.palette_rounded)),
        _at(60, 112, 0.62, const _DomainPill(label: 'Cloud', icon: Icons.cloud_rounded, selected: true)),
      ];

  // Slide 3: steady growth, a win, and a nudge before the deadline.
  List<Widget> _grow() => [
        _at(160, 182, 0.05, const _Bars()),
        _at(210, 64, 0.45, const _TrophyBadge()),
        _at(72, 84, 0.55, const _Nudge()),
        _at(270, 252, 0.65, const _Bubble(category: 'internship', icon: Icons.bookmark_rounded)),
        _at(56, 262, 0.72, const _Sparkle(size: 24)),
      ];
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      size.width * 0.42,
      Paint()
        ..shader = RadialGradient(colors: [
          AppColors.lightPurple,
          AppColors.lightPurple.withValues(alpha: 0.35),
          AppColors.lightPurple.withValues(alpha: 0),
        ], stops: const [0, 0.7, 1])
            .createShader(Rect.fromCircle(center: center, radius: size.width * 0.42)),
    );

    // Dashed orbit.
    final radius = size.width * 0.4;
    final dash = Paint()
      ..color = const Color(0xFFD5C7FF)
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    const dashes = 56;
    for (var i = 0; i < dashes; i++) {
      final start = i * 2 * math.pi / dashes;
      canvas.drawArc(Rect.fromCircle(center: center, radius: radius), start, math.pi / dashes, false, dash);
    }

    // The logo's swoosh: a tilted blue-to-purple ellipse, partly drawn.
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-0.32);
    final oval = Rect.fromCenter(center: Offset.zero, width: size.width * 0.86, height: size.width * 0.3);
    canvas.drawArc(
      oval,
      0.2,
      2.4,
      false,
      Paint()
        ..shader = AppColors.brandGradient.createShader(oval)
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.category, this.icon});

  final String category;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: AppShadows.raised,
        border: Border.all(color: AppColors.tintForCategory(category), width: 3),
      ),
      child: Icon(icon ?? iconForCategory(category), color: AppColors.forCategory(category), size: 26),
    );
  }
}

class _Sparkle extends StatelessWidget {
  const _Sparkle({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) =>
      Icon(Icons.auto_awesome_rounded, size: size, color: const Color(0xFFF5A524));
}

/// A tiny opportunity card made of shapes (no invented text).
class _MiniCard extends StatelessWidget {
  const _MiniCard({required this.category, this.badge = false});

  final String category;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    Widget line(double width, {Color color = const Color(0xFFE7E9F1)}) => Container(
          width: width,
          height: 8,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
        );
    return Container(
      width: 168,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: AppShadows.raised,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppColors.tintForCategory(category),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(iconForCategory(category), size: 17, color: AppColors.forCategory(category)),
              ),
              const SizedBox(width: 8),
              Expanded(child: line(60, color: AppColors.tintForCategory(category))),
            ],
          ),
          const SizedBox(height: 12),
          line(130, color: const Color(0xFFD9DCE6)),
          const SizedBox(height: 7),
          line(96),
          const SizedBox(height: 12),
          if (badge)
            Container(
              width: 74,
              height: 20,
              decoration: BoxDecoration(
                color: AppColors.lightPurple,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.schedule_rounded, size: 12, color: AppColors.purple),
            )
          else
            line(70),
        ],
      ),
    );
  }
}

class _Hub extends StatelessWidget {
  const _Hub({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 104,
      height: 104,
      padding: const EdgeInsets.all(5),
      decoration: const BoxDecoration(shape: BoxShape.circle, gradient: AppColors.brandGradient),
      child: Container(
        decoration: const BoxDecoration(color: AppColors.navy, shape: BoxShape.circle),
        child: Icon(icon, color: Colors.white, size: 46),
      ),
    );
  }
}

class _DomainPill extends StatelessWidget {
  const _DomainPill({required this.label, required this.icon, this.selected = false});

  final String label;
  final IconData icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.purple : AppColors.navy;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
      decoration: BoxDecoration(
        color: selected ? AppColors.lightPurple : Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: selected ? AppColors.purple : AppColors.border, width: 1.4),
        boxShadow: AppShadows.card,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(selected ? Icons.check_circle_rounded : icon, size: 17, color: fg),
          const SizedBox(width: 6),
          Text(label, style: AppText.label.copyWith(color: fg)),
        ],
      ),
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars();

  @override
  Widget build(BuildContext context) {
    Widget bar(double height, Gradient gradient) => Container(
          width: 46,
          height: height,
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14), bottom: Radius.circular(6)),
          ),
        );
    return SizedBox(
      width: 200,
      height: 190,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          bar(70, const LinearGradient(colors: [Color(0xFFDCD0FF), AppColors.lightPurple],
              begin: Alignment.topCenter, end: Alignment.bottomCenter)),
          bar(118, const LinearGradient(colors: [AppColors.electricBlue, AppColors.deepBlue],
              begin: Alignment.topCenter, end: Alignment.bottomCenter)),
          bar(168, const LinearGradient(colors: [AppColors.purple, AppColors.navy],
              begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        ],
      ),
    );
  }
}

class _TrophyBadge extends StatelessWidget {
  const _TrophyBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4D6),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 4),
        boxShadow: AppShadows.raised,
      ),
      child: const Icon(Icons.emoji_events_rounded, color: Color(0xFFE59A0B), size: 32),
    );
  }
}

/// A notification-shaped card: a bell and two lines.
class _Nudge extends StatelessWidget {
  const _Nudge();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 128,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppShadows.raised,
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(color: AppColors.lightPurple, shape: BoxShape.circle),
            child: const Icon(Icons.notifications_active_rounded, size: 16, color: AppColors.purple),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(height: 7, width: 60, decoration: BoxDecoration(color: const Color(0xFFD9DCE6), borderRadius: BorderRadius.circular(4))),
                const SizedBox(height: 6),
                Container(height: 7, width: 40, decoration: BoxDecoration(color: const Color(0xFFE7E9F1), borderRadius: BorderRadius.circular(4))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
