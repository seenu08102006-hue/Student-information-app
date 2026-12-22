import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../goals/goal_wizard.dart';
import 'assistant_models.dart';
import 'assistant_privacy.dart';
import 'assistant_quiz.dart';
import 'assistant_roadmap.dart';
import 'message_content.dart';
import 'assistant_theme.dart';

class AssistantScreen extends ConsumerWidget {
  const AssistantScreen({super.key, this.initial = const AssistantContext()});
  final AssistantContext initial;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider.select((s) => s.user?.id));
    if (user == null) return const Scaffold(body: Center(child: Text('Sign in to use AI.')));
    return AssistantTheme(child: _AssistantWorkspace(key: ValueKey(user), initial: initial, owner: user));
  }
}

class _AssistantWorkspace extends ConsumerStatefulWidget {
  const _AssistantWorkspace({super.key, required this.initial, required this.owner});
  final AssistantContext initial;
  final String owner;
  @override
  ConsumerState<_AssistantWorkspace> createState() => _AssistantWorkspaceState();
}
class _AssistantWorkspaceState extends ConsumerState<_AssistantWorkspace> {
  final _input = TextEditingController(), _search = TextEditingController(), _languageInput = TextEditingController(text: 'English');
  final _scroll = ScrollController();
  AiJson _settings = {}, _thread = {};
  List<AiJson> _threads = [], _messages = [], _saved = [];
  late AssistantContext _context;
  late String _mode;
  String _difficulty = 'beginner';
  int _quizCount = 3;
  String _quizType = 'multiple_choice';
  bool _loading = true, _busy = false, _historyView = false, _savedView = false, _moreThreads = false, _moreMessages = false;
  String? _error;
  AiJson? _pending;
  int _generation = 0;
  bool _retryNew = false;
  String get _threadId => _thread['id'] as String? ?? '';
  bool get _same => mounted && ref.read(sessionProvider).user?.id == widget.owner;
  AssistantUsage get _usage => AssistantUsage(_settings);
  @override
  void initState() {
    super.initState();
    _context = widget.initial; _mode = _context.mode; _initialize();
  }
  @override
  void dispose() {
    _generation++; _input.dispose(); _search.dispose(); _languageInput.dispose(); _scroll.dispose(); super.dispose();
  }
  Future<void> _initialize() async {
    if (!_same) return;
    setState(() { _loading = true; _error = null; });
    try {
      final data = await ref.read(apiProvider).assistantManage('settings');
      if (!_same) return;
      setState(() => _settings = data);
    } catch (_) {
      if (_same) setState(() => _error = 'AI is not available on this server yet. Other StudentSphere features still work.');
    } finally { if (_same) setState(() => _loading = false); }
  }
  Future<void> _refreshUsage() async {
    try { final data = await ref.read(apiProvider).assistantManage('settings'); if (_same) setState(() => _settings = data); } catch (_) {}
  }
  void _bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) { if (_same && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent); });
  }
  void _reset({AssistantContext initial = const AssistantContext()}) {
    setState(() {
      _generation++; _thread = {}; _messages = []; _pending = null; _error = null;
      _context = initial; _mode = initial.mode; _historyView = false; _savedView = false; _moreMessages = false; _retryNew = false;
      _input.clear();
    });
  }
  Future<void> _privacy() async {
    if (_busy) return;
    final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => AssistantTheme(child: AssistantPrivacyScreen(settings: _settings))));
    if (!_same) return;
    if (changed == true) { _reset(initial: _context); await _initialize(); }
  }
  Future<void> _history({bool more = false, bool saved = false}) async {
    if (_busy) return;
    setState(() { _historyView = true; _savedView = saved; _loading = true; _error = null; });
    try {
      final data = await ref.read(apiProvider).assistantManage(saved ? 'saved' : 'list', saved
        ? {if (more && _saved.isNotEmpty) 'before': _saved.last['id']}
        : {'search': _search.text.trim(), 'offset': more ? _threads.length : 0});
      if (!_same) return;
      final list = aiRows(data['items']);
      setState(() {
        if (saved) { _saved = [...(more ? _saved : <AiJson>[]), ...list]; }
        else { _threads = [...(more ? _threads : <AiJson>[]), ...list]; }
        _moreThreads = list.length == 30;
      });
    } catch (e) { if (_same) setState(() => _error = '$e'); }
    finally { if (_same) setState(() => _loading = false); }
  }
  Future<void> _open(String id) async {
    if (_busy) return;
    setState(() { _generation++; _loading = true; _error = null; _pending = null; _messages = []; _input.clear(); _thread = {}; });
    try {
      final data = await ref.read(apiProvider).assistantManage('messages', {'thread_id': id});
      if (!_same) return;
      final thread = aiObject(data['thread']);
      final items = aiRows(data['items']);
      setState(() {
        _thread = thread; _messages = items; _moreMessages = items.length == 30; _historyView = false; _savedView = false;
        _context = AssistantContext(goalId: thread['goal_id'] as String?, day: thread['day_number'] as int?,
          task: thread['task_index'] as int?, eventId: thread['event_id'] as int?, label: thread['goal_id'] != null ? 'Learning goal' : thread['event_id'] != null ? 'Opportunity' : null);
        _mode = 'ask';
      }); _bottom();
    } catch (e) { if (_same) setState(() => _error = '$e'); }
    finally { if (_same) setState(() => _loading = false); }
  }
  Future<void> _older() async {
    if (_loading || _busy || _messages.isEmpty || _threadId.isEmpty) return;
    final thread = _threadId;
    setState(() => _loading = true);
    try {
      final data = await ref.read(apiProvider).assistantManage('messages', {'thread_id': thread, 'before': _messages.first['id']});
      if (!_same || thread != _threadId) return;
      final items = aiRows(data['items']);
      setState(() { _messages = [...items, ..._messages]; _moreMessages = items.length == 30; });
    } catch (e) { if (_same) setState(() => _error = '$e'); }
    finally { if (_same) setState(() => _loading = false); }
  }
  Future<void> _rename(AiJson thread) async {
    final controller = TextEditingController(text: '${thread['title']}');
    final name = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(title: const Text('Rename conversation'),
      content: TextField(controller: controller, maxLength: 100),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save'))]));
    controller.dispose();
    if (name == null || name.isEmpty || !_same) return;
    try {
      await ref.read(apiProvider).assistantManage('rename', {'thread_id': thread['id'], 'title': name});
      if (_same) { if (_threadId == thread['id']) setState(() => _thread['title'] = name); if (_historyView) await _history(); }
    } catch (e) { if (_same) setState(() => _error = '$e'); }
  }
  Future<void> _delete(AiJson thread) async {
    if (!await assistantConfirm(context, 'Delete conversation?', 'Its messages, quiz results and roadmap proposals will be removed. Your usage allowance will not reset.', action: 'Delete') || !_same) return;
    try {
      await ref.read(apiProvider).assistantManage('delete', {'thread_id': thread['id']});
      if (!_same) return;
      if (_threadId == thread['id']) _reset();
      await _history();
    } catch (e) { if (_same) setState(() => _error = '$e'); }
  }
  Future<void> _export() async {
    if (_threadId.isEmpty || !_usage.history || _busy) return;
    if (!await assistantConfirm(context, 'Copy private conversation?', 'The conversation will be copied to this device clipboard. Other apps may be able to access a clipboard copy.', action: 'Copy') || !_same) return;
    setState(() => _busy = true);
    final id = _threadId;
    try {
      final pages = <AiJson>[];
      Object? before;
      // Bounded paginated export; no model call and no local persistent cache.
      for (var i = 0; i < 100; i++) {
        final data = await ref.read(apiProvider).assistantManage('messages', {'thread_id': id, 'before': ?before});
        if (!_same || id != _threadId) return;
        final rows = aiRows(data['items']); pages.insertAll(0, rows);
        if (rows.length < 30) break;
        before = rows.first['id'];
        if (i == 99) throw StateError('Conversation is too large for clipboard export.');
      }
      await Clipboard.setData(ClipboardData(text: pages.map((m) => "${m['role']}: ${aiObject(m['body'])['text']}").join('\n\n')));
      if (mounted && _same) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Conversation copied.')));
    } catch (e) { if (_same) setState(() => _error = '$e'); }
    finally { if (_same) setState(() => _busy = false); }
  }
  Future<void> _send({bool retry = false}) async {
    if (_busy || !_same) return;
    final question = retry ? '${_pending?['question'] ?? ''}' : _input.text.trim();
    final mode = retry ? '${_pending?['mode'] ?? _mode}' : _mode;
    if (question.isEmpty || question.length > 4000) return;
    if ((!retry || _retryNew) ? !_usage.canSend(mode) : !_usage.enabled || !_usage.consent) { setState(() => _error = 'This mode is unavailable or its usage allowance is exhausted.'); return; }
    if (_context.hasContext && !_usage.personalization) { setState(() => _error = 'Enable personalized context in Privacy, or remove the context.'); return; }
    final gen = ++_generation;
    setState(() { _busy = true; _error = null; });
    try {
      if (_threadId.isEmpty) {
        final t = await ref.read(apiProvider).assistantManage('create', _context.data);
        if (!_same || gen != _generation) return;
        setState(() => _thread = t);
      }
      final request = retry && _pending != null && !_retryNew ? _pending! : <String,dynamic>{
        'thread_id': _threadId, 'request_key': goalRequestKey(), 'question': question, 'mode': mode,
        'language': _languageInput.text.trim(), 'difficulty': _difficulty, 'quiz_count': _quizCount, 'quiz_type': _quizType,
      };
      _pending = request; _retryNew = false;
      final response = await ref.read(apiProvider).assistantAsk(request);
      if (!_same || gen != _generation) return;
      final body = aiObject(response['response']);
      if (_usage.history) {
        // Reload only the latest page and merge; do not reload all conversations.
        try {
          final data = await ref.read(apiProvider).assistantManage('messages', {'thread_id': _threadId});
          if (!_same || gen != _generation) return;
          final newer = aiRows(data['items']);
          final byId = <Object?, AiJson>{for (final m in [..._messages, ...newer]) m['id']: m};
          setState(() { _messages = byId.values.toList()..sort((a,b) => (a['id'] as num).compareTo(b['id'] as num)); _thread = aiObject(data['thread']); _moreMessages = _moreMessages || newer.length == 30; });
        } catch (_) {
          // A completed request may be fetched again using its same key.
          if (_same && gen == _generation) setState(() => _error = 'Answer saved on server. Retry to retrieve it without using another request.');
          return;
        }
      } else {
        setState(() => _messages = [..._messages, {'role':'user','body':{'text':question}}, {'role':'assistant','body':body}]);
      }
      setState(() { _pending = null; _input.clear(); });
      _bottom();
    } catch (e) {
      if (_same && gen == _generation) { setState(() {
        _error = '$e';
        // Only deliberately start a new request after a terminal outcome.
        _retryNew = e is ApiException && ['failed','canceled','quota','budget','disabled','consent_required','history_required','draft_required','course_required','rate_limit','success'].contains(e.code);
      }); }
    } finally {
      if (_same && gen == _generation) { setState(() => _busy = false); await _refreshUsage(); }
    }
  }
  Future<void> _stop() async {
    if (_pending == null || !_busy || !_same) return;
    final request = _pending!;
    _generation++;
    setState(() { _busy = false; _error = 'Stopped waiting. The provider may still charge for an in-flight request.'; _retryNew = true; });
    try { await ref.read(apiProvider).assistantManage('cancel', {'thread_id': request['thread_id'], 'request_key': request['request_key']}); }
    catch (_) { if (_same) setState(() => _error = 'Stopped on this device. Server cancellation could not be confirmed.'); }
    if (_same) await _refreshUsage();
  }
  Future<void> _messageAction(AiJson message, String action, AiJson data) async {
    if (message['id'] == null || !_same) return;
    try {
      await ref.read(apiProvider).assistantManage(action, {'thread_id': message['thread_id'] ?? _threadId, 'message_id': message['id'], ...data});
      if (_same) setState(() => message.addAll(data));
    } catch (e) { if (_same) setState(() => _error = '$e'); }
  }
  Widget _bubble(AiJson m) {
    final user = m['role'] == 'user', body = aiObject(m['body']), text = '${body['text'] ?? ''}';
    final colors = Theme.of(context).colorScheme;
    final previousQuestion = _messages.takeWhile((x) => x != m).where((x) => x['role'] == 'user').lastOrNull;
    return Align(alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * (user ? .8 : .96)),
        decoration: BoxDecoration(color: user ? colors.primaryContainer : colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18), border: Border.all(color: colors.outlineVariant)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (!user) Row(children: [Icon(Icons.auto_awesome, size: 17, color: colors.primary), const SizedBox(width: 8),
            Text(assistantDisplayName, style: Theme.of(context).textTheme.labelLarge)]),
          if (user) SelectableText(text) else AssistantMessageContent(text),
          if (!user) ...[
            for (final resource in aiRows(body['references'])) AssistantReference(resource),
            if (body['questions'] is List && body['quiz_id'] is String)
              AssistantQuiz(key: ValueKey(body['quiz_id']), threadId: m['thread_id'] as String? ?? _threadId,
                quizId: body['quiz_id'] as String, questions: aiRows(body['questions'])),
            if (body['roadmap_id'] is String) OutlinedButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AssistantTheme(child: AssistantRoadmapPreview(id: body['roadmap_id'] as String)))),
              icon: const Icon(Icons.map_outlined), label: const Text('Review roadmap proposal')),
            if (!_savedView) Wrap(spacing: 5, children: [
              for (final suggestion in (body['followups'] as List? ?? []).whereType<String>())
                ActionChip(label: Text(suggestion), onPressed: _busy ? null : () { _input.text = suggestion; }),
            ]),
          ],
          Wrap(spacing: 2, alignment: WrapAlignment.end, children: [
            IconButton(tooltip: 'Copy message', onPressed: () => Clipboard.setData(ClipboardData(text: text)), icon: const Icon(Icons.copy_outlined, size: 18)),
            if (user) IconButton(tooltip: 'Edit and resend', onPressed: _busy ? null : () => _input.text = text, icon: const Icon(Icons.edit_outlined, size: 18)),
            if (!user && previousQuestion != null && !_savedView)
              IconButton(tooltip: 'Ask again (uses another request)', onPressed: _busy ? null : () {
                _input.text = '${aiObject(previousQuestion['body'])['text']}';
                final mode = '${body['mode'] ?? 'ask'}';
                if (assistantModes.containsKey(mode)) setState(() => _mode = mode);
              }, icon: const Icon(Icons.refresh, size: 18)),
            if (!user && m['id'] != null) ...[
              IconButton(tooltip: m['saved'] == true ? 'Remove bookmark' : 'Save explanation', onPressed: () => _messageAction(m, 'save', {'saved': m['saved'] != true}), icon: Icon(m['saved'] == true ? Icons.bookmark : Icons.bookmark_outline, size: 18)),
              IconButton(tooltip: 'Helpful', onPressed: () => _messageAction(m, 'feedback', {'feedback':1}), icon: Icon(m['feedback'] == 1 ? Icons.thumb_up : Icons.thumb_up_outlined, size: 18)),
              IconButton(tooltip: 'Not helpful', onPressed: () => _messageAction(m, 'feedback', {'feedback':-1}), icon: Icon(m['feedback'] == -1 ? Icons.thumb_down : Icons.thumb_down_outlined, size: 18)),
            ]
          ]),
        ]),
      ));
  }
  Widget _historyBody() => Column(children: [
    if (!_savedView) Padding(padding: const EdgeInsets.all(12), child: TextField(controller: _search, onSubmitted: (_) => _history(),
      decoration: InputDecoration(labelText: 'Search conversations', suffixIcon: IconButton(tooltip: 'Search', onPressed: () => _history(), icon: const Icon(Icons.search))))),
    Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      if (_savedView && _saved.isEmpty || !_savedView && _threads.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('Nothing here yet.')),
      if (_savedView) ..._saved.map(_bubble) else
        for (final thread in _threads) ListTile(leading: const Icon(Icons.chat_bubble_outline), title: Text('${thread['title']}', maxLines: 2),
          subtitle: Text('${thread['updated_at'] ?? ''}'.split('T').first), onTap: _loading ? null : () => _open('${thread['id']}'),
          trailing: PopupMenuButton<String>(onSelected: (v) { if (v == 'rename') { _rename(thread); } else { _delete(thread); } },
            itemBuilder: (_) => const [PopupMenuItem(value:'rename',child:Text('Rename')), PopupMenuItem(value:'delete',child:Text('Delete'))])),
      if (_moreThreads) TextButton(onPressed: _loading ? null : () => _history(more:true,saved:_savedView),child: const Text('Load more')),
    ])),
  ]);
  Widget _hero() {
    final colors = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 24), Icon(Icons.auto_awesome, size: 36,color: colors.primary), const SizedBox(height: 12),
      Text('What would you like to learn?',style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 10), const Text('Ask a question, build skills, or explore your learning goals. AI answers may contain mistakes; verify important information.'),
      const SizedBox(height: 18),
      for (final item in [
        ('learn','Explain today’s topic','Explain the selected topic with a practical example.',Icons.school_outlined),
        ('coding','Practice coding','Give me a coding exercise with hints.',Icons.code),
        ('quiz','Test my knowledge','Generate a quiz for my current topic.',Icons.quiz_outlined),
        ('progress','Analyze my progress','Summarize my learning progress and suggest revision.',Icons.insights),
        ('opportunity','Find opportunities','Find relevant verified opportunities.',Icons.explore_outlined),
        ('career','Recommend a project','Suggest a practical portfolio project.',Icons.work_outline),
        ('roadmap','Enhance draft roadmap','Suggest distinct practical exercises for my draft.',Icons.map_outlined),
        ('course','Analyze my curriculum','Explain prerequisites and remaining course modules.',Icons.menu_book_outlined),
      ]) if (_usage.modeEnabled(item.$1)) Padding(padding: const EdgeInsets.only(bottom: 6),child: Card(
        child: ListTile(leading: Icon(item.$4,color:colors.primary),title:Text(item.$2),
          trailing:const Icon(Icons.arrow_forward_ios,size:16),onTap:(){setState(()=>_mode=item.$1);_input.text=item.$3;}))),
    ]);
  }
  Widget _composer() {
    final available = assistantModes.entries.where((e) => _usage.modeEnabled(e.key)).toList();
    final usage = _usage.feature(_mode);
    return SafeArea(top: false, child: Material(elevation: 2, child: Padding(padding: const EdgeInsets.fromLTRB(12,8,12,8),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_context.hasContext) Row(children: [
          const Icon(Icons.link,size:18), const SizedBox(width:6),
          Expanded(child:Text('${_context.label ?? "Selected context"}${_context.day == null ? "" : " · Day ${_context.day}"}',maxLines:1,overflow:TextOverflow.ellipsis)),
          IconButton(tooltip:'Remove context and start new chat', onPressed:_busy?null:()=>_reset(),icon:const Icon(Icons.close,size:18)),
        ]),
        Row(children:[
          Expanded(child:DropdownButton<String>(isExpanded:true,value:available.any((e)=>e.key==_mode)?_mode:null,hint:const Text('Choose mode'),
            items:available.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value.$1))).toList(),onChanged:_busy?null:(v){if(v!=null)setState(()=>_mode=v);})),
          const SizedBox(width:10),
          Text('${usage['remaining'] ?? 0} left / ${usage['period'] ?? "period"}',style:Theme.of(context).textTheme.labelSmall),
          IconButton(tooltip:'Language and difficulty',onPressed:_busy?null:_preferences,icon:const Icon(Icons.tune)),
        ]),
        if (!_usage.history) const Text('History off · each request is independent',style:TextStyle(fontSize:12)),
        if (_mode=='quiz') Row(children:[
          Expanded(child:DropdownButton<String>(value:_quizType,isExpanded:true,
            items:const [DropdownMenuItem(value:'multiple_choice',child:Text('Multiple choice')),DropdownMenuItem(value:'true_false',child:Text('True / false')),DropdownMenuItem(value:'conceptual',child:Text('Conceptual')),DropdownMenuItem(value:'coding_output',child:Text('Coding output'))],
            onChanged:_busy?null:(v)=>setState(()=>_quizType=v??'multiple_choice'))),
          const SizedBox(width:8),const Text('Questions'),const SizedBox(width:8),DropdownButton<int>(value:_quizCount,
          items:[2,3,5,10].map((n)=>DropdownMenuItem(value:n,child:Text('$n'))).toList(),onChanged:_busy?null:(v)=>setState(()=>_quizCount=v??3))]),
        Row(crossAxisAlignment:CrossAxisAlignment.end,children:[
          Expanded(child:TextField(controller:_input,minLines:1,maxLines:4,maxLength:4000,
            decoration:const InputDecoration(hintText:'Ask a learning question…',counterText:'',border:OutlineInputBorder()),onChanged:(_)=>setState((){}))),
          const SizedBox(width:8),
          if(_busy) IconButton.filled(tooltip:'Stop waiting',onPressed:_pending==null?null:_stop,icon:const Icon(Icons.stop)) else
            IconButton.filled(tooltip:'Send question',onPressed:_pending!=null||_input.text.trim().isEmpty||!_usage.canSend(_mode)?null:()=>_send(),icon:const Icon(Icons.send)),
        ]),
      ]),
    )));
  }
  Future<void> _preferences() async {
    final c = TextEditingController(text:_languageInput.text);
    var level = _difficulty;
    final ok = await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(
      title:const Text('Explanation preferences'),content:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:c,maxLength:50,decoration:const InputDecoration(labelText:'Language (English, Telugu, Hindi…)')),
        DropdownButton<String>(value:level,isExpanded:true,items:['beginner','intermediate','advanced'].map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),onChanged:(v)=>local(()=>level=v??'beginner')),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Apply'))])));
    if(ok==true&&_same&&c.text.trim().isNotEmpty)setState((){_languageInput.text=c.text.trim();_difficulty=level;});
    c.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final colors=Theme.of(context).colorScheme;
    return Scaffold(appBar:AppBar(title:Text(_historyView?(_savedView?'Saved explanations':'Chat history'):assistantDisplayName),
      actions:[if(_historyView)IconButton(tooltip:'New conversation',onPressed:_busy?null:()=>_reset(),icon:const Icon(Icons.add)),
        if(!_historyView&&_usage.history)IconButton(tooltip:'Chat history',onPressed:_busy?null:()=>_history(),icon:const Icon(Icons.history)),
        PopupMenuButton<String>(onSelected:(v){switch(v){case 'new':_reset();case 'saved':_history(saved:true);case 'privacy':_privacy();case 'export':_export();case 'rename':_rename(_thread);case 'delete':_delete(_thread);}},
          enabled:!_busy,itemBuilder:(_)=>[
            const PopupMenuItem(value:'new',child:Text('New conversation')),
            if(_usage.history)const PopupMenuItem(value:'saved',child:Text('Saved explanations')),
            const PopupMenuItem(value:'privacy',child:Text('AI privacy')),
            if(_threadId.isNotEmpty&&_usage.history)...const [PopupMenuItem(value:'export',child:Text('Copy conversation')),PopupMenuItem(value:'rename',child:Text('Rename conversation')),PopupMenuItem(value:'delete',child:Text('Delete conversation'))],
          ]),
      ]),
      body:Column(children:[
        if(_loading)const LinearProgressIndicator(),
        if(_error!=null)Padding(padding:const EdgeInsets.all(10),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(_error!,style:TextStyle(color:colors.error)),
          if(_pending!=null&&!_busy)Wrap(children:[TextButton(onPressed:()=>_send(retry:true),child:Text(_retryNew?'Try again (new request)':'Retry same request')), TextButton(onPressed:()=>setState(()=>_pending=null),child:const Text('Dismiss'))]),
          if(_settings.isEmpty&&!_loading)TextButton(onPressed:_initialize,child:const Text('Retry connection')),
        ])),
        if(_historyView)Expanded(child:_historyBody()) else if(!_usage.enabled&&!_loading) const Expanded(child:Center(child:Padding(padding:EdgeInsets.all(24),child:Text('AI is currently unavailable. Your standard learning tools are not affected.'))))
        else if(!_usage.consent&&!_loading)Expanded(child:Center(child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[
          Icon(Icons.privacy_tip_outlined,size:48,color:colors.primary),const SizedBox(height:12),
          Text('Choose how AI uses your data',style:Theme.of(context).textTheme.titleLarge,textAlign:TextAlign.center),
          const SizedBox(height:8),const Text('Review the provider and choose whether to enable AI processing. No questions are sent until you consent.',textAlign:TextAlign.center),
          const SizedBox(height:16),FilledButton(onPressed:_privacy,child:const Text('Review privacy')),
        ]))))
        else if(_usage.consent)...[
          Expanded(child:ListView(controller:_scroll,padding:const EdgeInsets.all(12),children:[
            if(_moreMessages)TextButton(onPressed:_loading||_busy?null:_older,child:const Text('Load earlier messages')),
            if(_messages.isEmpty)_hero(),
            for(final m in _messages)_bubble(m),
            if(_busy)const Padding(padding:EdgeInsets.all(12),child:Row(children:[SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)),SizedBox(width:12),Text('Preparing a response…')])),
          ])),
          _composer(),
        ] else const Spacer(),
      ]),
    );
  }
}
