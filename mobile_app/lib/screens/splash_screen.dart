import 'package:flutter/material.dart';

import '../core/brand.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Shown while the stored login is checked. The emblem settles in, then the
/// name and tagline; a quiet progress line appears only if the check is slow.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..forward();

  late final _logoScale = Tween(begin: 0.86, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: const Interval(0, 0.55, curve: Curves.easeOutBack)));
  late final _logoFade =
      CurvedAnimation(parent: _controller, curve: const Interval(0, 0.35, curve: Curves.easeOut));
  late final _ring =
      CurvedAnimation(parent: _controller, curve: const Interval(0.1, 0.7, curve: Curves.easeOutCubic));
  late final _name =
      CurvedAnimation(parent: _controller, curve: const Interval(0.3, 0.75, curve: Curves.easeOutCubic));
  late final _tagline =
      CurvedAnimation(parent: _controller, curve: const Interval(0.5, 1, curve: Curves.easeOut));

  bool _slow = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    if (reduceMotion) _controller.value = 1;

    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        backgroundColor: AppColors.surface,
        body: Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 176,
                    height: 176,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // A faint orbit, echoing the one in the logo.
                        AnimatedBuilder(
                          animation: _ring,
                          builder: (_, _) => Opacity(
                            opacity: _ring.value,
                            child: Transform.scale(
                              scale: 0.8 + 0.2 * _ring.value,
                              child: Container(
                                width: 176,
                                height: 176,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: RadialGradient(colors: [
                                    AppColors.lightPurple,
                                    AppColors.lightPurple.withValues(alpha: 0),
                                  ]),
                                ),
                              ),
                            ),
                          ),
                        ),
                        FadeTransition(
                          opacity: _logoFade,
                          child: ScaleTransition(
                            scale: _logoScale,
                            child: const AppLogo(size: 124, framed: false),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  FadeTransition(
                    opacity: _name,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(_name),
                      child: const BrandWordmark(fontSize: 32),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FadeTransition(
                    opacity: _tagline,
                    child: Text(
                      appTagline,
                      style: AppText.label.copyWith(
                        color: AppColors.textSecondary,
                        letterSpacing: 0.6,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 48 + MediaQuery.of(context).padding.bottom,
              child: AnimatedOpacity(
                opacity: _slow ? 1 : 0,
                duration: AppMotion.slow,
                child: Column(
                  children: [
                    const SizedBox(
                      width: 96,
                      child: LinearProgressIndicator(minHeight: 3, borderRadius: BorderRadius.all(Radius.circular(2))),
                    ),
                    const SizedBox(height: 10),
                    Text('Getting your feed ready',
                        style: AppText.caption.copyWith(color: AppColors.textMuted)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
