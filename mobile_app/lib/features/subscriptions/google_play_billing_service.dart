import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import '../../core/api.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import 'entitlement_service.dart';

const playProductId='studentsphere_pro';
// Not enabled in sideload/staging builds unless an explicit Play test build
// is prepared. The backend independently verifies all purchase tokens.
const playBillingBuild=bool.fromEnvironment('PLAY_BILLING_ENABLED',defaultValue:false);
const privacyPolicyUrl=String.fromEnvironment('PRIVACY_POLICY_URL');
const subscriptionTermsUrl=String.fromEnvironment('SUBSCRIPTION_TERMS_URL');
bool validBillingLink(String url){final u=Uri.tryParse(url);return u!=null&&u.scheme=='https'&&u.host.isNotEmpty&&u.userInfo.isEmpty;}

class GooglePlayBillingService extends ChangeNotifier {
  GooglePlayBillingService(this._api,this._user,this.entitlements,this._refreshProfile);
  final ApiClient Function() _api;
  final String? Function() _user;
  final FeatureEntitlementService entitlements;
  final Future<void> Function() _refreshProfile;
  final Map<String,GooglePlayProductDetails> products={};
  StreamSubscription<List<PurchaseDetails>>? _listener;
  GooglePlayPurchaseDetails? _verifiedPurchase;
  String? _verifiedOwner;
  final Set<String> _inFlight={};
  bool busy=false,available=false;
  String? message;

  bool get enabled=>playBillingBuild && available && _user()!=null &&
      validBillingLink(privacyPolicyUrl) && validBillingLink(subscriptionTermsUrl) &&
      (entitlements.snapshot?.status.paymentsEnabled??false) &&
      (entitlements.snapshot?.isFresh(DateTime.now())??false);
  bool get hasVerifiedDevicePurchase=>_verifiedOwner==_user()&&_verifiedPurchase!=null;
  int? get yearlySavings {
    final m=products['monthly'],y=products['yearly'];
    if(m==null||y==null||m.currencyCode!=y.currencyCode||m.rawPrice<=0)return null;
    final percentage=((1-y.rawPrice/(m.rawPrice*12))*100).floor();
    return percentage>0?percentage:null;
  }

  void start(){
    if(!playBillingBuild||kIsWeb||defaultTargetPlatform!=TargetPlatform.android||_listener!=null)return;
    _listener=InAppPurchase.instance.purchaseStream.listen((items){
      unawaited(_handle(items));
    },onError:(Object _){busy=false;message='Google Play billing is temporarily unavailable.';notifyListeners();});
  }
  void accountChanged(){
    _verifiedPurchase=null;_verifiedOwner=null;busy=false;message=null;products.clear();available=false;
    notifyListeners();
  }

  Future<void> loadProducts() async {
    if(!playBillingBuild||_user()==null||kIsWeb||defaultTargetPlatform!=TargetPlatform.android)return;
    start();
    final owner=_user();
    try{
      final reachable=await InAppPurchase.instance.isAvailable();
      if(owner!=_user())return;
      available=reachable;
      if(!available){message='Google Play is unavailable on this device.';return;}
      final r=await InAppPurchase.instance.queryProductDetails({playProductId});
      if(owner!=_user())return;
      products.clear();
      for(final p in r.productDetails.whereType<GooglePlayProductDetails>()){
        final i=p.subscriptionIndex,offers=p.productDetails.subscriptionOfferDetails;
        if(i==null||offers==null||i<0||i>=offers.length)continue;
        final offer=offers[i];
        if(p.id==playProductId&&offer.offerId==null&&['monthly','yearly'].contains(offer.basePlanId)){
          products[offer.basePlanId]=p;
        }
      }
      if(products.isEmpty)message='No eligible base plans are available in Google Play.';
    }catch(_){if(owner==_user())message='Could not load Google Play prices.';}
    finally{notifyListeners();}
  }
  Future<void> buy(String plan) async {
    if(busy||!enabled||!products.containsKey(plan))return;
    final owner=_user()!;
    final status=entitlements.getSubscriptionStatus();
    if(status?.status=='pending'){message='Finish the pending purchase first.';notifyListeners();return;}
    final running=['active','grace','canceled','hold','paused'].contains(status?.status);
    if(running&&status?.plan==plan){message='You already have this billing plan. Manage it in Google Play.';notifyListeners();return;}
    if(running&&!hasVerifiedDevicePurchase){message='Restore the existing purchase before changing plans.';notifyListeners();return;}
    final product=products[plan]!;
    final binding=entitlements.snapshot!.binding;
    busy=true;message=null;notifyListeners();
    try{
      final started=await InAppPurchase.instance.buyNonConsumable(purchaseParam:GooglePlayPurchaseParam(
        productDetails:product,applicationUserName:binding,
        changeSubscriptionParam:running?ChangeSubscriptionParam(oldPurchaseDetails:_verifiedPurchase!,replacementMode:ReplacementMode.withoutProration):null,
      ));
      if(!started&&owner==_user()){busy=false;message='Google Play could not start checkout.';}
    }catch(_){if(owner==_user()){busy=false;message='Could not start checkout.';}}
    finally{notifyListeners();}
  }

  Future<void> restorePurchases() async {
    if(!playBillingBuild||_user()==null||busy)return;
    start();
    final owner=_user();
    busy=true;message='Checking Google Play purchases…';notifyListeners();
    try{
      final result=await InAppPurchase.instance
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>().queryPastPurchases();
      if(owner!=_user())return;
      if(result.error!=null)throw StateError('Restore unavailable');
      if(result.pastPurchases.isEmpty)message='No Google Play purchases found on this device.';
      await _handle(result.pastPurchases);
      if(owner==_user())await entitlements.refreshEntitlements(reverify:true);
    }catch(_){if(owner==_user())message='Could not restore purchases. Retry when connected.';}
    finally{if(owner==_user()){busy=false;notifyListeners();}}
  }

  Future<void> _handle(List<PurchaseDetails> items) async {
    for(final p in items){
      if(p.productID!=playProductId)continue;
      final owner=_user();
      if(owner==null){busy=false;message='Sign in to the original account to restore your purchase.';notifyListeners();continue;}
      if(p.status==PurchaseStatus.pending){
        busy=false;message='Payment pending. Pro is not granted until Google verifies payment.';notifyListeners();continue;
      }
      if(p.status==PurchaseStatus.canceled||p.status==PurchaseStatus.error){
        busy=false;message=p.status==PurchaseStatus.canceled?'Purchase cancelled.':'Purchase failed. No access has been granted.';notifyListeners();continue;
      }
      if(p.status!=PurchaseStatus.purchased&&p.status!=PurchaseStatus.restored)continue;
      final token=p.verificationData.serverVerificationData;
      if(!_inFlight.add(token))continue;
      try{
        final result=await _api().verifyPlayPurchase(token);
        if(owner!=_user())continue;
        final raw=result['status'];
        if(raw is Map)entitlements.accept(owner,Map<String,dynamic>.from(raw));
        if(result['acknowledged']==true && entitlements.isPro() && ['active','grace','canceled'].contains(result['result']) && p is GooglePlayPurchaseDetails){
          _verifiedPurchase=p;_verifiedOwner=owner;
        }
        // Android acknowledgement is done ONLY on the verified backend.
        // Calling completePurchase here would repeat the acknowledgement
        // with a stale local PurchaseDetails. Google Play's next query sees it.
        message=entitlements.isPro()?'Subscription verified.':'Purchase checked. No active Pro access.';
        await _refreshProfile();
      }on ApiException catch(e){if(owner==_user())message=e.message;}
      catch(_){if(owner==_user())message='Verification unavailable. Restore purchases to retry.';}
      finally{_inFlight.remove(token);if(owner==_user()){busy=false;notifyListeners();}}
    }
  }
  @override
  void dispose(){unawaited(_listener?.cancel());super.dispose();}
}

final googlePlayBillingProvider=Provider<GooglePlayBillingService>((ref){
  final service=GooglePlayBillingService(()=>ref.read(apiProvider),()=>ref.read(sessionProvider).user?.id,
    ref.read(entitlementServiceProvider),()=>ref.read(sessionProvider.notifier).refreshUser());
  ref.listen(sessionProvider.select((s)=>s.user?.id),(_,_)=>service.accountChanged());
  ref.onDispose(service.dispose);
  return service;
});
