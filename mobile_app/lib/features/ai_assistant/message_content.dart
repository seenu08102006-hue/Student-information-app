import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:url_launcher/url_launcher.dart';
import 'assistant_models.dart';

/// Markdown is text only: URLs are rendered exclusively from server-validated
/// references. No image/network loader or tapped model-generated links.
class AssistantMessageContent extends StatelessWidget {
  const AssistantMessageContent(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final blocks = <Widget>[];
    final pattern = RegExp(r'```([^\n]*)\n([\s\S]*?)```|\$\$([\s\S]+?)\$\$|\\\(([\s\S]+?)\\\)');
    var start = 0;
    void markdown(String s) {
      if (s.trim().isEmpty) return;
      blocks.add(MarkdownBody(data: s.replaceAll('![', '['), selectable: true,
        onTapLink: (_, _, _) {}, styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))));
    }
    for (final match in pattern.allMatches(text)) {
      markdown(text.substring(start, match.start));
      if (match.group(2) != null) {
        blocks.add(_CodeBlock(code: match.group(2)!, language: match.group(1) ?? ''));
      } else {
        final equation = match.group(3) ?? match.group(4) ?? '';
        blocks.add(SingleChildScrollView(scrollDirection: Axis.horizontal,
          child: Math.tex(equation, textStyle: Theme.of(context).textTheme.bodyLarge,
            onErrorFallback: (_) => SelectableText(equation))));
      }
      start = match.end;
    }
    markdown(text.substring(start));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: blocks.map((b) => Padding(padding: const EdgeInsets.only(bottom: 8), child: b)).toList());
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.code, required this.language});
  final String code, language;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final spans = <TextSpan>[];
    final regex = RegExp(r'\b(?:def|class|return|if|else|for|while|import|from|public|static|void|int|final|const|SELECT|FROM|WHERE|function|let|var|true|false|null)\b|\b\d+(?:\.\d+)?\b');
    var start = 0;
    for (final match in regex.allMatches(code)) {
      spans.add(TextSpan(text: code.substring(start, match.start)));
      spans.add(TextSpan(text: match.group(0), style: TextStyle(color: colors.primary, fontWeight: FontWeight.bold)));
      start = match.end;
    }
    spans.add(TextSpan(text: code.substring(start)));
    return DecoratedBox(
      decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.only(left: 12), child: Row(children: [
          Expanded(child: Text(language.trim().isEmpty ? 'Code' : language.trim(), style: Theme.of(context).textTheme.labelMedium)),
          IconButton(tooltip: 'Copy code', onPressed: () => Clipboard.setData(ClipboardData(text: code)), icon: const Icon(Icons.copy_outlined, size: 18)),
        ])),
        SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: SelectableText.rich(TextSpan(style: TextStyle(fontFamily: 'monospace', color: colors.onSurface, fontSize: 13), children: spans))),
      ]),
    );
  }
}
class AssistantReference extends StatelessWidget {
  const AssistantReference(this.resource, {super.key});
  final AiJson resource;
  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse('${resource['url']}');
    final valid = uri != null && uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty;
    return ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.link),
      title: Text('${resource['title']}', maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text([resource['source'], resource['deadline'] == null ? null : 'Deadline: ${resource['deadline']}', if (resource['deadline_not_passed'] == false) 'Deadline passed', resource['eligibility']].whereType<String>().where((s) => s.isNotEmpty).join(' · ')),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: !valid ? null : () async {
        if (uri == null) return;
        try { if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return; } catch (_) {}
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open reference.')));
      });
  }
}
