import 'package:flutter/material.dart';

import '../core/models.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Pick study domains and the kinds of opportunity worth a notification.
///
/// Used twice: during sign-up, and later from the profile to change interests.
class InterestsScreen extends StatefulWidget {
  const InterestsScreen({
    super.key,
    required this.taxonomy,
    required this.initialDomains,
    required this.initialCategories,
    required this.actionLabel,
    this.title = 'Your interests',
    this.subtitle =
        'Pick what you study and what you want to hear about. You can change this any time.',
    this.busy = false,
  });

  final Taxonomy taxonomy;
  final List<String> initialDomains;
  final List<String> initialCategories;
  final String actionLabel;
  final String title;
  final String subtitle;
  final bool busy;

  @override
  State<InterestsScreen> createState() => _InterestsScreenState();
}

class _InterestsScreenState extends State<InterestsScreen> {
  late final Set<String> _domains = widget.initialDomains.toSet();
  late final Set<String> _categories = widget.initialCategories.toSet();

  bool get _valid => _domains.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              children: [
                Text(
                  widget.subtitle,
                  style: const TextStyle(
                      color: AppColors.textSecondary, fontSize: 14, height: 1.5),
                ),
                const SizedBox(height: 26),
                const SectionLabel('Study domains'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in widget.taxonomy.domains)
                      SelectChip(
                        label: entry.label,
                        selected: _domains.contains(entry.key),
                        onTap: () => setState(() {
                          _domains.contains(entry.key)
                              ? _domains.remove(entry.key)
                              : _domains.add(entry.key);
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 28),
                const SectionLabel('What to show me'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in widget.taxonomy.categories)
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
                  onPressed: _valid && !widget.busy
                      ? () => Navigator.of(context).pop(
                            (
                              domains: _domains.toList(),
                              categories: _categories.toList(),
                            ),
                          )
                      : null,
                  child: widget.busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.2, color: Colors.white),
                        )
                      : Text(widget.actionLabel),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
