import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// True only when the server says this account is an administrator.
final isAdminProvider = FutureProvider<bool>((ref) async {
  final user = ref.watch(sessionProvider.select((s) => s.user?.id));
  if (user == null) return false;
  try {
    return await ref.read(apiProvider).isAdmin();
  } catch (_) {
    return false;
  }
});

/// Source health, alerts, reported links and the review queue. Every call is
/// checked on the server; this screen only shows what an admin may see.
class AdminScreen extends ConsumerStatefulWidget {
  const AdminScreen({super.key});

  @override
  ConsumerState<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends ConsumerState<AdminScreen> {
  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _reports = const [];
  Map<String, dynamic> _queue = const {};
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = ref.read(apiProvider);
    try {
      final results = await Future.wait([api.adminOverview(), api.adminReports(), api.adminQueue()]);
      _overview = results[0] as Map<String, dynamic>;
      _reports = results[1] as List<Map<String, dynamic>>;
      _queue = results[2] as Map<String, dynamic>;
      _error = null;
    } on ApiException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _act(Future<void> Function() action, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      messenger.showSnackBar(SnackBar(content: Text(done)));
      await _load();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  List<Map<String, dynamic>> _rows(Object? v) =>
      [for (final r in (v as List? ?? const [])) Map<String, dynamic>.from(r as Map)];

  Widget _stat(String label, Object? value) => SizedBox(
        width: 150,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${value ?? '-'}', style: AppText.title),
              Text(label, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
            ]),
          ),
        ),
      );

  Widget _overviewTab() {
    final o = _overview ?? const {};
    final sources = Map<String, dynamic>.from(o['sources'] as Map? ?? const {});
    final items = Map<String, dynamic>.from(o['items'] as Map? ?? const {});
    final notes = Map<String, dynamic>.from(o['notifications'] as Map? ?? const {});
    final alerts = [for (final a in (o['alerts'] as List? ?? const [])) '$a'];
    return ListView(padding: const EdgeInsets.all(AppSpace.screen), children: [
      if (alerts.isEmpty)
        const InlineAlert(message: 'No alerts.', kind: AlertKind.success)
      else
        for (final a in alerts) Padding(padding: const EdgeInsets.only(bottom: 6), child: InlineAlert(message: a)),
      const SizedBox(height: AppSpace.md),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _stat('Active sources', sources['active']),
        _stat('Failing sources', sources['failing']),
        _stat('Awaiting permission', sources['awaiting']),
        _stat('Found today', items['discovered_today']),
        _stat('Updated today', items['updated_today']),
        _stat('Broken links reported', o['broken_link_reports']),
        _stat('Category checks', o['category_checks']),
        _stat('Expired, still listed', items['expired']),
        _stat('Detection delay (min)', o['detection_delay_minutes_24h']),
        _stat('Publisher latency (ms)', o['publisher_latency_ms_24h']),
        _stat('Notifications waiting', notes['waiting']),
        _stat('Known items re-seen 24h', o['known_items_seen_24h']),
        _stat('Pushed content queued', o['inbound_backlog']),
      ]),
      const SizedBox(height: AppSpace.lg),
      Text('Category coverage', style: AppText.title),
      for (final c in _rows(o['coverage']))
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${c['category']}'),
          trailing: Text('${c['items']} items · ${c['sources']} sources'),
        ),
    ]);
  }

  Widget _sourcesTab() => ListView(padding: const EdgeInsets.all(AppSpace.screen), children: [
        for (final s in _rows(_overview?['source_list']))
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${s['name']}', style: AppText.cardTitle),
                Text(
                  s['permission_status'] == 'permitted'
                      ? '${s['health']} · ${s['availability_7d'] ?? '-'}% up (7 days) · last ok ${s['last_success_at'] ?? 'never'}'
                      : '${s['permission_status']}: ${s['permission_note']}',
                  style: AppText.caption.copyWith(color: AppColors.textSecondary),
                ),
                if (s['permission_status'] == 'permitted')
                  Row(children: [
                    Expanded(
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Collect'),
                        value: s['enabled'] == true,
                        onChanged: (v) => _act(
                          () => ref.read(apiProvider).adminSetSource('${s['id']}', enabled: v),
                          v ? 'Source switched on' : 'Source switched off',
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _act(
                        () => ref.read(apiProvider).adminSetSource('${s['id']}', retry: true),
                        'Retry requested for the next run',
                      ),
                      child: const Text('Retry'),
                    ),
                  ]),
              ]),
            ),
          ),
      ]);

  Widget _reportsTab() => _reports.isEmpty
      ? const EmptyState(icon: Icons.verified_outlined, title: 'No open reports')
      : ListView(padding: const EdgeInsets.all(AppSpace.screen), children: [
          for (final r in _reports)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r['title']}', style: AppText.cardTitle),
                  Text('Broken link: ${r['broken_link']} · Incorrect: ${r['incorrect_info']}',
                      style: AppText.caption),
                  for (final n in (r['notes'] as List? ?? const [])) Text('“$n”', style: AppText.caption),
                  Wrap(spacing: 8, children: [
                    TextButton(
                      onPressed: () => _act(
                        () => ref.read(apiProvider).adminResolveReports(r['event_id'] as int, hide: false),
                        'Marked as checked',
                      ),
                      child: const Text('Looks fine'),
                    ),
                    TextButton(
                      onPressed: () => _act(
                        () => ref.read(apiProvider).adminResolveReports(r['event_id'] as int, hide: true),
                        'Hidden from students',
                      ),
                      child: const Text('Hide item'),
                    ),
                  ]),
                ]),
              ),
            ),
        ]);

  Future<void> _approvePublisher(int id) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final made = await ref.read(apiProvider).adminReviewPublisher(id, approve: true);
      final secret = '${made['signing_secret'] ?? ''}';
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Organization verified'),
          content: SelectableText(
            'Publisher id: ${made['id']}\n\nSigning secret (shown once, give it to the organization privately):\n$secret',
          ),
          actions: [
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: secret)),
              child: const Text('Copy secret'),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      );
      await _load();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  static const _categories = {
    'hackathon': 'Hackathons', 'quiz': 'Quizzes', 'contest': 'Coding contests',
    'internship': 'Internships', 'scholarship': 'Scholarships', 'research': 'Research papers',
    'workshop': 'Workshops', 'conference': 'Conferences', 'news': 'Tech news',
  };

  Future<void> _refile(Map<String, dynamic> item) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('File under'),
        children: [
          for (final c in _categories.entries)
            if (c.key != item['category'])
              SimpleDialogOption(onPressed: () => Navigator.pop(ctx, c.key), child: Text(c.value)),
        ],
      ),
    );
    if (chosen == null) return;
    await _act(
      () => ref.read(apiProvider).adminReviewCategory(item['id'] as int, category: chosen),
      'Filed under ${_categories[chosen]}',
    );
  }

  Widget _queueTab() {
    final subs = _rows(_queue['submissions']);
    final reqs = _rows(_queue['publisher_requests']);
    final checks = _rows(_queue['category_checks']);
    if (subs.isEmpty && reqs.isEmpty && checks.isEmpty) {
      return const EmptyState(icon: Icons.inbox_outlined, title: 'Nothing waiting for review');
    }
    return ListView(padding: const EdgeInsets.all(AppSpace.screen), children: [
      for (final c in checks)
        Card(
          child: ListTile(
            title: Text('${c['title']}'),
            subtitle: Text('Category check · filed as ${c['category_label']} · ${c['source']}\n${c['reason']}'),
            isThreeLine: true,
            trailing: Wrap(children: [
              IconButton(
                tooltip: 'Category is right',
                icon: const Icon(Icons.check),
                onPressed: () => _act(
                  () => ref.read(apiProvider).adminReviewCategory(c['id'] as int),
                  'Category confirmed',
                ),
              ),
              IconButton(
                tooltip: 'File under another category',
                icon: const Icon(Icons.drive_file_move_outline),
                onPressed: () => _refile(c),
              ),
            ]),
          ),
        ),
      for (final s in subs)
        Card(
          child: ListTile(
            title: Text('${s['title']}'),
            subtitle: Text('${s['category']} · ${s['url']}'),
            trailing: Wrap(children: [
              IconButton(
                tooltip: 'Approve suggestion',
                icon: const Icon(Icons.check),
                onPressed: () => _act(
                  () => ref.read(apiProvider).adminReviewSubmission(s['id'] as int, approve: true),
                  'Published as a community suggestion',
                ),
              ),
              IconButton(
                tooltip: 'Reject suggestion',
                icon: const Icon(Icons.close),
                onPressed: () => _act(
                  () => ref.read(apiProvider).adminReviewSubmission(s['id'] as int, approve: false),
                  'Rejected',
                ),
              ),
            ]),
          ),
        ),
      for (final r in reqs)
        Card(
          child: ListTile(
            title: Text('${r['organization']} (${r['domain']})'),
            subtitle: Text(r['email_domain_match'] == true
                ? 'Requester email is on this domain'
                : 'Requester email is NOT on this domain: verify another way'),
            trailing: Wrap(children: [
              IconButton(
                tooltip: 'Verify organization',
                icon: const Icon(Icons.verified_outlined),
                onPressed: () => _approvePublisher(r['id'] as int),
              ),
              IconButton(
                tooltip: 'Reject request',
                icon: const Icon(Icons.close),
                onPressed: () => _act(
                  () => ref.read(apiProvider).adminReviewPublisher(r['id'] as int, approve: false),
                  'Rejected',
                ),
              ),
            ]),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Admin'),
          actions: [IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh))],
          bottom: const TabBar(isScrollable: true, tabs: [
            Tab(text: 'Overview'),
            Tab(text: 'Sources'),
            Tab(text: 'Reports'),
            Tab(text: 'Review queue'),
          ]),
        ),
        body: _loading
            ? const LoadingView()
            : _error != null
            ? EmptyState(icon: Icons.lock_outline, title: 'Not available', message: _error!)
            : TabBarView(children: [_overviewTab(), _sourcesTab(), _reportsTab(), _queueTab()]),
      ),
    );
  }
}
