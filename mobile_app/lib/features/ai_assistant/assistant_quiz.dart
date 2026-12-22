import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import 'assistant_models.dart';

class AssistantQuiz extends ConsumerStatefulWidget {
  const AssistantQuiz({super.key, required this.threadId, required this.quizId, required this.questions});
  final String threadId, quizId;
  final List<AiJson> questions;
  @override
  ConsumerState<AssistantQuiz> createState() => _AssistantQuizState();
}
class _AssistantQuizState extends ConsumerState<AssistantQuiz> {
  final _answers = <int, int>{};
  AiJson? _grade;
  bool _busy = false;
  String? _error;
  late final String? _owner;
  bool get _same => mounted && ref.read(sessionProvider).user?.id == _owner;
  @override
  void initState() {
    super.initState();
    _owner = ref.read(sessionProvider).user?.id;
    _load();
  }
  Future<void> _load() async {
    try {
      final result = await ref.read(apiProvider).assistantManage('quiz_result', {'thread_id': widget.threadId, 'quiz_id': widget.quizId});
      if (_same && result['result'] is Map) setState(() => _grade = aiObject(result['result']));
    } catch (_) {} // Unsubmitted quiz remains usable.
  }
  Future<void> _submit() async {
    if (_answers.length != widget.questions.length || _busy || !_same) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await ref.read(apiProvider).assistantManage('grade', {'thread_id': widget.threadId, 'quiz_id': widget.quizId,
        'answers': List.generate(widget.questions.length, (i) => _answers[i]!)});
      if (_same) setState(() => _grade = result);
    } catch (e) { if (_same) setState(() => _error = '$e'); }
    finally { if (_same) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    if (_grade != null) ...[
      Text('Score: ${_grade!['score']}/${_grade!['total']}', style: Theme.of(context).textTheme.titleLarge),
      if (aiRows(_grade!['review']).any((q)=>q['selected']!=q['correct'])) const Text('Revision: revisit the concepts in the missed questions below.'),
      for (final q in aiRows(_grade!['review'])) Padding(padding: const EdgeInsets.symmetric(vertical: 6),
        child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(q['selected'] == q['correct'] ? Icons.check_circle_outline : Icons.error_outline),
          title: Text('${q['question']}'), subtitle: Text('Correct: ${q['choice']}\n${q['explanation']}'))),
    ] else ...[
      for (var i = 0; i < widget.questions.length; i++) ...[
        const SizedBox(height: 8),
        Text('${i+1}. ${widget.questions[i]['question']}', style: Theme.of(context).textTheme.titleSmall),
        for (var j = 0; j < (widget.questions[i]['choices'] as List).length; j++)
          ChoiceChip(label: Text('${(widget.questions[i]['choices'] as List)[j]}'), selected: _answers[i] == j,
            onSelected: _busy ? null : (_) => setState(() => _answers[i] = j)),
      ],
      FilledButton(onPressed: _busy || _answers.length != widget.questions.length ? null : _submit, child: Text(_busy ? 'Grading…' : 'Submit quiz')),
    ],
    if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
  ]);
}
