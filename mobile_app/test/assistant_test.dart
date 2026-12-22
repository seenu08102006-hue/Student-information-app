import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/features/ai_assistant/assistant_models.dart';
import 'package:studentpulse/features/ai_assistant/assistant_screen.dart';
import 'package:studentpulse/features/ai_assistant/assistant_quiz.dart';
import 'package:studentpulse/features/ai_assistant/message_content.dart';

class _User extends SessionNotifier {
  @override
  SessionState build() => SessionState(ready:true,token:'fixture',user:User.fromJson({'id':'u1','name':'Fixture','email':'fixture@example.invalid','domains':[],'categories':[]}));
}
AiJson config({bool enabled=true,bool consent=true,int remaining=5}) => {
  'enabled':enabled,'configured_provider':'mock',
  'privacy':{'provider':consent?'mock':null,'adult_confirmed':consent,'history':true,'personalization':true},
  'features':[{'id':'ai_assistant','enabled':true,'allowed':consent,'remaining':remaining,'period':'day'}],
};
class _Api extends ApiClient {
  _Api(this.settings);
  final AiJson settings;
  final List<AiJson> messages=[];
  AiJson? sent;
  @override
  Future<AiJson> assistantManage(String action,[AiJson data=const {}])async {
    switch(action){
      case 'settings': return settings;
      case 'create':return {'id':'thread','title':'New conversation',...data};
      case 'messages':return {'thread':{'id':'thread','title':'Learning'},'items':messages};
      case 'quiz_result':return {'result':null};
      case 'grade':return {'score':1,'total':2,'review':[{'question':'One?', 'choice':'B','selected':1,'correct':1,'explanation':'Correct explanation'}]};
      default:return {'ok':true};
    }
  }
  @override
  Future<AiJson> assistantAsk(AiJson data)async{
    sent=data;
    final result={'text':'A fixture explanation','references':[],'followups':[]};
    messages.addAll([{'id':1,'thread_id':'thread','role':'user','body':{'text':data['question']}},{'id':2,'thread_id':'thread','role':'assistant','body':result}]);
    return {'response':result};
  }
}
Widget _wrap(_Api api,Widget child)=>ProviderScope(overrides:[sessionProvider.overrideWith(_User.new),apiProvider.overrideWithValue(api)],
    child:MaterialApp(home:child));
void main(){
  test('free quota and consent gate, no pro-only mistake',(){
    expect(AssistantUsage(config()).canSend('ask'),isTrue);
    expect(AssistantUsage(config(remaining:0)).canSend('ask'),isFalse);
    expect(AssistantUsage(config(consent:false)).canSend('ask'),isFalse);
    expect(AssistantUsage(config(enabled:false)).canSend('ask'),isFalse);
    expect(const AssistantContext(goalId:'g',day:365,task:0).data,{'goal_id':'g','day':365,'task':0});
  });
  testWidgets('disabled assistant has no send control',(tester)async{
    await tester.pumpWidget(_wrap(_Api(config(enabled:false)),const AssistantScreen()));
    await tester.pumpAndSettle();
    expect(find.textContaining('AI is currently unavailable'),findsOneWidget);
    expect(find.byTooltip('Send question'),findsNothing);
  });
  testWidgets('no external processing before consent',(tester)async{
    final api=_Api(config(consent:false));
    await tester.pumpWidget(_wrap(api,const AssistantScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Review privacy'),findsOneWidget);
    expect(api.sent,isNull);
  });
  testWidgets('assistant sends once, shows private answer and selected day',(tester)async{
    final api=_Api(config());
    await tester.pumpWidget(_wrap(api,const AssistantScreen(initial:AssistantContext(goalId:'g',day:365,label:'Python',mode:'learn'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Day 365'),findsOneWidget);
    await tester.enterText(find.byType(TextField).last,'Explain the selected topic');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send question'));
    await tester.pumpAndSettle();
    expect(api.sent?['mode'],'learn');
    expect(tester.widget<AssistantMessageContent>(find.byType(AssistantMessageContent)).text,'A fixture explanation');
    expect(tester.takeException(),isNull);
  });
  testWidgets('quiz answer key appears only after submission',(tester)async{
    final api=_Api(config());
    await tester.pumpWidget(_wrap(api,const Scaffold(body:SingleChildScrollView(child:AssistantQuiz(threadId:'thread',quizId:'quiz',questions:[
      {'question':'One?','choices':['A','B','C','D']},{'question':'Two?','choices':['E','F','G','H']},
    ])))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Correct explanation'),findsNothing);
    await tester.tap(find.text('B'));await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('E'));await tester.tap(find.text('E'));await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Submit quiz'));await tester.tap(find.text('Submit quiz'));await tester.pumpAndSettle();
    expect(find.text('Score: 1/2'),findsOneWidget);
  });
  testWidgets('markdown, code and equation render without overflow',(tester)async{
    await tester.pumpWidget(const MaterialApp(home:Scaffold(body:SingleChildScrollView(child:Padding(padding:EdgeInsets.all(12),
      child:AssistantMessageContent('**Heading**\n\n```python\nreturn 42\n```\n\n\$\$x^2\$\$'))))));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Copy code'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
