import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/repository.dart';
import '../ui/theme.dart';
import 'paged_list.dart';

/// Everything the student bookmarked, newest save first.
class SavedTab extends ConsumerWidget {
  const SavedTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        appBar: AppBar(title: const Text('Saved'), titleSpacing: AppSpace.screen),
        body: PagedEventList(
          loader: (page) => ref.read(opportunityRepositoryProvider).saved(page: page),
          removeOnUnbookmark: true,
          refreshOn: savedRefreshProvider,
          emptyIcon: Icons.bookmark_border_rounded,
          emptyTitle: 'Nothing saved yet',
          emptyMessage: 'Tap the bookmark on any opportunity to keep it here for later.',
        ),
      ),
    );
  }
}
