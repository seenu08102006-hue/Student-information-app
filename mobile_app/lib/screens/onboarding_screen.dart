import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'onboarding_art.dart';

/// Three slides on first launch, then sign-up (or sign-in). Shown once per
/// phone; "Skip" jumps straight to the end.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _pages = PageController();
  int _index = 0;

  static const _slides = [
    (
      title: 'Discover opportunities',
      body: 'Hackathons, coding contests, research papers and tech news, '
          'collected from public sources around the clock.',
    ),
    (
      title: 'Explore your interests',
      body: 'Pick the domains you study. Your feed puts matching opportunities '
          'first, and every card tells you why it is there.',
    ),
    (
      title: 'Grow your career',
      body: 'Save what matters, get notified about new matches, and apply '
          'before the deadline.',
    ),
  ];

  bool get _last => _index == _slides.length - 1;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _finish({required bool signUp}) async {
    await ref.read(sessionProvider.notifier).markIntroSeen();
    if (mounted) context.go(signUp ? '/login?mode=signup' : '/login');
  }

  void _next() {
    if (_last) {
      _finish(signUp: true);
      return;
    }
    _pages.nextPage(duration: AppMotion.slow, curve: AppMotion.curve);
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        backgroundColor: AppColors.surface,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.screen, AppSpace.xs, AppSpace.xs, 0),
                child: Row(
                  children: [
                    const BrandMark(logoSize: 30, fontSize: 17),
                    const Spacer(),
                    AnimatedOpacity(
                      opacity: _last ? 0 : 1,
                      duration: AppMotion.normal,
                      child: TextButton(
                        onPressed: _last ? null : () => _finish(signUp: true),
                        style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
                        child: const Text('Skip'),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: PageView.builder(
                  controller: _pages,
                  itemCount: _slides.length,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (context, i) => _Slide(
                    index: i,
                    active: i == _index,
                    title: _slides[i].title,
                    body: _slides[i].body,
                  ),
                ),
              ),
              Semantics(
                label: 'Slide ${_index + 1} of ${_slides.length}',
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _slides.length; i++)
                      AnimatedContainer(
                        duration: AppMotion.normal,
                        curve: AppMotion.curve,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: i == _index ? 26 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: i == _index ? AppColors.purple : AppColors.border,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.xs),
                child: FilledButton(
                  onPressed: _next,
                  child: AnimatedSwitcher(
                    duration: AppMotion.fast,
                    child: Row(
                      key: ValueKey(_last),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_last ? 'Get started' : 'Next'),
                        const SizedBox(width: 6),
                        const Icon(Icons.arrow_forward_rounded, size: 19),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: 48,
                child: TextButton(
                  onPressed: () => _finish(signUp: false),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(
                        text: 'Already have an account? ',
                        style: AppText.label.copyWith(color: AppColors.textSecondary)),
                    const TextSpan(text: 'Sign in'),
                  ])),
                ),
              ),
              const SizedBox(height: AppSpace.xs),
            ],
          ),
        ),
      ),
    );
  }
}

class _Slide extends StatelessWidget {
  const _Slide({required this.index, required this.active, required this.title, required this.body});

  final int index;
  final bool active;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
                child: OnboardingArt(index: index, active: active),
              ),
            ),
          ),
          Semantics(
            header: true,
            child: Text(title, textAlign: TextAlign.center, style: AppText.display),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            body,
            textAlign: TextAlign.center,
            style: AppText.bodySecondary.copyWith(fontSize: 15, height: 1.55),
          ),
          const SizedBox(height: AppSpace.xl),
        ],
      ),
    );
  }
}
