import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/repository.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'explore_tab.dart' show discoveryCategories;
import 'paged_list.dart';

/// Everything the student bookmarked, newest save first.
class SavedTab extends ConsumerStatefulWidget {
  const SavedTab({super.key});

  @override
  ConsumerState<SavedTab> createState() => _SavedTabState();
}

class _SavedTabState extends ConsumerState<SavedTab> {
  String? _category;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Saved'),
          titleSpacing: AppSpace.screen,
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.screen,
                0,
                AppSpace.screen,
                AppSpace.sm,
              ),
              child: Text(
                'Your personal opportunity library',
                style: AppText.bodySecondary,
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
            Expanded(
              child: PagedEventList(
                key: ValueKey(_category),
                loader: (page) => ref
                    .read(opportunityRepositoryProvider)
                    .saved(category: _category, page: page),
                removeOnUnbookmark: true,
                refreshOn: savedRefreshProvider,
                emptyIcon: Icons.bookmark_border_rounded,
                emptyTitle: _category == null
                    ? 'Nothing saved yet'
                    : 'Nothing saved in this category',
                emptyMessage:
                    'Tap the bookmark on an opportunity to keep it here.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
