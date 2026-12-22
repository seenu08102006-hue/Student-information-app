import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import 'assistant_models.dart';

Future<bool> assistantConfirm(BuildContext context, String title, String text, {String action = 'Confirm'}) async =>
    await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: Text(title), content: Text(text), actions: [
      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
    ])) == true;

class AssistantPrivacyScreen extends ConsumerStatefulWidget {
  const AssistantPrivacyScreen({super.key, required this.settings});
  final AiJson settings;
  @override
  ConsumerState<AssistantPrivacyScreen> createState() => _AssistantPrivacyState();
}
class _AssistantPrivacyState extends ConsumerState<AssistantPrivacyScreen> {
  late AiJson _settings;
  late final String? _owner;
  late bool _consent, _adult, _personal, _history, _memory;
  bool _busy = false;
  String? _error;
  bool get _same => mounted && ref.read(sessionProvider).user?.id == _owner;
  @override
  void initState() {
    super.initState();
    _owner = ref.read(sessionProvider).user?.id;
    _settings = widget.settings;
    final usage = AssistantUsage(_settings), p = usage.privacy;
    _consent = usage.consent;
    _adult = p['adult_confirmed'] == true;
    _personal = p['personalization'] == true;
    _history = p['history'] == true;
    _memory = p['memory'] == true;
  }
  Future<void> _run(String action, [AiJson data = const {}]) async {
    if (_busy || !_same) return;
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).assistantManage(action, data);
      if (!_same) return;
      final next = await ref.read(apiProvider).assistantManage('settings');
      if (!_same) return;
      setState(() => _settings = next);
      ref.invalidate(assistantConfigProvider);
      if (action == 'privacy' || action == 'delete_data' || action == 'clear') {
        if (action == 'delete_data') setState(() { _consent = false; _adult = false; _personal = false; _history = false; _memory = false; });
        if (mounted) Navigator.pop(context, true);
      }
    } catch (e) {
      if (_same) setState(() => _error = '$e');
    } finally { if (_same) setState(() => _busy = false); }
  }
  Future<void> _save() async {
    if (_consent && !_adult) { setState(() => _error = 'Confirm that you are at least 18 years old to enable external AI.'); return; }
    if (!_history && AssistantUsage(widget.settings).history &&
        !await assistantConfirm(context, 'Turn off history?', 'Saved AI conversations and quizzes will be deleted. Learning goals and existing progress stay unchanged.', action: 'Turn off and delete')) { return; }
    if (!_same) return;
    await _run('privacy', {'provider': _consent ? _settings['configured_provider'] : null,
      'adult_confirmed': _adult, 'personalization': _personal, 'history': _history, 'memory': _memory});
  }
  Future<void> _editMemory(String kind, String previous) async {
    final controller = TextEditingController(text: previous);
    final result = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: Text('Edit ${kind.replaceAll('_', ' ')}'),
      content: TextField(controller: controller, maxLength: 300, maxLines: 3,
        decoration: const InputDecoration(hintText: 'A non-sensitive learning preference')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save'))]));
    controller.dispose();
    if (result != null && result.isNotEmpty && _same) await _run('memory_set', {'kind': kind, 'value': result});
  }
  @override
  Widget build(BuildContext context) {
    final provider = '${_settings['configured_provider'] ?? 'not configured'}';
    return Scaffold(appBar: AppBar(title: const Text('AI privacy')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('You control what AI can use', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text('Provider: $provider. Your questions are sent to this configured provider only. If personalization is enabled, relevant goal, task, skill and course context may be sent. Saved recent conversation text and approved memories may be included when enabled. Never enter passwords, OTPs or private access tokens.'),
        const SizedBox(height: 8),
        const Text('AI processing is optional. History is private to your account, but hosted providers may retain data under their own policies. Attachments are not sent or analyzed. Your standard My Goals plan works without AI.'),
        if (_busy) const LinearProgressIndicator(),
        SwitchListTile(title: const Text('Allow configured AI processing'), value: _consent,
          onChanged: _busy || _settings['enabled'] != true ? null : (v) => setState(() => _consent = v)),
        CheckboxListTile(title: const Text('I confirm I am at least 18 years old'), value: _adult,
          onChanged: _busy ? null : (v) => setState(() => _adult = v ?? false)),
        SwitchListTile(title: const Text('Personalize with my learning context'), value: _personal,
          onChanged: _busy ? null : (v) => setState(() => _personal = v)),
        SwitchListTile(title: const Text('Save private conversation history'), subtitle: const Text('Needed for history, quizzes and roadmap previews. Turning off deletes history.'), value: _history,
          onChanged: _busy ? null : (v) => setState(() => _history = v)),
        SwitchListTile(title: const Text('Long-term memory'), subtitle: const Text('Only manually saved learning preferences. Turning off clears saved memories.'), value: _memory,
          onChanged: _busy ? null : (v) => setState(() => _memory = v)),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Save privacy settings')),
        const SizedBox(height: 16),
        Text('Saved memories', style: Theme.of(context).textTheme.titleMedium),
        if (AssistantUsage(_settings).privacy['memory'] == true) ...[
          for (final kind in ['language', 'difficulty', 'style', 'learning_preference', 'revision_topic'])
            Builder(builder: (context) {
              final value = aiRows(_settings['memories']).where((x) => x['kind'] == kind).firstOrNull?['value'] as String? ?? '';
              return ListTile(title: Text(kind.replaceAll('_', ' ')), subtitle: Text(value.isEmpty ? 'Not saved' : value),
                onTap: _busy ? null : () => _editMemory(kind, value),
                trailing: value.isEmpty ? null : IconButton(tooltip: 'Delete memory', onPressed: _busy ? null : () => _run('memory_delete', {'kind': kind}), icon: const Icon(Icons.delete_outline)));
            }),
          TextButton(onPressed: _busy ? null : () async {
            if (await assistantConfirm(context, 'Clear saved memories?', 'All saved AI learning preferences will be removed.') && _same) await _run('memory_clear');
          }, child: const Text('Clear all memories')),
        ] else const Text('Enable memory and save your settings first.'),
        const Divider(),
        OutlinedButton(onPressed: _busy ? null : () async {
          if (await assistantConfirm(context, 'Clear conversation history?', 'All AI conversations, saved answers and quizzes will be permanently removed. Usage limits do not reset.', action: 'Clear history') && _same) await _run('clear');
        }, child: const Text('Clear conversation history')),
        OutlinedButton(onPressed: _busy ? null : () async {
          if (await assistantConfirm(context, 'Delete assistant data?', 'Conversations, quizzes, memories and consent will be removed. Your account, subscription and learning goals remain. Usage and cost records remain for abuse prevention.', action: 'Delete AI data') && _same) await _run('delete_data');
        }, child: const Text('Delete assistant data')),
        if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ]));
  }
}
