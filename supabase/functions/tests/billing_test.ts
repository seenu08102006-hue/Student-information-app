import test from "node:test";
import assert from "node:assert/strict";
import {eligible,normalize,product,validToken} from "../_shared/billing/subscription_state.ts";
import {hash,seal,unseal} from "../_shared/billing/crypto.ts";

const future="2030-01-01T00:00:00Z";
const base=(state="ACTIVE",plan="monthly")=>({
 subscriptionState:"SUBSCRIPTION_STATE_"+state,
 acknowledgementState:"ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED",
 externalAccountIdentifiers:{obfuscatedExternalAccountId:"6494cdf4-6517-4b50-8538-33ca6448a077"},
 lineItems:[{productId:product,offerDetails:{basePlanId:plan},expiryTime:future,autoRenewingPlan:{autoRenewEnabled:state!=="CANCELED"}}]
});
for(const state of ["ACTIVE","IN_GRACE_PERIOD","CANCELED"]){
 test(state+" retains access only until verified expiry",()=>{
  assert.equal(eligible(normalize(base(state)),Date.parse("2029-01-01")),true);
  assert.equal(eligible(normalize(base(state)),Date.parse(future)),false);
 });
}
for(const state of ["PENDING","ON_HOLD","PAUSED","EXPIRED","PENDING_PURCHASE_CANCELED","UNEXPECTED"]){
 test(state+" has no entitlement",()=>assert.equal(eligible(normalize(base(state)),Date.parse("2029-01-01")),false));
}
test("both periods and renewal status",()=>{
 assert.equal(normalize(base("ACTIVE","yearly")).plan,"yearly");
 assert.equal(normalize(base("CANCELED")).autoRenew,false);
});
test("reject incorrect product, base plan, offer, prepaid, missing expiry and multiple items",()=>{
 assert.throws(()=>normalize(base("ACTIVE","weekly")));
 for(const invalid of [{productId:"other"},{offerDetails:{basePlanId:"monthly",offerId:"trial"}},{prepaidPlan:{}},{expiryTime:null}]){
  const p=base();Object.assign(p.lineItems[0],invalid);assert.throws(()=>normalize(p));
 }
 const p=base();p.lineItems.push(p.lineItems[0]);assert.throws(()=>normalize(p));
});
test("replaced entitlement denied",()=>{
 const p={...base("CANCELED"),canceledStateContext:{replacementCancellation:{}}};
 assert.equal(eligible(normalize(p),Date.parse("2029-01-01")),false);
});
test("pending acknowledgement distinct from entitlement state",()=>assert.equal(normalize({...base(),acknowledgementState:"ACKNOWLEDGEMENT_STATE_PENDING"}).ack,false));
test("test purchases marked and account association parsed",()=>{
 assert.equal(normalize({...base(),testPurchase:{}}).test,true);
 assert.equal(normalize({...base(),externalAccountIdentifiers:{obfuscatedExternalAccountId:"test@example.com"}}).binding,null);
});
test("token request boundaries",()=>{
 assert.equal(validToken("a".repeat(16)),true);
 for(const x of ["",null,42,"a".repeat(4097),"a".repeat(16)+"\n"])assert.equal(validToken(x),false);
});
test("encrypted token storage uses random authenticated ciphertext and token hash binding",async()=>{
 const token="not-a-real-purchase-token",h=await hash(token),key="ac".repeat(32);
 const a=await seal(token,key,h),b=await seal(token,key,h);
 assert.notEqual(a,b);assert.ok(!a.includes(token));
 assert.equal(await unseal(a,key,h),token);
 await assert.rejects(()=>unseal(a,key,awaitedHash()));
 function awaitedHash(){return "0".repeat(64)}
 await assert.rejects(()=>unseal(a,"00".repeat(32),h));
});
