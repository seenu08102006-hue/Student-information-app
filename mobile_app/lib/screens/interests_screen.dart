import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// What the interests screen needs to know. Passed as the route's `extra`.
class InterestsArgs {
  const InterestsArgs({
    required this.taxonomy,
    required this.initialDomains,
    required this.initialCategories,
    required this.actionLabel,
    this.title = 'Your interests',
    this.subtitle =
        'Pick what you study and what you want to hear about. You can change this any time.',
    this.domainLimit,
    this.canUpgrade = false,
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
}

typedef InterestsResult = ({List<String> domains, List<String> categories});

/// Pick study domains and the kinds of opportunity worth a notification.
///
/// Used twice: during sign-up, and later from the profile to change interests.
/// Pops with an [InterestsResult], or null if the student backs out.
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

  void _toggleDomain(String key) {
    if (_domains.contains(key)) {
      setState(() => _domains.remove(key));
      return;
    }
    final limit = _limit;
    if (limit != null && _domains.length >= limit) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(
              'Free accounts can follow up to $limit study domains.'),
          action: widget.args.canUpgrade
              ? SnackBarAction(
                  label: 'Upgrade',
                  onPressed: () => context.push('/premium'),
                )
              : null,
        ));
      return;
    }
    setState(() => _domains.add(key));
  }

  @override
  Widget build(BuildContext context) {
    final args = widget.args;
    final limit = _limit;
    return Scaffold(
      appBar: AppBar(title: Text(args.title)),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              children: [
                Text(
                  args.subtitle,
                  style: const TextStyle(
                      color: AppColors.textSecondary, fontSize: 14, height: 1.5),
                ),
                const SizedBox(height: 26),
                Row(
                  children: [
                    const Expanded(child: SectionLabel('Study domains')),
                    if (limit != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          '${_domains.length} of $limit',
                          style: TextStyle(
                            color: _domains.length >= limit
                                ? AppColors.warning
                                : AppColors.textMuted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in args.taxonomy.domains)
                      SelectChip(
                        label: entry.label,
                        selected: _domains.contains(entry.key),
                        onTap: () => _toggleDomain(entry.key),
                      ),
                  ],
                ),
                const SizedBox(height: 28),
                const SectionLabel('What to show me'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in args.taxonomy.categories)
                      SelectChip(
                        label: entry.label,
                        selected: _categories.contains(entry.key),
                        onTap: () => setState(() {
                          _categories.contains(entry.key)
                              ? _categories.remove(entry.key)
                              : _categories.add(entry.key);
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text(
                  'Leave this empty to see every kind of update.',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                ),
              ],
            ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(
                20, 14, 20, 14 + MediaQuery.of(context).padding.bottom),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!_valid)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Text(
                      'Choose at least one study domain.',
                      style:
                          TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                    ),
                  ),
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
        ],
      ),
    );
  }
}
