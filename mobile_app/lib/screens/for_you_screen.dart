import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/repository.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'paged_list.dart';

/// The whole personalised feed ("Recommended for you", See all), ranked by
/// the server, with a category filter.
class ForYouScreen extends ConsumerStatefulWidget {
  const ForYouScreen({super.key});

  @override
  ConsumerState<ForYouScreen> createState() => _ForYouScreenState();
}

class _ForYouScreenState extends ConsumerState<ForYouScreen> {
  String? _category;

  static const _filters = <({String? key, String label})>[
    (key: null, label: 'All'),
    (key: 'hackathon', label: 'Hackathons'),
    (key: 'contest', label: 'Contests'),
    (key: 'research', label: 'Research'),
    (key: 'news', label: 'Tech news'),
    (key: 'quiz', label: 'Quizzes'),
    (key: 'internship', label: 'Internships'),
    (key: 'workshop', label: 'Workshops'),
  ];

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        appBar: AppBar(title: const Text('Recommended for you'), titleTextStyle: AppText.title),
        body: Column(
          children: [
            FilterTabs(
              options: _filters,
              selected: _category,
              onSelected: (key) => setState(() => _category = key),
              icons: {for (final f in _filters) if (f.key != null) f.key: iconForCategory(f.key!)},
            ),
            const SizedBox(height: 6),
            Expanded(
              child: PagedEventList(
                key: ValueKey('for-you-${_category ?? 'all'}'),
                loader: (page) => ref
                    .read(opportunityRepositoryProvider)
                    .recommended(category: _category, page: page),
                emptyIcon: Icons.auto_awesome_outlined,
                emptyTitle: 'Nothing matched yet',
                emptyMessage: 'Pull down to refresh, try another filter, or add domains in Profile.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
