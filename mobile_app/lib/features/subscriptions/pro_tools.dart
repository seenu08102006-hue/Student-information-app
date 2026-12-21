import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../screens/paged_list.dart';
import 'entitlement_service.dart';

Future<void> proUpgrade(BuildContext context,String benefit) async {
  final upgrade=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
    title:const Text('Student Pro'),content:Text('$benefit is available with Student Pro. Your existing Free features remain available.'),
    actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Continue with Free')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('View Pro benefits'))],
  ));
  if(upgrade==true&&context.mounted)context.push('/premium');
}

Future<void> openLearningReport(BuildContext context,WidgetRef ref) async {
  final owner=ref.read(sessionProvider).user?.id;
  final service=ref.read(entitlementServiceProvider);
  await service.refreshEntitlements();
  if(!context.mounted||owner!=ref.read(sessionProvider).user?.id)return;
  if(!service.canAccess('learning_reports')){
    if(service.error!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(service.error!)));return;}
    await proUpgrade(context,'Weekly and monthly learning reports');return;
  }
  await showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(_)=>const LearningReportSheet());
}

class LearningReportSheet extends ConsumerStatefulWidget {
  const LearningReportSheet({super.key});
  @override
  ConsumerState<LearningReportSheet> createState()=>_LearningReportSheetState();
}
class _LearningReportSheetState extends ConsumerState<LearningReportSheet>{
  int _days=7;
  Map<String,dynamic>? _data;
  String? _error;
  bool _busy=false;
  @override
  void initState(){super.initState();_load();}
  Future<void> _load() async{
    final user=ref.read(sessionProvider).user?.id;
    setState((){_busy=true;_error=null;_data=null;});
    try{
      final data=await ref.read(apiProvider).learningReport(_days);
      if(mounted&&ref.read(sessionProvider).user?.id==user)setState(()=>_data=data);
    }on ApiException catch(e){if(mounted)setState(()=>_error=e.message);}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  String _mins(Object? seconds)=>'${((seconds as num? ??0)/60).round()} min';
  List<Map<String,dynamic>> get _rows=>(_data?['days'] as List? ?? []).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
  Future<void> _export() async{
    // Refresh through the restricted RPC before exporting the formatted report.
    final owner=ref.read(sessionProvider).user?.id;
    final data=await ref.read(apiProvider).learningReport(_days);
    if(!mounted||owner!=ref.read(sessionProvider).user?.id)return;
    final rows=(data['days'] as List).cast<Map>();
    final text=StringBuffer('StudentSphere • $_days-day learning report (UTC)\n')
      ..writeln('Study time: ${_mins(data['total_seconds'])}')
      ..writeln('Active days: ${data['active_days']} / $_days')
      ..writeln('Sessions: ${data['sessions']}');
    for(final r in rows){text.writeln('${r['date']}: ${_mins(r['seconds'])}');}
    try{await const MethodChannel('studentsphere/share').invokeMethod<void>('share',text.toString());}
    on PlatformException{await Clipboard.setData(ClipboardData(text:text.toString()));}
    on MissingPluginException{await Clipboard.setData(ClipboardData(text:text.toString()));}
  }
  @override
  Widget build(BuildContext context)=>SafeArea(child:FractionallySizedBox(heightFactor:.88,child:ListView(
    padding:const EdgeInsets.all(20),children:[
      Text('Learning report',style:Theme.of(context).textTheme.headlineSmall),
      const Text('Completed study sessions across your goals · UTC'),
      const SizedBox(height:12),
      SegmentedButton<int>(segments:const [ButtonSegment(value:7,label:Text('7 days')),ButtonSegment(value:30,label:Text('30 days'))],
        selected:{_days},onSelectionChanged:_busy?null:(v){setState(()=>_days=v.first);_load();}),
      if(_busy)const LinearProgressIndicator(),
      if(_error!=null)...[Text(_error!),TextButton(onPressed:_load,child:const Text('Retry'))],
      if(_data!=null)...[
        const SizedBox(height:20),
        Text(_mins(_data!['total_seconds']),style:Theme.of(context).textTheme.headlineMedium),
        Text('${_data!['active_days']} active days · ${_data!['sessions']} sessions'),
        Text('Average active day: ${_mins(_data!['average_active_seconds'])}'),
        Text('Longest day: ${_mins(_data!['longest_day_seconds'])}'),
        const SizedBox(height:16),
        for(final item in _rows)Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[
          SizedBox(width:105,child:Text('${item['date']}')),
          Expanded(child:LinearProgressIndicator(value:((item['seconds'] as num)/((_data!['longest_day_seconds'] as num? ?? 0)+1)).clamp(0,1).toDouble())),
          const SizedBox(width:8),Text(_mins(item['seconds'])),
        ])),
        OutlinedButton.icon(onPressed:()async{try{await _export();}on ApiException catch(e){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.message)));}},icon:const Icon(Icons.share_outlined),label:const Text('Share formatted report')),
      ],
    ],
  )));
}

Future<void> openOpportunityTracking(BuildContext context,WidgetRef ref,Event event) async {
  final user=ref.read(sessionProvider).user?.id;
  try{
    final data=await ref.read(apiProvider).opportunityTracking(event.id);
    if(!context.mounted||user!=ref.read(sessionProvider).user?.id)return;
    if(data['can_track']!=true&&data['can_remind']!=true){
      if(data['status']!=null) {
        await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Saved tracking'),content:Text('Status: ${data['status']}\nYour tracking history is retained. Renew Pro to edit it.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
      }else{await proUpgrade(context,'Opportunity tracking and custom deadline reminders');}
      return;
    }
    var state=data['status'] as String? ?? 'interested';
    final offsets=Set<int>.from(data['offsets'] as List? ?? []);
    final futureDeadline=(DateTime.tryParse(event.deadline??'')?.isAfter(DateTime.now())??false);
    final save=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('Track opportunity'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(data['can_track']==true)DropdownButton<String>(isExpanded:true,value:state,items:[for(final s in ['interested','applied','interview','accepted','declined','withdrawn'])DropdownMenuItem(value:s,child:Text(s))],onChanged:(v)=>setLocal(()=>state=v!)),
        if(data['can_remind']==true)...[
          const Text('Deadline reminders (choose up to 3)'),
          if(!futureDeadline)const Text('No upcoming deadline is available.'),
          for(final entry in const {60:'1 hour',360:'6 hours',1440:'1 day',2880:'2 days',10080:'1 week'}.entries)
            CheckboxListTile(contentPadding:EdgeInsets.zero,title:Text(entry.value),value:offsets.contains(entry.key),onChanged:!futureDeadline?null:(v)=>setLocal((){if(v==true&&offsets.length<3){offsets.add(entry.key);}else if(v==false){offsets.remove(entry.key);}})),
          const Text('Delivery is best effort when the device is online; enable opportunity notifications.'),
        ],
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))],
    )));
    if(save!=true||!context.mounted||user!=ref.read(sessionProvider).user?.id)return;
    await ref.read(apiProvider).setOpportunityTracking(event.id,status:data['can_track']==true?state:null,offsets:data['can_remind']==true?(futureDeadline?offsets.toList():<int>[]):null);
    if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Tracking saved.')));
  }on ApiException catch(e){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.message)));}
}

Future<void> openAdvancedFilters(BuildContext context,WidgetRef ref) async {
  final service=ref.read(entitlementServiceProvider);
  final owner=ref.read(sessionProvider).user?.id;
  await service.refreshEntitlements();
  if(!context.mounted||owner!=ref.read(sessionProvider).user?.id)return;
  if(!service.canAccess('advanced_filtering')){
    if(service.error!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(service.error!)));return;}
    await proUpgrade(context,'Advanced personalized opportunity filters');return;
  }
  await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>const AdvancedFiltersScreen()));
}
class AdvancedFiltersScreen extends ConsumerStatefulWidget{
  const AdvancedFiltersScreen({super.key});
  @override
  ConsumerState<AdvancedFiltersScreen> createState()=>_AdvancedFiltersScreenState();
}
class _AdvancedFiltersScreenState extends ConsumerState<AdvancedFiltersScreen>{
  int _days=30;
  bool _match=true,_verified=false;
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Personalized filters')),
    body:Column(children:[
      Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Upcoming deadline within'),
        SegmentedButton<int>(segments:const [ButtonSegment(value:7,label:Text('7d')),ButtonSegment(value:14,label:Text('14d')),ButtonSegment(value:30,label:Text('30d')),ButtonSegment(value:90,label:Text('90d'))],
          selected:{_days},onSelectionChanged:(v)=>setState(()=>_days=v.first)),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Match my study domains and interests'),value:_match,onChanged:(v)=>setState(()=>_match=v)),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Verified sources only'),subtitle:const Text('Source verification is not an endorsement.'),value:_verified,onChanged:(v)=>setState(()=>_verified=v)),
      ])),
      Expanded(child:PagedEventList(key:ValueKey('$_days/$_match/$_verified'),loader:(page)=>ref.read(apiProvider).proOpportunities(days:_days,match:_match,verified:_verified,page:page),
        emptyTitle:'No matching deadlines',emptyMessage:'Choose a wider date window or fewer filters.')),
    ]));
}

Future<void> openNotificationPreferences(BuildContext context,WidgetRef ref) async {
  final owner=ref.read(sessionProvider).user?.id;
  try{
    final api=ref.read(apiProvider);
    final data=await api.notificationPreferences();
    if(!context.mounted||owner!=ref.read(sessionProvider).user?.id)return;
    if(data['can_edit']!=true){await proUpgrade(context,'Advanced notification preferences');return;}
    final taxonomy=await api.taxonomy();
    if(!context.mounted||owner!=ref.read(sessionProvider).user?.id)return;
    final categories=Set<String>.from(data['categories'] as List? ?? []);
    var verified=data['verified_only']==true;
    final save=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(
      title:const Text('Notification preferences'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Choose categories for new match alerts. Select none to receive every matching category. Your feed does not change.'),
        for(final c in taxonomy.categories)CheckboxListTile(contentPadding:EdgeInsets.zero,title:Text(c.label),value:categories.contains(c.key),onChanged:(v)=>local(()=>v==true?categories.add(c.key):categories.remove(c.key))),
        SwitchListTile(title:const Text('Verified sources only'),value:verified,onChanged:(v)=>local(()=>verified=v)),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))],
    )));
    if(save==true&&context.mounted&&owner==ref.read(sessionProvider).user?.id){
      await api.setNotificationPreferences(categories.toList(),verified);
      if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Notification preferences saved.')));
    }
  }on ApiException catch(e){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.message)));}
}

Future<void> exportOpportunityCalendar(BuildContext context,WidgetRef ref,Event event) async {
  final owner=ref.read(sessionProvider).user?.id;
  final service=ref.read(entitlementServiceProvider);
  await service.refreshEntitlements();
  if(!context.mounted||owner!=ref.read(sessionProvider).user?.id)return;
  if(!service.canAccess('calendar_export')){
    if(service.error!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(service.error!)));return;}
    await proUpgrade(context,'External calendar export');return;
  }
  try{
    final item=await ref.read(apiProvider).calendarExport(event.id);
    if(!context.mounted||owner!=ref.read(sessionProvider).user?.id)return;
    final date=DateTime.parse(item['when'] as String);
    await const MethodChannel('studentsphere/calendar').invokeMethod<void>('insert',{
      'title':item['title'],'start':date.millisecondsSinceEpoch,'deadline':item['is_deadline']==true,
    });
  }on ApiException catch(e){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.message)));}
  catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No calendar application is available.')));}
}
