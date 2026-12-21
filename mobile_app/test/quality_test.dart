import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/ui/theme.dart';
import 'package:studentpulse/ui/widgets.dart';

double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + .05) / (darker + .05);
}

void main() {
  test('small text tokens have at least 4.5:1 contrast', () {
    for (final foreground in [
      AppColors.textPrimary,
      AppColors.textSecondary,
      AppColors.textMuted,
    ]) {
      for (final background in [
        AppColors.surface,
        AppColors.bg,
        AppColors.surfaceAlt,
      ]) {
        expect(_contrast(foreground, background), greaterThanOrEqualTo(4.5));
      }
    }
    for (final category in AppColors.categoryColors.keys) {
      expect(
        _contrast(
          AppColors.forCategory(category),
          AppColors.tintForCategory(category),
        ),
        greaterThanOrEqualTo(4.5),
        reason: category,
      );
    }
    expect(
      _contrast(AppColors.purple, AppColors.lightPurple),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrast(AppColors.warningText, AppColors.warningBg),
      greaterThanOrEqualTo(4.5),
    );
  });

  testWidgets('common controls have labelled 48 dp targets', (tester) async {
    final semantics = tester.ensureSemantics();
    addTearDown(semantics.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: ListView(
            children: [
              SectionHeader(title: 'News', onAction: () {}),
              SearchLauncher(hint: 'Search opportunities', onTap: () {}),
              CategoryShortcut(
                categoryKey: 'hackathon',
                label: 'Hackathons',
                onTap: () {},
              ),
              Wrap(
                children: [
                  CategoryChip(label: 'All', selected: true, onTap: () {}),
                  CategoryChip(label: 'News', selected: false, onTap: () {}),
                ],
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: BookmarkButton(active: false, onPressed: () {}),
              ),
              EmptyState(
                icon: Icons.cloud_off,
                title: 'Offline',
                compact: true,
                actionLabel: 'Try again',
                onAction: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(CategoryChip).first).height,
      greaterThanOrEqualTo(48),
    );
    expect(
      tester.getSize(find.byType(BookmarkButton)).height,
      greaterThanOrEqualTo(48),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testWidgets('reduced motion skeleton has no repeating animation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const Scaffold(body: LoadingSkeleton.rows()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Shimmer), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
