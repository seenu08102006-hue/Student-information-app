import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// What the backend says about one category's sources (sp_category_status).
class CategoryStatus {
  const CategoryStatus({
    required this.category,
    required this.sources,
    required this.healthy,
    required this.failing,
    required this.pending,
    required this.items,
    this.lastSuccessAt,
  });

  factory CategoryStatus.fromJson(Map<String, dynamic> json) {
    int n(String key) => (json[key] as num?)?.toInt() ?? 0;
    return CategoryStatus(
      category: '${json['category'] ?? ''}',
      sources: n('sources'),
      healthy: n('healthy'),
      failing: n('failing'),
      pending: n('pending'),
      items: n('items'),
      lastSuccessAt: DateTime.tryParse('${json['last_success_at'] ?? ''}')?.toLocal(),
    );
  }

  final String category;

  /// Enabled sources with permission granted.
  final int sources;
  final int healthy;
  final int failing;

  /// Candidate sources not connected yet (awaiting permission or credentials).
  final int pending;

  /// Items a student can currently see in this category.
  final int items;
  final DateTime? lastSuccessAt;
}

/// The words an empty list shows. [query] and [filtered] describe the
/// student's own search; [status] is the backend's answer, or null when the
/// backend could not say (older database, offline).
({String title, String message, bool noSource}) emptyStateFor({
  required String label,
  CategoryStatus? status,
  String query = '',
  bool filtered = false,
  DateTime? now,
}) {
  final what = label.toLowerCase();
  if (query.isNotEmpty) {
    return (
      title: 'No results for "$query"',
      message: 'Try a different word, or clear the filters.',
      noSource: false,
    );
  }
  if (filtered) {
    return (
      title: 'Nothing matches these filters',
      message: 'Change or clear your filters, or pull down to refresh.',
      noSource: false,
    );
  }
  if (status == null) {
    return (title: 'Nothing here yet', message: 'Pull down to refresh.', noSource: false);
  }
  final checked = status.lastSuccessAt == null
      ? ''
      : ' Last checked ${_ago(status.lastSuccessAt!, now ?? DateTime.now())}.';
  if (status.sources == 0) {
    return (
      title: 'No source connected for $what yet',
      message: status.pending > 0
          ? 'StudentSphere only lists $what from sources that allow it. '
                'Some are awaiting permission; none is connected yet.'
          : 'StudentSphere only lists $what from sources that allow it. '
                'None is connected yet.',
      noSource: true,
    );
  }
  if (status.failing >= status.sources) {
    return (
      title: 'Sources are temporarily unavailable',
      message: 'The $what sources are not responding right now.$checked',
      noSource: false,
    );
  }
  if (status.items == 0) {
    return (
      title: 'No open $what right now',
      message: 'Connected sources have nothing current.$checked',
      noSource: false,
    );
  }
  return (
    title: 'Nothing here yet',
    message: 'Pull down to refresh.$checked',
    noSource: false,
  );
}

String _ago(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// Coverage for every category, keyed by category id. Null values mean the
/// backend could not say; screens then fall back to neutral wording.
final categoryStatusProvider = FutureProvider<Map<String, CategoryStatus>>((ref) async {
  ref.watch(sessionProvider.select((s) => s.user?.id));
  try {
    final rows = await ref.read(apiProvider).categoryStatus();
    return {for (final row in rows) row.category: row};
  } catch (_) {
    return const {};
  }
});

/// Categories the student asked to hear about when items arrive. Empty when
/// signed out or when the backend cannot say.
final categoryWatchesProvider = FutureProvider<Set<String>>((ref) async {
  try {
    return await ref.read(apiProvider).myCategoryWatches();
  } catch (_) {
    return const <String>{};
  }
});
