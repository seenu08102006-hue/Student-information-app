import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/subscriptions/entitlement_service.dart';
import '../features/subscriptions/google_play_billing_service.dart';

/// Exactly two tiers; actual Google Play localized prices are displayed only
/// when verified store metadata is available. No external checkout links.
class PremiumScreen extends ConsumerStatefulWidget {
  const PremiumScreen({super.key});
  @override
  ConsumerState<PremiumScreen> createState()=>_PremiumScreenState();
}
class _PremiumScreenState extends ConsumerState<PremiumScreen> {
  String _plan='monthly';
  late final FeatureEntitlementService _entitlements;
  late final GooglePlayBillingService _billing;
  @override
  void initState(){
    super.initState();
    _entitlements=ref.read(entitlementServiceProvider);
    _billing=ref.read(googlePlayBillingProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)_refresh();});
  }
  Future<void> _refresh() async {
    await _entitlements.refreshEntitlements(reverify:playBillingBuild);
    await _billing.loadProducts();
  }
  Future<void> _open(Uri url) async {
    if(!await launchUrl(url,mode:LaunchMode.externalApplication)&&mounted){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not open this page.')));
    }
  }
  String _date(String? iso){
    final value=DateTime.tryParse(iso??'')?.toLocal();
    return value==null?'Not available':MaterialLocalizations.of(context).formatMediumDate(value);
  }
  Widget _benefit(String text,{bool pro=false})=>Padding(
    padding:const EdgeInsets.symmetric(vertical:5),
    child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Icon(pro?Icons.auto_awesome_outlined:Icons.check_circle_outline,size:20),
      const SizedBox(width:10),Expanded(child:Text(text)),
    ]),
  );
  @override
  Widget build(BuildContext context){
    // Keep existing app theme; this screen also follows system dark mode.
    final dark=MediaQuery.platformBrightnessOf(context)==Brightness.dark;
    return Theme(data:dark?ThemeData.dark(useMaterial3:true):Theme.of(context),
      child:ListenableBuilder(listenable:Listenable.merge([_entitlements,_billing]),builder:(context,_){
        final snapshot=_entitlements.snapshot,status=snapshot?.status;
        final pro=_entitlements.isPro(),scheme=Theme.of(context).colorScheme;
        final product=_billing.products[_plan];
        final eligible=_billing.enabled&&product!=null&&!_billing.busy;
        final active=['active','grace','canceled','paused','hold'].contains(status?.status);
        final canChange=!active||(_billing.hasVerifiedDevicePurchase&&status?.plan!=_plan);
        final benefits=snapshot?.features??const <FeatureEntitlement>[];
        return Scaffold(
          appBar:AppBar(title:const Text('StudentSphere Pro'),actions:[
            IconButton(tooltip:'Refresh subscription',onPressed:_entitlements.loading?null:_refresh,icon:const Icon(Icons.refresh)),
          ]),
          body:RefreshIndicator(onRefresh:_refresh,child:ListView(
            padding:const EdgeInsets.fromLTRB(20,12,20,36),physics:const AlwaysScrollableScrollPhysics(),
            children:[
              Card(color:scheme.primaryContainer,margin:EdgeInsets.zero,child:Padding(padding:const EdgeInsets.all(20),child:Column(
                crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Row(children:[Icon(pro?Icons.workspace_premium:Icons.school_outlined,color:scheme.onPrimaryContainer),const SizedBox(width:8),
                    Text(snapshot==null?'Checking plan':_entitlements.getCurrentPlan(),style:TextStyle(color:scheme.onPrimaryContainer,fontWeight:FontWeight.bold))]),
                  const SizedBox(height:12),
                  Text('Make more of your study time.',style:Theme.of(context).textTheme.headlineSmall?.copyWith(color:scheme.onPrimaryContainer,fontWeight:FontWeight.w800)),
                  const SizedBox(height:8),
                  Text(pro?'Your verified Pro benefits are available.':'Discover opportunities and study for free. Upgrade when you want more detailed tools.',style:TextStyle(color:scheme.onPrimaryContainer)),
                  if(status?.plan!=null)...[const SizedBox(height:12),Text('Billing: ${status!.plan} · ${status.status}',style:TextStyle(color:scheme.onPrimaryContainer)),
                  Text('${status.willCancel?'Ends':'Next billing date'}: ${_date(status.renewsOrEnds)}',style:TextStyle(color:scheme.onPrimaryContainer))],
                ],
              ))),
              if(_entitlements.loading)const LinearProgressIndicator(),
              if(_entitlements.error!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(_entitlements.error!)),
              const SizedBox(height:24),
              Text('Your plan options',style:Theme.of(context).textTheme.titleLarge),
              const SizedBox(height:8),
              SegmentedButton<String>(segments:const [
                ButtonSegment(value:'monthly',label:Text('Monthly')),
                ButtonSegment(value:'yearly',label:Text('Yearly')),
              ],selected:{_plan},onSelectionChanged:(v)=>setState(()=>_plan=v.first)),
              const SizedBox(height:12),
              Card(margin:EdgeInsets.zero,child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(product==null?'Price unavailable':product.price,style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.bold)),
                Text(product==null?'Google Play checkout is not available in this build.':_plan=='yearly'?'Total billed once a year':'Billed every month'),
                if(_plan=='yearly'&&_billing.yearlySavings!=null)Text('Save ${_billing.yearlySavings}% compared with 12 monthly payments.'),
                const SizedBox(height:12),
                Text('Automatically renews unless cancelled in Google Play. ${active?'Plan changes use your existing paid period; Google Play shows the next charge before confirmation.':''}'),
                if(eligible&&canChange)...[const SizedBox(height:14),FilledButton(onPressed:()=>_billing.buy(_plan),child:Text(active?'Change billing plan':'Subscribe via Google Play'))],
                if(active&&!canChange&&status?.plan!=_plan)const Text('Restore your current purchase before changing plans.'),
                if(!_billing.enabled)const Padding(padding:EdgeInsets.only(top:8),child:Text('Payments are not enabled. You can continue using Student Free.')),
              ]))),
              if(_billing.busy)const LinearProgressIndicator(),
              if(_billing.message!=null)Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(_billing.message!)),
              const SizedBox(height:24),
              Text('Student Free · ₹0 forever',style:Theme.of(context).textTheme.titleMedium),
              for(final f in const ['All opportunity domains, search and bookmarks','One active learning goal, full roadmap access','Private resources, timer, notes and basic progress','Account privacy, data export and deletion'])_benefit(f),
              if(benefits.isNotEmpty)...[
                const Divider(height:28),
                Text('Student Pro includes everything in Free, plus',style:Theme.of(context).textTheme.titleMedium),
                for(final f in benefits)_benefit('${f.name}: ${f.description}',pro:true),
              ],
              if(playBillingBuild&&_billing.available)...[
                const SizedBox(height:16),
                OutlinedButton.icon(onPressed:_billing.busy?null:_billing.restorePurchases,icon:const Icon(Icons.restore),label:const Text('Restore purchases')),
                OutlinedButton.icon(onPressed:()=>_open(Uri.https('play.google.com','/store/account/subscriptions')),icon:const Icon(Icons.open_in_new),label:const Text('Manage Google Play subscription')),
              ],
              const SizedBox(height:18),
              const Text('Your learning data stays yours after subscription expiry. Account deletion and Google Play cancellation are separate.'),
              for(final link in [const String.fromEnvironment('PRIVACY_POLICY_URL'),const String.fromEnvironment('SUBSCRIPTION_TERMS_URL')])
                if(Uri.tryParse(link)?.scheme=='https') TextButton(onPressed:()=>_open(Uri.parse(link)),child:Text(link==const String.fromEnvironment('PRIVACY_POLICY_URL')?'Privacy policy':'Subscription terms')),
              TextButton(onPressed:()=>Navigator.maybePop(context),child:const Text('Continue with Free')),
            ],
          )),
        );
      }));
  }
}
