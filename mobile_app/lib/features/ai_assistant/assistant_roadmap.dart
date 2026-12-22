import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import 'assistant_models.dart';
import 'assistant_privacy.dart';

class AssistantRoadmapPreview extends ConsumerStatefulWidget {
  const AssistantRoadmapPreview({super.key, required this.id});
  final String id;
  @override
  ConsumerState<AssistantRoadmapPreview> createState() => _AssistantRoadmapPreviewState();
}
class _AssistantRoadmapPreviewState extends ConsumerState<AssistantRoadmapPreview> {
  AiJson _plan = {};
  int _offset = 0;
  bool _loading = true;
  String? _error, _owner;
  bool get _same => mounted && ref.read(sessionProvider).user?.id == _owner;
  @override
  void initState() {
    super.initState(); _owner = ref.read(sessionProvider).user?.id; _load(0);
  }
  Future<void> _load(int offset) async {
    setState(() { _loading = true; _error = null; });
    try {
      final data = await ref.read(apiProvider).assistantRoadmap(widget.id, offset: offset);
      if (_same) setState(() { _plan = data; _offset = offset; });
    } catch (e) { if (_same) setState(() => _error = '$e'); }
    finally { if (_same) setState(() => _loading = false); }
  }
  Future<void> _apply() async {
    if (!await assistantConfirm(context, 'Apply enhanced draft?', 'Only your unapproved draft can change. Existing topics, remaining course modules and study durations are retained. You must still approve the roadmap in My Goals.', action: 'Apply to draft') || !_same) return;
    setState(() => _loading = true);
    try {
      await ref.read(apiProvider).assistantRoadmap(widget.id, apply: true);
      if (mounted && _same) Navigator.pop(context, true);
    } catch (e) { if (_same) setState(() { _error = '$e'; _loading = false; }); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Roadmap preview')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Review additional practice assignments before applying. Your standard draft stays unchanged until you confirm.'),
      if (_loading) const LinearProgressIndicator(),
      if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      if (_plan.isNotEmpty) ...[
        Text('${_plan['planned_minutes']} planned minutes', style: Theme.of(context).textTheme.titleMedium),
        for (final phase in aiRows(_plan['phases'])) ExpansionTile(title: Text('${phase['topic']}'), subtitle: Text('${phase['objective']}'), children: [Padding(padding: const EdgeInsets.all(12), child: Text('${phase['practice']}'))]),
        const Divider(),
        for (final day in aiRows(_plan['days'])) ExpansionTile(title: Text('Day ${day['day_number']} · ${day['topic']}'),
          subtitle: Text('${day['date']} · ${day['total_minutes']} minutes'), children: [
            for (final task in aiRows(day['tasks'])) ListTile(title: Text('${task['title']}'), subtitle: Text('${task['duration_minutes']} minutes')),
          ]),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          TextButton(onPressed: _loading || _offset == 0 ? null : () => _load((_offset-14).clamp(0, 365).toInt()), child: const Text('Previous')),
          TextButton(onPressed: _loading || aiRows(_plan['days']).length < 14 ? null : () => _load(_offset+14), child: const Text('Next days')),
        ]),
        if (_plan['applied'] == true) const Text('This proposal was applied.') else
          FilledButton(onPressed: _loading ? null : _apply, child: const Text('Apply to draft')),
      ],
    ]));
}
