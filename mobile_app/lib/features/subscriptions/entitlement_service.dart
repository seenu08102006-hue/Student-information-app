import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/models.dart';
import '../../core/providers.dart';

class FeatureEntitlement {
  const FeatureEntitlement(this.id, this.name, this.description, this.available, this.limit, this.remaining);
  final String id, name, description;
  final bool available;
  final int? limit, remaining;
  factory FeatureEntitlement.fromJson(Map<String, dynamic> x) => FeatureEntitlement(
    x['id'] as String, x['name'] as String, x['description'] as String,
    x['available'] == true, x['limit'] as int?, x['remaining'] as int?,
  );
}

class EntitlementSnapshot {
  EntitlementSnapshot(Map<String, dynamic> data)
    : status = SubscriptionStatus.fromJson(data),
      binding = data['account_binding'] as String,
      features = (data['features'] as List? ?? []).map((v) =>
        FeatureEntitlement.fromJson(Map<String,dynamic>.from(v as Map))).toList(),
      expires = DateTime.tryParse(data['premium_until'] as String? ?? ''),
      verifiedAt = DateTime.parse(data['verified_at'] as String);
  final SubscriptionStatus status;
  final String binding;
  final List<FeatureEntitlement> features;
  final DateTime? expires;
  final DateTime verifiedAt;

  bool isFresh(DateTime now) => !now.isBefore(verifiedAt.subtract(const Duration(minutes: 1))) &&
      now.isBefore(verifiedAt.add(const Duration(minutes: 15)));
  bool isPro(DateTime now) => status.isPremium && isFresh(now) &&
      expires != null && now.isBefore(expires!);
}

/// Central, account-scoped, short-lived UI entitlement. Paid operations always
/// call a server RPC which independently checks current entitlement.
class FeatureEntitlementService extends ChangeNotifier {
  FeatureEntitlementService(this._api, this._currentUser,{this.storage});
  final FlutterSecureStorage? storage;
  final ApiClient Function() _api;
  final String? Function() _currentUser;
  EntitlementSnapshot? _snapshot;
  String? _owner;
  int _generation = 0;
  bool loading = false;
  String? error;

  EntitlementSnapshot? get snapshot => _owner == _currentUser() ? _snapshot : null;
  bool isPro() => snapshot?.isPro(DateTime.now()) ?? false;
  String getCurrentPlan() => isPro() ? 'Student Pro' : 'Student Free';
  SubscriptionStatus? getSubscriptionStatus() => snapshot?.status;
  DateTime? getExpirationDate() => snapshot?.expires;
  bool? getRenewalStatus() => snapshot?.status.status == null ? null : !snapshot!.status.willCancel;
  bool canAccess(String feature) => (feature.startsWith('ai_') ? (snapshot?.isFresh(DateTime.now()) ?? false) : isPro()) && (snapshot?.features.any((f)=>f.id==feature&&f.available)??false);
  int? getFeatureLimit(String feature) => _feature(feature)?.limit;
  int? getRemainingUsage(String feature) => _feature(feature)?.remaining;
  FeatureEntitlement? _feature(String key) {
    for(final f in snapshot?.features??const <FeatureEntitlement>[]) {if(f.id==key)return f;}
    return null;
  }

  void accountChanged() {
    _generation++;
    final previous=_owner;
    _owner = _currentUser();
    if(previous!=null&&previous!=_owner)unawaited(_forget(previous));
    _snapshot = null;
    loading = false;
    error = null;
    notifyListeners();
    if(_owner!=null)unawaited(_restoreCache(_owner!));
  }

  Future<void> _forget(String user) async {
    try{await storage?.delete(key:'entitlement_cache_$user');}catch(_){}
  }
  Future<void> _restoreCache(String user) async {
    try{
      final raw=await storage?.read(key:'entitlement_cache_$user');
      if(raw==null||user!=_owner||user!=_currentUser())return;
      final next=EntitlementSnapshot(Map<String,dynamic>.from(jsonDecode(raw) as Map));
      if(next.isFresh(DateTime.now())&&(_snapshot==null||next.verifiedAt.isAfter(_snapshot!.verifiedAt))){_snapshot=next;notifyListeners();}
    }catch(_){}
  }
  Future<void> _saveCache(String user,Map<String,dynamic> data) async {
    try {
      if(user!=_owner||user!=_currentUser())return;
      await storage?.write(key:'entitlement_cache_$user',value:jsonEncode(data));
      if(user!=_currentUser())await _forget(user);
    }catch(_){}
  }

  Future<void> refreshEntitlements({bool reverify=false}) async {
    final user = _currentUser();
    if(user == null)return;
    if (_owner != user) accountChanged();
    if(loading)return;
    final generation=++_generation;
    loading=true; error=null; notifyListeners();
    try {
      final api=_api();
      if(reverify) {
        final result=await api.refreshPlaySubscription();
        if(generation==_generation&&result['status'] is Map) {
          accept(user,Map<String,dynamic>.from(result['status'] as Map));
          if((result['failed'] as num? ?? 0)>0)error='Some purchases could not be reverified. Try again.';
        }
      } else {
        final result = await api.entitlementStatus();
        if(generation==_generation)accept(user,result);
      }
    } catch (_) {
      if(generation==_generation)error='Could not check subscription. Free features remain available.';
    } finally {
      if(generation==_generation){loading=false;notifyListeners();}
    }
  }

  void accept(String user, Map<String,dynamic> data) {
    if(user!=_currentUser()||user!=_owner)return;
    final next=EntitlementSnapshot(data);
    if(_snapshot!=null && next.verifiedAt.isBefore(_snapshot!.verifiedAt))return;
    _snapshot=next;
    unawaited(_saveCache(user,data));
    notifyListeners();
  }
}

final entitlementServiceProvider=Provider<FeatureEntitlementService>((ref){
  final service=FeatureEntitlementService(()=>ref.read(apiProvider),()=>ref.read(sessionProvider).user?.id,storage:ref.read(storageProvider));
  ref.listen(sessionProvider.select((s)=>s.user?.id),(_,_) {service.accountChanged();});
  ref.onDispose(service.dispose);
  return service;
});
