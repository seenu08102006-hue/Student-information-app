import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'assistant_models.dart';

/// One entry point for all contextual surfaces; no extra model calls on load.
class AssistantEntry extends ConsumerWidget {
  const AssistantEntry({super.key, this.initial = const AssistantContext(), this.compact = false, this.title = assistantDisplayName, this.onReturn});
  final AssistantContext initial;
  final bool compact;
  final String title;
  final VoidCallback? onReturn;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(assistantConfigProvider).asData?.value ?? {};
    final usage = AssistantUsage(config);
    if ((!usage.enabled || !usage.modeEnabled(initial.mode)) && (initial.hasContext || usage.privacy['version'] == null)) return const SizedBox.shrink();
    Future<void> open() async {
      await context.push('/assistant', extra: initial);
      if (context.mounted) onReturn?.call();
    }
    if (compact) return TextButton.icon(onPressed: open, icon: const Icon(Icons.auto_awesome_outlined, size: 20), label: Text(title));
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: ListTile(leading: Icon(Icons.auto_awesome, color: Theme.of(context).colorScheme.primary),
        title: Text(title), subtitle: const Text('Learn, practice and plan with your study context'),
        trailing: const Icon(Icons.chevron_right), onTap: open),
    );
  }
}
