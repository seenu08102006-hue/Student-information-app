// Pure normalization of an authoritative Google subscriptionsv2 response.
export const product = "studentsphere_pro";
export const packages = {staging:"com.studentpulse.studentpulse.staging",production:"com.studentpulse.studentpulse"} as const;
export const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const validToken = (token:unknown):token is string => typeof token==="string" && token.length>=16 && token.length<=4096 && /^[!-~]+$/.test(token);
export class BillingError extends Error {
 readonly code:number; readonly safe:string;
 constructor(code:number,safe:string){super(safe);this.code=code;this.safe=safe;}
}
export type Dict=Record<string,unknown>;
export function dict(x:unknown):Dict {return x && typeof x==="object"&&!Array.isArray(x)?x as Dict:{}}
const asDate=(x:unknown)=>typeof x==="string"&&Number.isFinite(Date.parse(x))?new Date(x).toISOString():null;
export function normalize(raw:unknown){
 const r=dict(raw),items=r.lineItems;
 if(!Array.isArray(items)||items.length!==1)throw new BillingError(422,"Unexpected subscription items.");
 const item=dict(items[0]),offer=dict(item.offerDetails),auto=dict(item.autoRenewingPlan);
 const plan=offer.basePlanId;
 if(item.productId!==product||(plan!=="monthly"&&plan!=="yearly")||offer.offerId||!item.autoRenewingPlan||item.prepaidPlan||auto.installmentDetails)
  throw new BillingError(422,"Unknown subscription product or plan.");
 const states:Record<string,string>={SUBSCRIPTION_STATE_PENDING:"pending",SUBSCRIPTION_STATE_ACTIVE:"active",SUBSCRIPTION_STATE_IN_GRACE_PERIOD:"grace",SUBSCRIPTION_STATE_CANCELED:"canceled",SUBSCRIPTION_STATE_ON_HOLD:"hold",SUBSCRIPTION_STATE_PAUSED:"paused",SUBSCRIPTION_STATE_EXPIRED:"expired",SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED:"expired"};
 let state=states[String(r.subscriptionState)]??"unknown";
 if(dict(r.canceledStateContext).replacementCancellation)state="replaced";
 const expiry=asDate(item.expiryTime),start=asDate(r.startTime);
 if(["active","grace","canceled"].includes(state)&&!expiry)throw new BillingError(422,"Invalid subscription dates.");
 const binding=dict(r.externalAccountIdentifiers).obfuscatedExternalAccountId;
 const linked=r.linkedPurchaseToken;
 if(linked!==undefined&&!validToken(linked))throw new BillingError(422,"Invalid linked subscription.");
 return {plan,state,expiry,start,autoRenew:auto.autoRenewEnabled===true,
   ack:r.acknowledgementState==="ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED",
   ackPending:r.acknowledgementState==="ACKNOWLEDGEMENT_STATE_PENDING",test:r.testPurchase!==undefined,
   binding:typeof binding==="string"&&uuid.test(binding)?binding:null,linked:validToken(linked)?linked:null};
}
export function eligible(s:ReturnType<typeof normalize>,now=Date.now()){
 return ["active","grace","canceled"].includes(s.state)&&s.expiry!==null&&Date.parse(s.expiry)>now;
}
