import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers.dart';
import '../../core/models.dart';
import '../../core/notifications.dart';
import 'goal_wizard.dart';

typedef Json = Map<String,dynamic>;
List<Json> rows(Object? value) => (value as List? ?? []).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
Json object(Object? value) => Map<String,dynamic>.from(value as Map? ?? {});
String label(Json goal) => goalDomains[goal['domain']] ?? '${goal['domain']}';

class GoalsScreen extends ConsumerStatefulWidget {
  const GoalsScreen({super.key});
  @override
  ConsumerState<GoalsScreen> createState()=>_GoalsScreenState();
}
class _GoalsScreenState extends ConsumerState<GoalsScreen> {
  List<Json> _goals=[];
  List<Event> _matches=[];
  Json _activity={};
  List<Json> _files=[];
  List<Json> _aiHistory=[];
  static const _fileChannel=MethodChannel('studentsphere/goal_files');
  Json _privacy={};
  String? _selected, _error;
  bool _loading=true,_busy=false,_offline=false;
  late final String _owner;
  Timer? _tick;
  int _day=1, _tab=0;
  String _search='';
  bool _pomodoro=false;
  bool _breakNotified=false;
  Json? get _goal {
    for(final g in _goals){if(g['id']==_selected)return g;}
    return null;
  }
  @override
  void initState(){
    super.initState();
    _owner=ref.read(userProvider).id;
    _load();
    _tick=Timer.periodic(const Duration(seconds:1),(_){
      if(!mounted)return;
      final running=_running;
      if(_pomodoro&&running!=null&&_elapsed(running)>=1500&&!_breakNotified){
        _breakNotified=true;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Pomodoro complete. Take a five-minute break.')));
      }
      if(running!=null&&_tab==1)setState((){});
    });
  }
  @override
  void dispose(){_tick?.cancel();super.dispose();}
  String get _cache=>'goals_cache_$_owner';
  bool get _sameUser=>mounted&&ref.read(sessionProvider).user?.id==_owner;
  Future<void> _load({String? selected}) async {
    try{
      final api=ref.read(apiProvider);
      final result=await api.goals();
      final list=rows(result['items']);
      if(!_sameUser)return;
      final desired=selected??_selected;
      final ids=list.map((g)=>g['id']).toSet();
      final active=list.where((g)=>g['status']!='completed');
      final chosen=ids.contains(desired)?desired:(active.isNotEmpty?active.first['id'] as String:(list.isEmpty?null:list.first['id'] as String));
      Json activity={},privacy={};
      List<Json> files=[],aiHistory=[];
      List<Event> matches=[];
      if(chosen!=null){
        activity=await api.goalActivity(chosen);
        files=rows((await api.goalFile(chosen,'list'))['items']);
        aiHistory=rows((await api.goalAiHistory(chosen,'list'))['items']);
        final goal=list.firstWhere((g)=>g['id']==chosen), domain=goal['domain'] as String;
        const mapped={'ai':'ai','ml':'ai','deep_learning':'ai','generative_ai':'ai','agentic_ai':'ai','data_science':'data_science','web':'web','flutter':'mobile','cybersecurity':'cybersecurity','cloud':'cloud','devops':'cloud','mlops':'ai','software':'cse','dsa':'cse','python':'cse','java':'cse','design':'design','management':'management','research':'general'};
        if(goal['status']=='active'&&mapped.containsKey(domain)){
          try{matches=(await api.explore(domain:mapped[domain],pageSize:5)).items;}catch(_){}
        }
      }
      try{privacy=await api.aiPrivacy();}catch(_){}
      if(!_sameUser)return;
      setState((){_goals=list;_selected=chosen;_activity=activity;_files=files;_aiHistory=aiHistory;_privacy=privacy;_matches=matches;_error=null;_offline=false;_loading=false;});
      try{final storage=ref.read(storageProvider);await storage.write(key:_cache,value:jsonEncode({'items':list,'selected':chosen,'activity':activity}));if(!_sameUser)await storage.delete(key:_cache);}catch(_){}
    } catch(e) {
      if(!_sameUser)return;
      if(_goals.isEmpty){
        try{
          final cached=await ref.read(storageProvider).read(key:_cache);
          if(cached!=null&&_sameUser){
            final saved=object(jsonDecode(cached));
            setState((){_goals=rows(saved['items']);_selected=saved['selected'] as String?;_activity=object(saved['activity']);});
          }
        }catch(_){}
      }
      if(_sameUser)setState((){_error='Unable to connect to My Goals. Pull down to retry.';_offline=true;_loading=false;});
    }
  }
  List<Json> get _days=>rows(object(_goal?['plan'])['days']);
  List<Json> get _progress=>rows(_goal?['progress']);
  Json? get _running {
    for(final s in rows(_activity['sessions'])){if(s['ended_at']==null)return s;}
    return null;
  }
  int _elapsed(Json s) {
    final stored=(s['seconds'] as num?)?.toInt()??0;
    final start=DateTime.tryParse('${s['running_since']}');
    return (stored+(start==null?0:DateTime.now().difference(start).inSeconds.clamp(0,86400).toInt())).clamp(0,86400).toInt();
  }
  int get _actual=>rows(_activity['sessions']).fold<int>(0,(sum,s)=>sum+_elapsed(s));
  int get _total=>_days.fold<int>(0,(sum,d)=>sum+rows(d['tasks']).length);
  int get _done=>_progress.where((p)=>p['state']=='completed'||p['state']=='skipped').length;
  Json _taskProgress(int day,int task)=>_progress.firstWhere((p)=>p['day']==day&&p['task']==task,orElse:()=>{});
  void _alert(String message){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));}
  Future<void> _mutate(Future<void> Function() action)async{
    if(_busy||_offline)return;
    setState(()=>_busy=true);
    try{await action();await _load();}
    catch(e){_alert(e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<bool> _confirm(String title,String body)async=>
    await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),content:Text(body),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))
    ]))??false;
  Future<void> _create()async{
    if(_offline)return;
    final current=_goals.where((g)=>g['status']!='completed');
    if(current.isNotEmpty){
      _alert('You already have a goal. Complete or delete it before creating another.');
      setState((){_selected=current.first['id'] as String;_day=1;_tab=0;});await _load();return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>GoalWizard(
      aiAllowed:ref.read(userProvider).isPremium&&_privacy['personalization']==true&&_privacy['adult_confirmed']==true,
      onGenerate:(goal,key,ai)async{
        final result=await ref.read(apiProvider).generateGoal(goal,key,ai);
        if(!_sameUser)return;
        final id=object(result['goal'])['id'] as String;
        await _load(selected:id);
        if(mounted)setState((){_tab=0;_day=1;});
      })));
  }
  Future<void> _delete()async{
    final id=_selected;
    if(id==null)return;
    if(!await _confirm('Delete goal permanently?','Your roadmap, tasks, notes, progress and goal-specific study history will be permanently deleted.'))return;
    if(!mounted)return;
    await _mutate(()async{await ref.read(apiProvider).deleteGoal(id);await Notifications.instance.cancelGoalReminder();try{await ref.read(storageProvider).delete(key:_cache);}catch(_){} _selected=null;_day=1;_tab=0;});
  }
  Future<void> _status(String status)async{
    final id=_selected;if(id==null)return;
    if(status=='completed'&&!await _confirm('Complete this goal?','Your completed goal will remain in your private learning history.'))return;
    if(!mounted)return;
    await _mutate(()async{await ref.read(apiProvider).goalStatus(id,status);if(status=='paused'||status=='completed')await Notifications.instance.cancelGoalReminder();});
  }
  Future<void> _privacyDialog()async {
    bool consent=_privacy['personalization']==true,adult=_privacy['adult_confirmed']==true;
    final saved=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('AI privacy'),content:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Template plans work without external AI. If enabled, OpenAI may process your learning objective and selected learning preferences. Private course details are excluded. Do not enter personal information in learning objectives.'),
        CheckboxListTile(value:adult,title:const Text('I confirm I am 18 or older'),onChanged:(v)=>setLocal(()=>adult=v??false)),
        CheckboxListTile(value:consent,title:const Text('Allow OpenAI processing'),onChanged:adult?(v)=>setLocal(()=>consent=v??false):null),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
    if(saved==true&&mounted)await _mutate(()=>ref.read(apiProvider).setAiPrivacy(adult&&consent?'openai':null,adult,adult&&consent));
  }
  Future<void> _export()async {
    try {
      if(_offline){_alert('Connect to export complete learning history.');return;}
      final activity=<String,dynamic>{};
      for(final goal in _goals){final id=goal['id'] as String;final api=ref.read(apiProvider);activity[id]={'activity':await api.goalActivity(id),'attachments':await api.goalFile(id,'list'),'assistant':await api.goalAiHistory(id,'list')};}
      if(!mounted)return;
      final data={'goals':_goals,'activity':activity,'privacy':_privacy};
      final approved=await _confirm('Copy private learning data?','Your learning data will be copied to the clipboard, where other apps may read it. Only paste it somewhere you trust.');
      if(approved){await Clipboard.setData(ClipboardData(text:const JsonEncoder.withIndent('  ').convert(data)));_alert('Learning data copied.');}
    }catch(_){_alert('Could not export data.');}
  }
  Future<void> _open(String url)async{
    final uri=Uri.tryParse(url);
    if(uri==null||uri.scheme!='https'||uri.host.isEmpty||uri.userInfo.isNotEmpty){_alert('Invalid resource link.');return;}
    try{if(!await launchUrl(uri,mode:LaunchMode.externalApplication))_alert('Could not open resource.');}catch(_){_alert('Could not open resource.');}
  }
  Widget _panel(String title,Widget child)=>Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:Theme.of(context).textTheme.titleMedium),const SizedBox(height:10),child])));
  Widget _stat(String name,String value)=>Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(value,style:Theme.of(context).textTheme.headlineSmall),Text(name,style:Theme.of(context).textTheme.bodySmall)]));
  Widget _overview(Json g){
    final plan=object(g['plan']),status=g['status'] as String;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(label(g),style:Theme.of(context).textTheme.labelLarge),
      Text('${g['objective']}',style:Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height:8),Text('${g['duration']} days · ${g['start_date']} to ${_days.isEmpty?'':_days.last['date']} · $status'),
      const SizedBox(height:14),LinearProgressIndicator(value:_total==0?0:(_done/_total).clamp(0.0,1.0).toDouble()),
      const SizedBox(height:12),Row(children:[_stat('Tasks done','$_done/$_total'),_stat('Planned hours',((plan['planned_minutes'] as num? ?? 0)/60).toStringAsFixed(1)),_stat('Studied hours',(_actual/3600).toStringAsFixed(1))]),
      if('${plan['generation_notice']??''}'.isNotEmpty)_panel('Generation status',Text('${plan['generation_notice']}')),
      _panel('Expected outcome',Text('${plan['outcome']??''}\n${plan['scope_note']??''}')),
      if(_matches.isNotEmpty)_panel('Related opportunities',Column(children:[
        for(final event in _matches)ListTile(contentPadding:EdgeInsets.zero,title:Text(event.title),subtitle:Text('Matches your ${label(g)} learning domain · ${event.categoryLabel}'),trailing:const Icon(Icons.chevron_right),onTap:()=>context.push('/event/${event.id}',extra:event))
      ])),
      _panel('Learning phases',Column(children:[for(final p in rows(plan['phases']))ListTile(contentPadding:EdgeInsets.zero,title:Text('${p['topic']}'),subtitle:Text('${p['objective']}'))])),
      if(status=='draft')FilledButton(onPressed:_busy||_offline?null:()=>_status('active'),child:const Text('Approve and activate goal')),
      if(status=='active'||status=='paused')...[
        OutlinedButton(onPressed:_busy||_offline?null:()=>_adjustSchedule(g),child:const Text('Adjust study schedule')),
        OutlinedButton(onPressed:_busy||_offline?null:()=>_status(status=='paused'?'active':'paused'),child:Text(status=='paused'?'Resume goal':'Pause goal')),
        FilledButton(onPressed:_busy||_offline||_done!=_total?null:()=>_status('completed'),child:const Text('Complete goal')),
      ],
      if(status=='completed')const ListTile(leading:Icon(Icons.celebration_outlined),title:Text('Goal completed'),subtitle:Text('Saved in your private history.')),
      TextButton.icon(onPressed:_busy||_offline?null:_delete,icon:const Icon(Icons.delete_outline),label:const Text('Delete goal')),
    ]);
  }
  Future<void> _adjustSchedule(Json g) async {
    final days=TextEditingController(text:'${g['duration']}'),minutes=TextEditingController(text:'${g['daily_minutes']}');
    final approved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Adjust study schedule'),content:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('Days with study history will stay unchanged. Shortening cannot remove days with progress or resources.'),
      TextField(controller:days,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Duration (4–365 days)')),
      TextField(controller:minutes,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Minutes per study day (15–720)')),
    ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Preview'))]));
    final d=int.tryParse(days.text),m=int.tryParse(minutes.text);days.dispose();minutes.dispose();
    if(approved!=true||!_sameUser)return;
    if(d==null||m==null||d<4||d>365||m<15||m>720){_alert('Enter a valid duration and daily study time.');return;}
    final id=g['id'] as String;
    try{
      final preview=await ref.read(apiProvider).goalSchedule(id,d,m);
      if(!_sameUser)return;
      final ok=await _confirm('Apply revised schedule?','${preview['days']} days · ${preview['planned_minutes']} planned minutes. Added days: ${preview['added_days']}. Removed days: ${preview['removed_days']}. Prior recorded work is preserved.');
      if(ok&&_sameUser)await _mutate(()async{await ref.read(apiProvider).goalSchedule(id,d,m,token:preview['token'] as String);_day=1;});
    }catch(e){_alert(e.toString());}
  }
  Future<void> _uploadFile() async {
    final id=_selected;
    if(id==null||_offline||_busy)return;
    try{
      final picked=await _fileChannel.invokeMapMethod<String,dynamic>('pick');
      if(picked==null||!_sameUser||id!=_selected)return;
      if(!await _confirm('Save private attachment?','This file is stored in your private goal, not sent to an AI provider. Only upload documents you have permission to store.'))return;
      if(!_sameUser||id!=_selected)return;
      await _mutate(()async{await ref.read(apiProvider).goalFile(id,'add',name:picked['name'] as String,mime:picked['mime'] as String,content:base64Encode(picked['bytes'] as List<int>));});
    }catch(_){_alert('Could not attach file. Use a PDF, PNG or JPEG up to 2 MB.');}
  }
  Future<void> _downloadFile(Json file) async {
    final id=_selected;
    if(id==null||_offline||_busy)return;
    if(!await _confirm('Export private attachment?','Choose a location you trust. A copy outside the app will not be deleted when the goal is deleted.'))return;
    if(!_sameUser||id!=_selected)return;
    try{
      final data=await ref.read(apiProvider).goalFile(id,'download',id:file['id'] as String);
      if(!_sameUser||id!=_selected)return;
      await _fileChannel.invokeMethod<bool>('save',{'name':data['name'],'mime':data['mime'],'bytes':base64Decode((data['content'] as String).replaceAll(RegExp(r'\s'),''))});
    }catch(_){_alert('Could not export this attachment.');}
  }
  Future<void> _deleteFile(Json file) async {
    final id=_selected;
    if(id==null||!await _confirm('Delete attachment?','The private copy will be permanently removed.'))return;
    if(_sameUser&&id==_selected)await _mutate(()async{await ref.read(apiProvider).goalFile(id,'delete',id:file['id'] as String);});
  }
  Future<void> _editTask(int day,int task,Json previous,{required bool isProject})async{
    String state=previous['state'] as String? ?? 'not_started';
    String? date=previous['date'] as String?;
    final notes=TextEditingController(text:previous['note'] as String? ?? '');
    final save=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(title:const Text('Task progress'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      for(final v in ['not_started','in_progress','completed',if(!isProject)'skipped','rescheduled'])ListTile(dense:true,leading:Icon(state==v?Icons.radio_button_checked:Icons.radio_button_unchecked),title:Text(v.replaceAll('_',' ')),onTap:()=>local(()=>state=v)),
      if(state=='rescheduled')TextButton(onPressed:()async{final picked=await showDatePicker(context:ctx,initialDate:DateTime.now(),firstDate:DateTime.now().subtract(const Duration(days:365)),lastDate:DateTime.now().add(const Duration(days:730)));if(picked!=null)local(()=>date=goalDate(picked));},child:Text(date??'Choose new date')),
      TextField(controller:notes,maxLength:4000,maxLines:3,decoration:const InputDecoration(labelText:'Private notes')),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:state=='rescheduled'&&date==null?null:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
    final note=notes.text;notes.dispose();
    if(save==true&&mounted)await _mutate(()=>ref.read(apiProvider).goalTask(_selected!,day,task,state,date:date,note:note));
  }
  Future<void> _timer(int day,int task,String action,{int seconds=0})=>_mutate(()async{
    await ref.read(apiProvider).goalTimer(_selected!,day,task,action,seconds:seconds);
    if(action=='start')_breakNotified=false;
  });
  Future<void> _manual(int day,int task)async{
    final c=TextEditingController();
    final minutes=await showDialog<int>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Log study minutes'),content:TextField(controller:c,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Minutes (1–1440)')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,int.tryParse(c.text)),child:const Text('Log'))]));
    c.dispose();if(minutes!=null&&minutes>=1&&minutes<=1440&&mounted)await _timer(day,task,'manual',seconds:minutes*60);
  }
  String _taskState(int day,int index,String scheduled){
    final progress=_taskProgress(day,index);
    final state=progress['state'] as String? ?? 'not_started';
    final date=progress['date'] as String? ?? scheduled;
    if(!['completed','skipped'].contains(state)&&date.compareTo(goalDate(DateTime.now()))<0)return 'overdue';
    return state.replaceAll('_',' ');
  }
  Widget _daily(Json g){
    if(_days.isEmpty)return const Text('No scheduled days.');
    final selected=_days[(_day-1).clamp(0,_days.length-1).toInt()];
    final number=selected['day_number'] as int,tasks=rows(selected['tasks']),running=_running;
    final canEdit=!_offline&&!_busy&&['active','paused'].contains(g['status']);
    final canTime=canEdit&&g['status']=='active';
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children:[IconButton(onPressed:_day>1?()=>setState(()=>_day--):null,icon:const Icon(Icons.chevron_left)),Expanded(child:DropdownButton<int>(isExpanded:true,value:number,items:_days.map((d)=>DropdownMenuItem<int>(value:d['day_number'] as int,child:Text('Day ${d['day_number']} · ${d['date']}'))).toList(),onChanged:(v)=>setState(()=>_day=v??1))),IconButton(onPressed:_day<_days.length?()=>setState(()=>_day++):null,icon:const Icon(Icons.chevron_right))]),
      Text('${selected['topic']}',style:Theme.of(context).textTheme.headlineSmall),
      Text('${selected['learning_objective']} · ${selected['total_minutes']} minutes'),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Pomodoro reminder (25 minutes)'),value:_pomodoro,onChanged:(v)=>setState(()=>_pomodoro=v)),
      if(running!=null)_panel('Current study timer',Column(children:[
        Text('Day ${running['day_number']} · Task ${(running['task_index'] as int)+1}'),
        Text('${_elapsed(running)~/60}m ${_elapsed(running)%60}s',style:Theme.of(context).textTheme.headlineMedium),
        Wrap(spacing:8,children:[OutlinedButton(onPressed:canTime?()=>_timer(running['day_number'] as int,running['task_index'] as int,running['running_since']==null?'resume':'pause'):null,child:Text(running['running_since']==null?'Resume':'Pause')),FilledButton(onPressed:canTime?()=>_timer(running['day_number'] as int,running['task_index'] as int,'stop'):null,child:const Text('Stop'))])
      ])),
      for(int i=0;i<tasks.length;i++)_panel('${i+1}. ${tasks[i]['title']}',Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('${tasks[i]['duration_minutes']} min · ${_taskState(number,i,selected['date'] as String)}'),
        if(_taskProgress(number,i)['date']!=null)Text('Rescheduled: ${_taskProgress(number,i)['date']}'),
        if(_taskProgress(number,i)['note']!=null)Text('${_taskProgress(number,i)['note']}'),
        for(final r in rows(object(g['plan'])['resources']).where((r)=>(tasks[i]['resource_ids'] as List? ?? []).contains(r['id'])))
          TextButton(onPressed:()=>_open('${r['url']}'),child:Text('${r['title']}')),
        Wrap(spacing:8,children:[
          OutlinedButton(onPressed:canEdit?()=>_editTask(number,i,_taskProgress(number,i),isProject:tasks[i]['type']=='project'):null,child:const Text('Task status')),
          if(canTime&&running==null)TextButton(onPressed:()=>_timer(number,i,'start'),child:const Text('Start timer')),
          if(canTime)TextButton(onPressed:()=>_manual(number,i),child:const Text('Log time')),
        ])
      ])),
      if(tasks.isEmpty)const Text('Rest day — no required tasks. All other days remain available.'),
    ]);
  }
  Widget _roadmap()=>Column(children:[
    TextField(decoration:const InputDecoration(labelText:'Search topics',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>_search=v.toLowerCase())),
    for(final d in _days.where((d)=>'${d['topic']} ${d['learning_objective']}'.toLowerCase().contains(_search)))
      ListTile(title:Text('Day ${d['day_number']} · ${d['topic']}'),subtitle:Text('${d['date']} · ${d['total_minutes']} min'),trailing:const Icon(Icons.chevron_right),onTap:()=>setState((){_day=d['day_number'] as int;_tab=1;})),
  ]);
  Future<void> _addResource()async{
    final title=TextEditingController(),url=TextEditingController(),notes=TextEditingController();
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Add private resource'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:title,maxLength:150,decoration:const InputDecoration(labelText:'Title')),
      TextField(controller:url,maxLength:2000,decoration:const InputDecoration(labelText:'HTTPS URL')),
      TextField(controller:notes,maxLength:4000,maxLines:3,decoration:const InputDecoration(labelText:'Notes or course modules')),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Add'))]));
    final data={'title':title.text,'url':url.text,'kind':'owned','notes':notes.text,'day_number':_day};
    title.dispose();url.dispose();notes.dispose();
    if(yes==true&&mounted)await _mutate(()async{await ref.read(apiProvider).goalResource(_selected!,'add',data:data);});
  }
  Widget _resources(Json g){
    final plan=object(g['plan']),preferences=object(g['preferences']);
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if('${preferences['course']??''}'.isNotEmpty)_panel('Your existing course',Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('${preferences['course']} · ${preferences['course_platform']??''}'),Text('${preferences['course_modules']??''}'),
        if('${preferences['course_url']??''}'.isNotEmpty)TextButton(onPressed:()=>_open('${preferences['course_url']}'),child:const Text('Open course')),
      ])),
      _panel('Verified learning resources',Column(children:[
        if(rows(plan['resources']).isEmpty)const Text('No matching verified resources are available. Add a resource you own.'),
        for(final r in rows(plan['resources']))ListTile(contentPadding:EdgeInsets.zero,title:Text('${r['title']}'),subtitle:Text('${r['instructor']} · ${r['paid']==true?'Paid':'Free'} · Verified ${r['verified_at']}'),trailing:const Icon(Icons.open_in_new),onTap:()=>_open('${r['url']}')),
      ])),
      _panel('Private attachments',Column(children:[
        const Text('PDF, PNG or JPEG · 2 MB each · 10 MB total. Files are not analyzed or sent to AI automatically.'),
        OutlinedButton.icon(onPressed:_offline||_busy?null:_uploadFile,icon:const Icon(Icons.attach_file),label:const Text('Attach file')),
        for(final f in _files)ListTile(title:Text('${f['name']}'),subtitle:Text('${f['size']} bytes'),onTap:_offline||_busy?null:()=>_downloadFile(f),trailing:IconButton(tooltip:'Delete attachment',onPressed:_offline||_busy?null:()=>_deleteFile(f),icon:const Icon(Icons.delete_outline))),
      ])),
      OutlinedButton.icon(onPressed:_offline||_busy?null:_addResource,icon:const Icon(Icons.add),label:const Text('Add personal resource')),
      for(final r in rows(_activity['resources']))_panel('${r['title']}',Column(children:[
        Text('${r['notes']}'),Text('Assigned to day ${r['day_number']??'Any'} · user supplied'),
        Wrap(children:[TextButton(onPressed:()=>_open('${r['url']}'),child:const Text('Open')),TextButton(onPressed:_offline||_busy?null:()=>_mutate(()async{await ref.read(apiProvider).goalResource(_selected!,'complete',resourceId:r['id'] as String,data:{'completed':r['completed']!=true});}),child:Text(r['completed']==true?'Reopen':'Mark complete')),TextButton(onPressed:_offline||_busy?null:()=>_mutate(()async{await ref.read(apiProvider).goalResource(_selected!,'delete',resourceId:r['id'] as String);}),child:const Text('Remove'))])
      ])),
    ]);
  }
  Future<void> _askTutor(String feature) async {
    final id=_selected;
    if(id==null||_offline||_busy)return;
    final controller=TextEditingController();
    final approved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(feature=='quiz'?'Create a practice quiz':feature=='course_analysis'?'Analyze curriculum':'Ask the learning assistant'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Only the selected domain and the text you enter will be sent to the configured AI provider. Do not enter personal information, credentials or copyrighted course content.'),
        TextField(controller:controller,maxLength:2000,maxLines:5,decoration:InputDecoration(labelText:feature=='course_analysis'?'Your own summary of course modules':'Concept or question')),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Send to AI'))]));
    final question=controller.text.trim();controller.dispose();
    if(approved!=true||question.isEmpty||!_sameUser||id!=_selected)return;
    final key=goalRequestKey();
    await _mutate(()async{await ref.read(apiProvider).goalAi(id,key,feature,question);});
  }
  Future<void> _takeQuiz(Json entry) async {
    final id=_selected;if(id==null||_offline||_busy)return;
    final questions=rows(object(entry['result'])['questions']);
    final answers=List<int>.filled(questions.length,-1);
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(
      title:const Text('Practice quiz'),content:SizedBox(width:420,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        for(int i=0;i<questions.length;i++)...[
          Text('${i+1}. ${questions[i]['question']}',style:Theme.of(ctx).textTheme.titleMedium),
          for(int j=0;j<(questions[i]['choices'] as List).length;j++)ListTile(
            dense:true,leading:Icon(answers[i]==j?Icons.radio_button_checked:Icons.radio_button_unchecked),title:Text('${(questions[i]['choices'] as List)[j]}'),onTap:()=>local(()=>answers[i]=j)),
        ]
      ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:answers.contains(-1)?null:()=>Navigator.pop(ctx,true),child:const Text('Submit'))])));
    if(ok!=true||!_sameUser||id!=_selected)return;
    await _mutate(()async{
      final score=await ref.read(apiProvider).goalAiHistory(id,'grade',itemId:entry['id'] as String,answers:answers);
      _alert('Quiz score: ${score['score']}/${score['total']}');
    });
  }
  Widget _tutor(Json g) {
    final allowed=ref.read(userProvider).isPremium&&_privacy['adult_confirmed']==true&&_privacy['personalization']==true&&['active','paused'].contains(g['status'])&&!_busy&&!_offline;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      _panel('AI learning assistant',Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Pro · external AI is optional and usage-limited. Enable AI privacy consent to send your own questions.'),
        Wrap(spacing:8,children:[
          FilledButton(onPressed:allowed?()=>_askTutor('assistant'):null,child:const Text('Ask tutor')),
          OutlinedButton(onPressed:allowed?()=>_askTutor('quiz'):null,child:const Text('Generate quiz')),
          OutlinedButton(onPressed:allowed?()=>_askTutor('course_analysis'):null,child:const Text('Analyze curriculum')),
        ]),
      ])),
      if(_aiHistory.isNotEmpty)TextButton(onPressed:_offline||_busy?null:()async{
        final id=_selected;
        if(id!=null&&await _confirm('Clear AI history?','Your assistant conversations and quiz results for this goal will be removed.')&&_sameUser&&id==_selected)await _mutate(()async{await ref.read(apiProvider).goalAiHistory(id,'clear');});
      },child:const Text('Clear AI history')),
      for(final entry in _aiHistory)_panel('${entry['question']}',Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(entry['feature']!='quiz')SelectableText('${object(entry['result'])['answer']??''}'),
        if(entry['feature']=='quiz')...[
          Text(entry['score']==null?'Not attempted':'Score: ${entry['score']}/${entry['total']}'),
          OutlinedButton(onPressed:_offline||_busy?null:()=>_takeQuiz(entry),child:const Text('Take quiz')),
          if(entry['score']!=null)for(final q in rows(object(entry['result'])['questions']))ListTile(title:Text('${q['question']}'),subtitle:Text('Answer: ${(q['choices'] as List)[q['correct'] as int]}\n${q['explanation']}')),
        ],
      ])),
    ]);
  }
  int _studySince(DateTime since)=>rows(_activity['sessions']).where((s){final d=DateTime.tryParse('${s['created_at']}');return d!=null&&!d.toLocal().isBefore(since);}).fold<int>(0,(sum,s)=>sum+_elapsed(s));
  int get _streak {
    final dates=rows(_activity['sessions']).where((s)=>_elapsed(s)>0).map((s)=>DateTime.tryParse('${s['created_at']}')?.toLocal()).whereType<DateTime>().map(goalDate).toSet();
    var day=DateTime.now();if(!dates.contains(goalDate(day)))day=day.subtract(const Duration(days:1));
    var count=0;while(dates.contains(goalDate(day))){count++;day=DateTime(day.year,day.month,day.day-1);}return count;
  }
  Widget _analytics()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    _panel('Progress',Column(children:[LinearProgressIndicator(value:_total==0?0:(_done/_total).clamp(0.0,1.0).toDouble()),const SizedBox(height:12),Text('$_done of $_total tasks completed or skipped'),Text('${(_actual/3600).toStringAsFixed(1)} total study hours')])),
    _panel('Study activity',Column(children:[
      Row(children:[_stat('7-day hours',(_studySince(DateTime.now().subtract(const Duration(days:7)))/3600).toStringAsFixed(1)),_stat('30-day hours',(_studySince(DateTime.now().subtract(const Duration(days:30)))/3600).toStringAsFixed(1)),_stat('Streak','$_streak days')]),
      const SizedBox(height:12),
      for(final day in List.generate(7,(i)=>DateTime.now().subtract(Duration(days:6-i))))Builder(builder:(context){
        final seconds=rows(_activity['sessions']).where((s){final d=DateTime.tryParse('${s['created_at']}');return d!=null&&goalDate(d.toLocal())==goalDate(day);}).fold<int>(0,(sum,s)=>sum+_elapsed(s));
        final target=(_goal?['daily_minutes'] as num? ?? 60)*60;
        return Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[SizedBox(width:95,child:Text(goalDate(day))),Expanded(child:LinearProgressIndicator(value:(seconds/target).clamp(0,1).toDouble())),const SizedBox(width:8),Text('${seconds~/60} min')]));
      }),
    ])),
    for(final s in rows(_activity['sessions']))ListTile(title:Text('Day ${s['day_number']} · Task ${(s['task_index'] as int)+1}'),subtitle:Text('${s['created_at']}'),trailing:Text('${_elapsed(s)~/60} min')),
  ]);
  @override
  Widget build(BuildContext context){
    final g=_goal; final hasGoal=_goals.any((x)=>x['status']!='completed');
    return Scaffold(appBar:AppBar(title:const Text('My Goals'),actions:[
      IconButton(tooltip:'AI privacy',onPressed:_busy||_offline?null:_privacyDialog,icon:const Icon(Icons.privacy_tip_outlined)),
      IconButton(tooltip:'Export learning data',onPressed:_goals.isEmpty?null:_export,icon:const Icon(Icons.download_outlined)),
      IconButton(tooltip:'Refresh',onPressed:_busy?null:()=>_load(),icon:const Icon(Icons.refresh)),
    ]),body:_loading?const Center(child:CircularProgressIndicator()):RefreshIndicator(onRefresh:()=>_load(),child:ListView(padding:const EdgeInsets.all(16),physics:const AlwaysScrollableScrollPhysics(),children:[
      if(_busy)const LinearProgressIndicator(),
      if(_error!=null)Card(child:Padding(padding:const EdgeInsets.all(12),child:Text(_error!))),
      if(!hasGoal)FilledButton.icon(onPressed:_offline||_busy?null:_create,icon:const Icon(Icons.add),label:const Text('Create goal')),
      if(_goals.isNotEmpty)DropdownButton<String>(isExpanded:true,value:_selected,items:_goals.map((x)=>DropdownMenuItem<String>(value:x['id'] as String,child:Text('${label(x)} · ${x['status']}',overflow:TextOverflow.ellipsis))).toList(),onChanged:_offline||_busy?null:(v){setState((){_selected=v;_day=1;_tab=0;});_load(selected:v);}),
      if(g==null)const Padding(padding:EdgeInsets.symmetric(vertical:40),child:Center(child:Text('Build a study plan for a domain you want to master.'))),
      if(g!=null)...[
        SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:List.generate(7,(i)=>Padding(padding:const EdgeInsets.only(right:6),child:ChoiceChip(label:Text(['Overview','Today','Roadmap','Resources','Calendar','Analytics','AI Tutor'][i]),selected:_tab==i,onSelected:(_)=>setState((){_tab=i;if(i==1){final today=goalDate(DateTime.now());final match=_days.where((d)=>d['date']==today);if(match.isNotEmpty)_day=match.first['day_number'] as int;}})))))),
        const SizedBox(height:12),
        if(_tab==0)_overview(g),
        if(_tab==1)_daily(g),
        if(_tab==2)_roadmap(),
        if(_tab==3)_resources(g),
        if(_tab==4)Wrap(spacing:6,runSpacing:6,children:_days.map((d)=>ActionChip(label:Text('${d['date']} · D${d['day_number']}'),onPressed:()=>setState((){_day=d['day_number'] as int;_tab=1;}))).toList()),
        if(_tab==5)_analytics(),
        if(_tab==6)_tutor(g),
      ],
      if(_goals.any((x)=>x['status']=='completed'))const Padding(padding:EdgeInsets.only(top:16),child:Text('Completed goals are listed in your private history above.')),
    ])));
  }
}
