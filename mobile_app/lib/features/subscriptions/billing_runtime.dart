import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import 'entitlement_service.dart';
import 'google_play_billing_service.dart';

/// App-lifetime listener, rather than a listener created on the checkout page.
class BillingRuntime with WidgetsBindingObserver {
  BillingRuntime(this.container);
  final ProviderContainer container;
  Timer? _timer;
  bool _refreshing=false;

  void start(){
    container.read(entitlementServiceProvider);
    container.read(googlePlayBillingProvider).start();
    WidgetsBinding.instance.addObserver(this);
    container.listen(sessionProvider.select((s)=>s.user?.id),(previous,next){
      if(next!=null){unawaited(_refresh(restore:true));}
    });
    _timer=Timer.periodic(const Duration(minutes:1),(_){
      final ent=container.read(entitlementServiceProvider);
      if(ent.error!=null||!(ent.snapshot?.isFresh(DateTime.now())??false)){
        unawaited(_refresh());
      }
    });
  }
  Future<void> _refresh({bool restore=false}) async{
    if(_refreshing||container.read(sessionProvider).user==null)return;
    _refreshing=true;
    try{
      final service=container.read(entitlementServiceProvider),billing=container.read(googlePlayBillingProvider);
      await service.refreshEntitlements(reverify:playBillingBuild);
      await container.read(sessionProvider.notifier).refreshUser();
      if(restore&&playBillingBuild){
        await billing.loadProducts();
        if(billing.available)await billing.restorePurchases();
      }
    }catch(_){/* Billing must not interrupt student sign-in or Free features. */}
    finally{_refreshing=false;}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed)unawaited(_refresh(restore:true));
  }
  void dispose(){_timer?.cancel();WidgetsBinding.instance.removeObserver(this);}
}
