import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// What the domain screen needs to know. Passed as the route's `extra`.
class InterestsArgs {
  const InterestsArgs({
    required this.taxonomy,
    required this.initialDomains,
    required this.initialCategories,
    required this.actionLabel,
    this.title = 'Your interests',
    this.subtitle =
        'Pick what you study. Your feed puts matching opportunities first. You can change this any time.',
    this.domainLimit,
    this.canUpgrade = false,
    this.step,
    this.totalSteps,
  });

  final Taxonomy taxonomy;
  final List<String> initialDomains;
  final List<String> initialCategories;
  final String actionLabel;
  final String title;
  final String subtitle;

  /// How many domains may be followed. Null means no limit (Premium).
  final int? domainLimit;

  /// Signed-in students can be sent to the Premium screen; someone still
  /// signing up cannot.
  final bool canUpgrade;

  /// When this page is one step of registration ("Step 3 of 3").
  final int? step;
  final int? totalSteps;
}

typedef InterestsResult = ({List<String> domains, List<String> categories});

/// How the domains are grouped on screen. Keys are the collector's
/// (backend/app/processing/taxonomy.py); any key not listed lands in "More".
const _groups = <(String, List<String>)>[
  ('Computing and data', ['ai', 'data_science', 'cse', 'web', 'mobile', 'cybersecurity', 'cloud', 'blockchain']),
  ('Engineering', ['ece', 'eee', 'robotics', 'mechanical', 'civil', 'aerospace']),
  ('Science and health', ['biotech', 'medical']),
  ('Business, design and law', ['management', 'commerce', 'design', 'law']),
  ('For everyone', ['general']),
];

/// Pick study domains (a grid) and the kinds of opportunity to see (chips).
///
/// Used during sign-up and later from the profile. Pops with an
/// [InterestsResult], or null if the student backs out.
class InterestsScreen extends StatefulWidget {
  const InterestsScreen({super.key, required this.args});

  final InterestsArgs args;

  @override
  State<InterestsScreen> createState() => _InterestsScreenState();
}

class _InterestsScreenState extends State<InterestsScreen> {
  late final Set<String> _domains = widget.args.initialDomains.toSet();
  late final Set<String> _categories = widget.args.initialCategories.toSet();

  bool get _valid => _domains.isNotEmpty;
  int? get _limit => widget.args.domainLimit;
  bool get _atLimit => _limit != null && _domains.length >= _limit!;

  void _toggleDomain(String key) {
    if (_domains.contains(key)) {
      setState(() => _domains.remove(key));
      return;
    }
    if (_atLimit) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('Free accounts can follow up to $_limit study domains. '
              'Remove one to pick another.'),
          action: widget.args.canUpgrade
              ? SnackBarAction(label: 'Upgrade', onPressed: () => context.push('/premium'))
              : null,
        ));
      return;
    }
    setState(() => _domains.add(key));
  }

  /// The taxonomy's domains in display groups, keeping the server's labels.
  List<(String, List<TaxonomyEntry>)> _grouped() {
    final byKey = {for (final d in widget.args.taxonomy.domains) d.key: d};
    final placed = <String>{};
    final result = <(String, List<TaxonomyEntry>)>[];
    for (final (name, keys) in _groups) {
      final entries = [for (final k in keys) if (byKey[k] != null) byKey[k]!];
      placed.addAll(entries.map((e) => e.key));
      if (entries.isNotEmpty) result.add((name, entries));
    }
    final rest = widget.args.taxonomy.domains.where((d) => !placed.contains(d.key)).toList();
    if (rest.isNotEmpty) result.add(('More', rest));
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final args = widget.args;
    final limit = _limit;
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 560 ? 3 : 2;
    final textScale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final tileHeight = 62 + 38 * textScale;

    return Scaffold(
      appBar: AppBar(
        title: Text(args.title),
        titleTextStyle: AppText.title,
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(AppSpace.screen, 0, AppSpace.screen, AppSpace.md),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (args.step != null && args.totalSteps != null) ...[
                    StepHeader(step: args.step!, total: args.totalSteps!),
                    const SizedBox(height: AppSpace.lg),
                  ],
                  Text('Choose your domains', style: AppText.headline),
                  const SizedBox(height: 6),
                  Text(args.subtitle, style: AppText.bodySecondary),
                  const SizedBox(height: AppSpace.md),
                  _Counter(count: _domains.length, limit: limit),
                ],
              ),
            ),
          ),
          for (final (name, entries) in _grouped()) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppSpace.screen, AppSpace.xs, AppSpace.screen, 0),
              sliver: SliverToBoxAdapter(child: SectionLabel(name)),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppSpace.screen, 0, AppSpace.screen, AppSpace.md),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisExtent: tileHeight,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, i) {
                    final entry = entries[i];
                    final selected = _domains.contains(entry.key);
                    return DomainSelectionCard(
                      label: entry.label,
                      icon: iconForDomain(entry.key),
                      selected: selected,
                      dimmed: !selected && _atLimit,
                      onTap: () => _toggleDomain(entry.key),
                    );
                  },
                  childCount: entries.length,
                ),
              ),
            ),
          ],
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(AppSpace.screen, AppSpace.md, AppSpace.screen, AppSpace.xxl),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('What should we show you?', style: AppText.title),
                  const SizedBox(height: 4),
                  Text('Leave these empty to see every kind of opportunity.',
                      style: AppText.caption),
                  const SizedBox(height: AppSpace.sm),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in args.taxonomy.categories)
                        CategoryChip(
                          label: entry.label,
                          icon: iconForCategory(entry.key),
                          showCheck: true,
                          selected: _categories.contains(entry.key),
                          onTap: () => setState(() {
                            _categories.contains(entry.key)
                                ? _categories.remove(entry.key)
                                : _categories.add(entry.key);
                          }),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        padding: EdgeInsets.fromLTRB(
            AppSpace.screen, AppSpace.sm, AppSpace.screen, AppSpace.sm + MediaQuery.paddingOf(context).bottom),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
          boxShadow: AppShadows.nav,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSwitcher(
              duration: AppMotion.fast,
              child: Text(
                _valid
                    ? '${_domains.length} domain${_domains.length == 1 ? '' : 's'} selected'
                    : 'Choose at least one study domain.',
                key: ValueKey(_domains.length),
                style: AppText.caption,
              ),
            ),
            const SizedBox(height: AppSpace.xs),
            FilledButton(
              onPressed: _valid
                  ? () {
                      final InterestsResult result = (
                        domains: _domains.toList(),
                        categories: _categories.toList(),
                      );
                      context.pop(result);
                    }
                  : null,
              child: Text(args.actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// "2 of 3 selected" with a small progress bar, or a plain count.
class _Counter extends StatelessWidget {
  const _Counter({required this.count, required this.limit});

  final int count;
  final int? limit;

  @override
  Widget build(BuildContext context) {
    final full = limit != null && count >= limit!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: full ? AppColors.warningBg : AppColors.lightPurple,
        borderRadius: AppRadii.tile,
      ),
      child: Row(
        children: [
          Icon(full ? Icons.info_outline_rounded : Icons.auto_awesome_rounded,
              size: 18, color: full ? AppColors.warningText : AppColors.purple),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              limit == null
                  ? '$count selected · follow as many as you like'
                  : full
                      ? '$count of $limit selected · the free plan\'s limit'
                      : '$count of $limit selected',
              style: AppText.label.copyWith(color: full ? AppColors.warningText : AppColors.purple),
            ),
          ),
          if (limit != null)
            SizedBox(
              width: 56,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: (count / limit!).clamp(0, 1),
                  minHeight: 5,
                  color: full ? AppColors.warning : AppColors.purple,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
