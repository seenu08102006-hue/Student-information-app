import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/coverage.dart';
import '../core/live_feed.dart';
import '../core/models.dart';
import '../features/subscriptions/pro_tools.dart';
import '../core/providers.dart';
import '../core/repository.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'paged_list.dart';

const discoveryCategories = <({String? key, String label})>[
  (key: null, label: 'All'),
  (key: 'hackathon', label: 'Hackathons'),
  (key: 'contest', label: 'Contests'),
  (key: 'quiz', label: 'Quizzes'),
  (key: 'internship', label: 'Internships'),
  (key: 'research', label: 'Research'),
  (key: 'news', label: 'Tech news'),
  (key: 'workshop', label: 'Workshops'),
  (key: 'conference', label: 'Conferences'),
  (key: 'scholarship', label: 'Scholarships'),
];

/// Search everything, narrowed by category and domain. Not personalised:
/// this is where a student looks beyond their own interests.
class ExploreTab extends ConsumerStatefulWidget {
  const ExploreTab({super.key});

  @override
  ConsumerState<ExploreTab> createState() => _ExploreTabState();
}

class _ExploreTabState extends ConsumerState<ExploreTab> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  String _query = '';
  String? _category;
  String? _domain;
  String? _mode;
  DateTimeRange? _dates;
  Taxonomy? _taxonomy;

  @override
  void initState() {
    super.initState();
    _loadTaxonomy();
    // Opened from Home with a category or the search box in mind.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _apply(ref.read(exploreRequestProvider));
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _apply(ExploreRequest? request) {
    if (request == null || !mounted) return;
    ref.read(exploreRequestProvider.notifier).clear();
    setState(() {
      _category = request.category;
      _domain = null;
      _mode = null;
      _dates = null;
      _debounce?.cancel();
      _controller.clear();
      _query = '';
    });
    if (request.focusSearch) _focus.requestFocus();
  }

  Future<void> _loadTaxonomy() async {
    try {
      final taxonomy = await ref.read(apiProvider).taxonomy();
      if (mounted) setState(() => _taxonomy = taxonomy);
    } on ApiException {
      // Domain filters are a convenience; search works without them.
    }
  }

  void _onQueryChanged(String value) {
    // Waiting for a pause in typing avoids a request per keystroke.
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  // Bumped to reload the list when the student taps "new opportunities".
  int _refreshTick = 0;

  int get _filterCount =>
      [_domain, _mode, _dates].where((v) => v != null).length;

  Future<void> _toggleWatch(String category, bool watching) async {
    final messenger = ScaffoldMessenger.of(context);
    final what = _categoryLabel.toLowerCase();
    try {
      await ref.read(apiProvider).watchCategory(category, on: !watching);
      ref.invalidate(categoryWatchesProvider);
      messenger.showSnackBar(SnackBar(
        content: Text(watching
            ? 'You will not be notified about $what'
            : 'We will notify you when new $what arrive'),
      ));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _filters() async {
    final result = await showModalBottomSheet<DiscoveryFilters>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _DiscoverySheet(
        domains: _taxonomy?.domains ?? const [],
        initial: (domain: _domain, mode: _mode, dates: _dates),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _domain = result.domain;
      _mode = result.mode;
      _dates = result.dates;
    });
  }

  void _resetFilters() => setState(() {
    _domain = null;
    _mode = null;
    _dates = null;
  });

  String get _categoryLabel => discoveryCategories
      .firstWhere(
        (c) => c.key == _category,
        orElse: () => discoveryCategories.first,
      )
      .label;

  @override
  Widget build(BuildContext context) {
    ref.listen<ExploreRequest?>(
      exploreRequestProvider,
      (_, next) => _apply(next),
    );

    final statuses = ref.watch(categoryStatusProvider).value ?? const {};
    final live = ref.watch(liveFeedProvider);
    final empty = emptyStateFor(
      label: _categoryLabel,
      status: _category == null ? null : statuses[_category],
      query: _query,
      filtered: _filterCount > 0,
    );
    // An empty category (not an empty search) can be followed: one
    // notification when its first new items arrive.
    final category = _category;
    final canWatch = category != null && _query.isEmpty && _filterCount == 0 && statuses[category] != null;
    final watching = canWatch && (ref.watch(categoryWatchesProvider).value ?? const {}).contains(category);
    final suggest = empty.noSource ? () => context.push('/suggest', extra: _category) : null;

    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screen,
                  AppSpace.md,
                  AppSpace.screen,
                  4,
                ),
                child: Semantics(
                  header: true,
                  child: Row(children:[Expanded(child:Text('Explore', style: AppText.headline)),IconButton(tooltip:'Personalized filters · Pro',onPressed:()=>openAdvancedFilters(context,ref),icon:const Icon(Icons.tune))]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screen,
                  4,
                  AppSpace.screen,
                  AppSpace.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: AppSearchField(
                        controller: _controller,
                        focusNode: _focus,
                        hint: 'Search opportunities',
                        onChanged: _onQueryChanged,
                        onSubmitted: (v) {
                          _debounce?.cancel();
                          setState(() => _query = v.trim());
                        },
                        onClear: () {
                          _debounce?.cancel();
                          setState(() => _query = '');
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Filters',
                      onPressed: _filters,
                      icon: Badge(
                        isLabelVisible: _filterCount > 0,
                        label: Text('$_filterCount'),
                        child: const Icon(Icons.tune_rounded),
                      ),
                    ),
                  ],
                ),
              ),
              FilterTabs(
                options: discoveryCategories,
                selected: _category,
                onSelected: (key) => setState(() => _category = key),
                icons: {
                  for (final c in discoveryCategories)
                    if (c.key != null) c.key: iconForCategory(c.key!),
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screen,
                  8,
                  AppSpace.screen,
                  4,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          _categoryLabel == 'All'
                              ? 'Latest opportunities'
                              : _categoryLabel,
                          style: AppText.title,
                        ),
                      ),
                    ),
                    if (_filterCount > 0)
                      TextButton(
                        onPressed: _resetFilters,
                        child: const Text('Clear filters'),
                      ),
                  ],
                ),
              ),
              if (live.hasNews)
                NewItemsBanner(
                  label: live.bannerText,
                  onTap: () {
                    ref.read(liveFeedProvider.notifier).consume();
                    ref.invalidate(categoryStatusProvider);
                    setState(() => _refreshTick++);
                  },
                ),
              Expanded(
                child: PagedEventList(
                  key: ValueKey((
                    'explore',
                    _refreshTick,
                    _query,
                    _category,
                    _domain,
                    _mode,
                    _dates?.start,
                    _dates?.end,
                  )),
                  loader: (page) => ref
                      .read(opportunityRepositoryProvider)
                      .search(
                        query: _query.isEmpty ? null : _query,
                        category: _category,
                        domain: _domain,
                        mode: _mode,
                        from: _dates?.start,
                        to: _dates == null
                            ? null
                            : DateTime(
                                _dates!.end.year,
                                _dates!.end.month,
                                _dates!.end.day + 1,
                              ),
                        page: page,
                      ),
                  emptyIcon: empty.noSource && _category != null
                      ? iconForCategory(_category!)
                      : Icons.search_off_rounded,
                  emptyTitle: empty.title,
                  emptyMessage: watching
                      ? '${empty.message} You will get a notification when new ones arrive.'
                      : empty.message,
                  emptyActionLabel: canWatch
                      ? (watching ? 'Stop notifying me' : 'Notify me when available')
                      : (empty.noSource ? 'Suggest an opportunity' : null),
                  onEmptyAction: canWatch ? () => _toggleWatch(category, watching) : suggest,
                  emptySecondaryLabel: canWatch && empty.noSource ? 'Suggest an opportunity' : null,
                  onEmptySecondary: canWatch ? suggest : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef DiscoveryFilters = ({
  String? domain,
  String? mode,
  DateTimeRange? dates,
});

class _DiscoverySheet extends StatefulWidget {
  const _DiscoverySheet({required this.domains, required this.initial});
  final List<TaxonomyEntry> domains;
  final DiscoveryFilters initial;

  @override
  State<_DiscoverySheet> createState() => _DiscoverySheetState();
}

class _DiscoverySheetState extends State<_DiscoverySheet> {
  late String? _domain = widget.initial.domain;
  late String? _mode = widget.initial.mode;
  late DateTimeRange? _dates = widget.initial.dates;

  Future<void> _chooseDates() async {
    final now = DateTime.now();
    final dates = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 1),
      initialDateRange: _dates,
      helpText: 'Published or discovered date',
    );
    if (dates != null && mounted) setState(() => _dates = dates);
  }

  @override
  Widget build(BuildContext context) {
    final format = MaterialLocalizations.of(context).formatCompactDate;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('Filter opportunities', style: AppText.headline),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _domain = null;
                    _mode = null;
                    _dates = null;
                  }),
                  child: const Text('Reset'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Academic domain', style: AppText.label),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: ValueKey(_domain),
              initialValue: _domain ?? '',
              isExpanded: true,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              items: [
                const DropdownMenuItem(value: '', child: Text('All domains')),
                for (final domain in widget.domains)
                  DropdownMenuItem(
                    value: domain.key,
                    child: Text(domain.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) =>
                  setState(() => _domain = value == '' ? null : value),
            ),
            const SizedBox(height: 20),
            Text('Participation mode', style: AppText.label),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (key, label) in <(String?, String)>[
                  (null, 'Any'),
                  ('online', 'Online'),
                  ('offline', 'Offline'),
                  ('hybrid', 'Hybrid'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _mode == key,
                    onSelected: (_) => setState(() => _mode = key),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text('Published date', style: AppText.label),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _chooseDates,
              icon: const Icon(Icons.date_range_outlined),
              label: Text(
                _dates == null
                    ? 'Choose date range'
                    : '${format(_dates!.start)} – ${format(_dates!.end)}',
              ),
            ),
            if (_dates != null)
              TextButton(
                onPressed: () => setState(() => _dates = null),
                child: const Text('Any date'),
              ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.pop(context, (
                domain: _domain,
                mode: _mode,
                dates: _dates,
              )),
              child: const Text('Apply filters'),
            ),
          ],
        ),
      ),
    );
  }
}
