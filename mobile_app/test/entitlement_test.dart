import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/features/subscriptions/entitlement_service.dart';

Map<String,dynamic> data({required bool pro, required DateTime verified, required DateTime expiry})=> {
  'account_binding':'opaque', 'is_premium':pro,'premium_until':expiry.toIso8601String(),
  'verified_at':verified.toIso8601String(),'payments_enabled':false,
  'features':[{'id':'learning_reports','name':'Reports','description':'Study report','available':pro}],
};

void main(){
  test('verified premium is bounded by expiry and freshness',(){
    final now=DateTime.utc(2026,12,22);
    final s=EntitlementSnapshot(data(pro:true,verified:now,expiry:now.add(const Duration(hours:1))));
    expect(s.isPro(now),isTrue);
    expect(s.isPro(now.add(const Duration(minutes:16))),isFalse);
    expect(s.isPro(now.subtract(const Duration(minutes:2))),isFalse);
    final expired=EntitlementSnapshot(data(pro:true,verified:now,expiry:now));
    expect(expired.isPro(now),isFalse);
  });
  test('free and disabled billing cannot unlock premium',(){
    final now=DateTime.utc(2026,12,22);
    final s=EntitlementSnapshot(data(pro:false,verified:now,expiry:now.add(const Duration(days:365))));
    expect(s.isPro(now),isFalse);
    expect(s.status.paymentsEnabled,isFalse);
  });
  test('account switch discards prior entitlement and late responses',(){
    String? user='a';
    final service=FeatureEntitlementService(()=>throw StateError('No network'),()=>user);
    service.accountChanged();
    final now=DateTime.now();
    service.accept('a',data(pro:true,verified:now,expiry:now.add(const Duration(days:1))));
    expect(service.canAccess('learning_reports'),isTrue);
    user='b';service.accountChanged();
    service.accept('a',data(pro:true,verified:now,expiry:now.add(const Duration(days:1))));
    expect(service.isPro(),isFalse);
    expect(service.snapshot,isNull);
    service.dispose();
  });
}
