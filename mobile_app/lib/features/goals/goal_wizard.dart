import 'dart:math';
import 'package:flutter/material.dart';

const goalDomains = <String, String>{
  'ai':'Artificial Intelligence', 'ml':'Machine Learning', 'deep_learning':'Deep Learning',
  'generative_ai':'Generative AI', 'agentic_ai':'Agentic AI', 'data_science':'Data Science',
  'web':'Web Development', 'flutter':'Android Development', 'cybersecurity':'Cybersecurity',
  'cloud':'Cloud Computing', 'devops':'DevOps', 'mlops':'MLOps', 'software':'Software Engineering',
  'dsa':'Data Structures and Algorithms', 'python':'Python Programming', 'java':'Java Programming',
  'design':'UI/UX Design', 'management':'Business and Management', 'research':'Academic Research',
  'custom':'Custom domain',
};

String goalDate(DateTime date) => '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
String goalRequestKey() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
}

class GoalWizard extends StatefulWidget {
  const GoalWizard({super.key, required this.onGenerate, required this.aiAllowed});
  final Future<void> Function(Map<String,dynamic>, String, bool) onGenerate;
  final bool aiAllowed;
  @override
  State<GoalWizard> createState() => _GoalWizardState();
}

class _GoalWizardState extends State<GoalWizard> {
  int _step = 0;
  String? _domain;
  String _query = '', _level = 'beginner', _preference='free';
  bool _busy=false, _ai=false;
  String? _error;
  String? _key;
  DateTime _start=DateTime.now();
  final _rest=<int>{};
  final _custom=TextEditingController(), _objective=TextEditingController(),
    _learned=TextEditingController(), _duration=TextEditingController(text:'30'),
    _minutes=TextEditingController(text:'60'), _weekend=TextEditingController(text:'60'),
    _language=TextEditingController(text:'English'), _schedule=TextEditingController(),
    _reminder=TextEditingController(), _course=TextEditingController(), _url=TextEditingController(),
    _modules=TextEditingController(), _platform=TextEditingController(), _teacher=TextEditingController(),
    _courseDuration=TextEditingController(), _completed=TextEditingController(), _budget=TextEditingController(text:'0');

  @override
  void dispose() {
    for (final c in [_custom,_objective,_learned,_duration,_minutes,_weekend,_language,_schedule,_reminder,_course,_url,_modules,_platform,_teacher,_courseDuration,_completed,_budget]) { c.dispose(); }
    super.dispose();
  }
  Widget field(String title, TextEditingController c, {int max=500, bool numeric=false, int lines=1}) =>
    Padding(padding:const EdgeInsets.only(top:12),child:TextField(controller:c,maxLength:max,maxLines:lines,onChanged:(_)=>setState((){}),
      keyboardType:numeric?TextInputType.number:TextInputType.text,decoration:InputDecoration(labelText:title,border:const OutlineInputBorder())));
  Widget choices(String selected, List<String> values, ValueChanged<String> onChange) =>
    Wrap(spacing:8,runSpacing:6,children:values.map((v)=>ChoiceChip(label:Text(v),selected:selected==v,onSelected:(_) => setState(()=>onChange(v)))).toList());

  bool _valid() {
    final d=int.tryParse(_duration.text), m=int.tryParse(_minutes.text), w=int.tryParse(_weekend.text);
    switch(_step) {
      case 0: return _domain!=null && (_domain!='custom'||(_custom.text.trim().isNotEmpty&&!RegExp(r'[,;/\n]').hasMatch(_custom.text)));
      case 1: return _objective.text.trim().isNotEmpty;
      case 3: return d!=null && d>=4 && d<=365;
      case 4: return m!=null&&m>=15&&m<=720&&w!=null&&w>=15&&w<=720&&_rest.length<7&&_language.text.trim().isNotEmpty&&(_reminder.text.isEmpty||RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(_reminder.text));
      case 5:
       final url=Uri.tryParse(_url.text);
       final budget=double.tryParse(_budget.text);
       return (_url.text.isEmpty||(url!=null&&url.scheme=='https'&&url.host.isNotEmpty&&url.userInfo.isEmpty))&&budget!=null&&budget.isFinite&&budget>=0&&budget<=1000000;
      default: return true;
    }
  }
  Future<void> _next() async {
    if(!_valid()) {setState(()=>_error='Check the required fields and allowed range.');return;}
    setState(()=>_error=null);
    if(_step<5){setState(()=>_step++);return;}
    setState(()=>_busy=true);
    _key??=goalRequestKey();
    try{
      await widget.onGenerate({
        'domain':_domain=='custom'?_custom.text.trim():_domain,
        'objective':_objective.text.trim(),'level':_level,'learned':_learned.text,
        'duration':int.parse(_duration.text),'start_date':goalDate(_start),
        'daily_minutes':int.parse(_minutes.text),'weekend_minutes':int.parse(_weekend.text),
        'rest_days':_rest.toList(),'language':_language.text,'schedule':_schedule.text,
        'reminder':_reminder.text,'resource_preference':_preference,'budget':double.parse(_budget.text),
        'course':_course.text,'course_url':_url.text,'course_modules':_modules.text,
        'course_platform':_platform.text,'instructor':_teacher.text,'course_duration':_courseDuration.text,
        'completed_modules':_completed.text,
      },_key!,_ai);
      if(mounted)Navigator.of(context).pop();
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override
  Widget build(BuildContext context) {
    final title=['Which domain do you want to master?','What do you want to achieve?','Your current knowledge','How many days?','Your study schedule','How would you like to learn?'][_step];
    final parsedDays=int.tryParse(_duration.text)??1;
    final end=_start.add(Duration(days:parsedDays.clamp(1,365).toInt()-1));
    return Scaffold(appBar:AppBar(title:const Text('Create goal')),body:SafeArea(child:Column(children:[
      LinearProgressIndicator(value:(_step+1)/6),
      Expanded(child:ListView(padding:const EdgeInsets.all(20),children:[
        Text('Step ${_step+1} of 6',style:Theme.of(context).textTheme.labelMedium),
        const SizedBox(height:8),Text(title,style:Theme.of(context).textTheme.headlineSmall),
        if(_error!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
        if(_step==0)...[
          const SizedBox(height:12), TextField(onChanged:(v)=>setState(()=>_query=v.toLowerCase()),decoration:const InputDecoration(labelText:'Search domains',prefixIcon:Icon(Icons.search))),
          Wrap(spacing:8,runSpacing:6,children:goalDomains.entries.where((e)=>e.value.toLowerCase().contains(_query)||e.key==_domain).map((e)=>ChoiceChip(label:Text(e.value),selected:_domain==e.key,onSelected:(_)=>setState(()=>_domain=e.key))).toList()),
          if(_domain=='custom')field('Your primary domain',_custom,max:80),
        ],
        if(_step==1)field('Learning objective',_objective,lines:4),
        if(_step==2)...[const SizedBox(height:12),choices(_level,['complete beginner','beginner','intermediate','advanced'],(v)=>_level=v),field('Concepts you already know (one per line)',_learned,max:1000,lines:4)],
        if(_step==3)...[
          const SizedBox(height:12),Wrap(spacing:8,children:[4,7,15,30,60,90,120,180,365].map((v)=>ChoiceChip(label:Text('$v days'),selected:_duration.text=='$v',onSelected:(_)=>setState(()=>_duration.text='$v'))).toList()),
          field('Custom duration (4–365 days)',_duration,max:3,numeric:true),
          ListTile(contentPadding:EdgeInsets.zero,title:Text('Start: ${goalDate(_start)}'),trailing:const Icon(Icons.calendar_month),onTap:()async{final date=await showDatePicker(context:context,initialDate:_start,firstDate:DateTime.now().subtract(const Duration(days:365)),lastDate:DateTime.now().add(const Duration(days:730)));if(date!=null&&mounted)setState(()=>_start=date);}),
          Text('Expected finish: ${goalDate(end)}'),
        ],
        if(_step==4)...[
          const SizedBox(height:12),Wrap(spacing:8,children:[15,30,60,120,180,240,300].map((v)=>ChoiceChip(label:Text('$v min'),selected:_minutes.text=='$v',onSelected:(_)=>setState((){_minutes.text='$v';_weekend.text='$v';}))).toList()),
          field('Weekday minutes (15–720)',_minutes,max:3,numeric:true),field('Weekend minutes (15–720)',_weekend,max:3,numeric:true),
          const Text('Optional rest days'),Wrap(spacing:6,children:List.generate(7,(i)=>FilterChip(label:Text(['Sun','Mon','Tue','Wed','Thu','Fri','Sat'][i]),selected:_rest.contains(i),onSelected:(v)=>setState((){if(v){_rest.add(i);}else{_rest.remove(i);}})))),
          field('Preferred session time / schedule',_schedule,max:200),field('Reminder time (HH:MM, optional)',_reminder,max:5),field('Learning language',_language,max:50),
        ],
        if(_step==5)...[
          const SizedBox(height:12), for(final e in {'owned':'I already have a course','free':'Completely free resources','paid':'Paid course recommendations','mixed':'Combine free and paid resources'}.entries)
            ListTile(contentPadding:EdgeInsets.zero,leading:Icon(_preference==e.key?Icons.radio_button_checked:Icons.radio_button_unchecked),title:Text(e.value),onTap:()=>setState(()=>_preference=e.key)),
          if(_preference=='owned'||_preference=='mixed')...[
            field('Course name',_course,max:200),field('Platform',_platform,max:100),field('Instructor/channel',_teacher,max:100),field('Official HTTPS course URL',_url,max:2000),field('Course duration',_courseDuration,max:100),field('Remaining curriculum (one module per line)',_modules,max:3000,lines:5),field('Completed modules (one per line)',_completed,max:1000,lines:3),
            const Text('Private course details stay in your account. Do not enter credentials or restricted lesson content.'),
          ],
          if(_preference=='paid'||_preference=='mixed')field('Maximum course budget (INR)',_budget,numeric:true,max:7),
          SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Use advanced AI if available'),subtitle:Text(widget.aiAllowed?'Uses your approved external processing preference.':'Pro and eligible external AI consent are required.'),value:_ai,onChanged:widget.aiAllowed?(v)=>setState(()=>_ai=v):null),
        ],

      ])),
      Padding(padding:const EdgeInsets.all(16),child:Row(children:[
        if(_step>0)TextButton(onPressed:_busy?null:()=>setState((){_step--;_error=null;}),child:const Text('Back')),
        Expanded(child:FilledButton(onPressed:_busy?null:_next,child:Text(_busy?'Preparing…':_step==5?'Prepare roadmap preview':'Continue'))),
      ])),
    ])));
  }
}
