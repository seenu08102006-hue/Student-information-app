import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/repository.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'paged_list.dart';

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
  Taxonomy? _taxonomy;

  static const _categories = <({String? key, String label})>[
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

  @override
  void initState() {
    super.initState();
    _loadTaxonomy();
    // Opened from Home with a category or the search box in mind.
    WidgetsBinding.instance.addPostFrameCallback((_) => _apply(ref.read(exploreRequestProvider)));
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
      if (request.category != null) _category = request.category;
      if (request.focusSearch) _category = null;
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

  String get _categoryLabel =>
      _categories.firstWhere((c) => c.key == _category, orElse: () => _categories.first).label;

  @override
  Widget build(BuildContext context) {
    ref.listen<ExploreRequest?>(exploreRequestProvider, (_, next) => _apply(next));

    final domainFilters = <({String? key, String label})>[
      (key: null, label: 'All domains'),
      ...?_taxonomy?.domains.map((d) => (key: d.key, label: d.label)),
    ];
    final noSource = _category == 'internship' || _category == 'quiz' || _category == 'scholarship';

    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.screen, AppSpace.md, AppSpace.screen, 4),
                child: Semantics(header: true, child: Text('Explore', style: AppText.headline)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.screen, 0, AppSpace.screen, AppSpace.sm),
                child: Text('Search every opportunity, beyond your own domains.',
                    style: AppText.bodySecondary),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.screen, 0, AppSpace.screen, AppSpace.sm),
                child: AppSearchField(
                  controller: _controller,
                  focusNode: _focus,
                  hint: 'Search hackathons, papers, news...',
                  onChanged: _onQueryChanged,
                  onSubmitted: (v) => setState(() => _query = v.trim()),
                  onClear: () => setState(() => _query = ''),
                ),
              ),
              FilterTabs(
                options: _categories,
                selected: _category,
                onSelected: (key) => setState(() => _category = key),
                icons: {for (final c in _categories) if (c.key != null) c.key: iconForCategory(c.key!)},
              ),
              if (domainFilters.length > 1)
                FilterTabs(
                  options: domainFilters,
                  selected: _domain,
                  onSelected: (key) => setState(() => _domain = key),
                ),
              const SizedBox(height: 6),
              Expanded(
                child: PagedEventList(
                  key: ValueKey('explore-$_query-${_category ?? 'all'}-${_domain ?? 'all'}'),
                  loader: (page) => ref.read(opportunityRepositoryProvider).search(
                        query: _query.isEmpty ? null : _query,
                        category: _category,
                        domain: _domain,
                        page: page,
                      ),
                  emptyIcon: noSource ? iconForCategory(_category!) : Icons.search_off_rounded,
                  emptyTitle: _query.isNotEmpty
                      ? 'No results for "$_query"'
                      : noSource
                          ? 'No ${_categoryLabel.toLowerCase()} yet'
                          : 'Nothing here yet',
                  emptyMessage: _query.isNotEmpty
                      ? 'Try a different word, or clear the filters.'
                      : noSource
                          ? 'Sources for ${_categoryLabel.toLowerCase()} are not connected yet. '
                              'They will appear here as soon as they are.'
                          : 'New items are collected every hour. Pull down to refresh.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
