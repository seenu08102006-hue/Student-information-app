// Test-only fake Google/Supabase network: no application mock flag or real keys.
import test from "node:test";
import assert from "node:assert/strict";
import {b64url,hash} from "../_shared/billing/crypto.ts";
import {verify} from "../_shared/billing/verification.ts";
const owner="6494cdf4-6517-4b50-8538-33ca6448a077",other="1ecde496-7a89-4d9c-89a3-3328c3866fd8",binding="cf1f8ea2-89ef-4703-93d2-1feaea22c156";
const pair=await crypto.subtle.generateKey({name:"RSASSA-PKCS1-v1_5",modulusLength:2048,publicExponent:new Uint8Array([1,0,1]),hash:"SHA-256"},true,["sign","verify"]);
const key=b64url(new Uint8Array(await crypto.subtle.exportKey("pkcs8",pair.privateKey)));
const env:Record<string,string>={PLAY_ENVIRONMENT:"staging",PLAY_SERVICE_ACCOUNT_JSON:JSON.stringify({client_email:"fake@example.invalid",private_key:"-----BEGIN PRIVATE KEY-----\n"+key+"\n-----END PRIVATE KEY-----"}),PLAY_TOKEN_ENCRYPTION_KEY:"ab".repeat(32),SUPABASE_URL:"https://fake.invalid",SUPABASE_SERVICE_ROLE_KEY:"fake-service-key"};
Object.assign(globalThis,{Deno:{env:{get:(k:string)=>env[k]}}});
let acknowledged=false, state="ACTIVE", plan="monthly", expectedTest=true, purchaseOwner=owner, recordings:Record<string,unknown>[]=[],acks=0;
const original=globalThis.fetch;
const resets=()=>{acknowledged=false;state="ACTIVE";plan="monthly";expectedTest=true;purchaseOwner=owner;recordings=[];acks=0;};
globalThis.fetch=async(input,init)=>{
 const url=String(input);
 if(url==="https://oauth2.googleapis.com/token")return Response.json({access_token:"fake-access",expires_in:3600});
 if(url.includes("androidpublisher.googleapis.com")){
  assert.ok(url.includes("com.studentpulse.studentpulse.staging"));
  if(url.endsWith(":acknowledge")){
   assert.equal(recordings.length,1); // ownership claim BEFORE ack
   acknowledged=true;acks++;return new Response(null,{status:200});
  }
  return Response.json({subscriptionState:"SUBSCRIPTION_STATE_"+state,acknowledgementState:acknowledged?"ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED":"ACKNOWLEDGEMENT_STATE_PENDING",
   ...(expectedTest?{testPurchase:{}}:{}),externalAccountIdentifiers:{obfuscatedExternalAccountId:binding},
   lineItems:[{productId:"studentsphere_pro",offerDetails:{basePlanId:plan},expiryTime:"2030-01-01T00:00:00Z",autoRenewingPlan:{autoRenewEnabled:true}}]});
 }
 const fn=url.split("/").at(-1),body=JSON.parse(String(init?.body));
 if(fn==="sp_billing_lookup")return Response.json(null);
 if(fn==="sp_billing_owner")return Response.json(purchaseOwner);
 if(fn==="sp_billing_context")return Response.json({binding,test_mode:true,checkout_enabled:false});
 if(fn==="sp_billing_record"){recordings.push(body);return Response.json({result:"recorded"});}
 throw Error("Unexpected mock URL");
};
test("first valid staging purchase is claimed, acknowledged then verified again",async()=>{
 resets();const token="fake-purchase-token-12345";
 const result=await verify(token,owner);
 assert.equal(result.acknowledged,true);assert.equal(acks,1);
 assert.equal(recordings[0].p_ack,false);assert.equal(recordings[1].p_ack,true);
 assert.equal(recordings[0].p_hash,await hash(token));assert.notEqual(recordings[0].p_cipher,token);
 assert.equal(recordings[0].p_user,owner);
});
test("wrong account rejected before any claim or acknowledgement",async()=>{
 resets();purchaseOwner=other;
 await assert.rejects(()=>verify("fake-purchase-token-12345",owner),/originally associated/);
 assert.equal(recordings.length,0);assert.equal(acks,0);
});
test("pending payments stored but never acknowledged",async()=>{
 resets();state="PENDING";
 const r=await verify("fake-purchase-token-12345",owner);
 assert.equal(r.acknowledged,false);assert.equal(recordings[0].p_state,"pending");assert.equal(acks,0);
});
test("wrong environment and wrong plan rejected",async()=>{
 resets();expectedTest=false;
 await assert.rejects(()=>verify("fake-purchase-token-12345",owner),/billing environment/);
 assert.equal(recordings.length,0);
 resets();plan="weekly";
 await assert.rejects(()=>verify("fake-purchase-token-12345",owner),/Unknown subscription/);
 assert.equal(acks,0);
});
test.after(()=>{globalThis.fetch=original;});
