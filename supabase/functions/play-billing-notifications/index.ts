import {env,packageName} from "../_shared/billing/google_play.ts";
import {verifyPush} from "../_shared/billing/notification_validation.ts";
import {BillingError,dict,validToken} from "../_shared/billing/subscription_state.ts";
import {body,boundary,json,verify} from "../_shared/billing/verification.ts";
Deno.serve(req=>boundary(req,async()=>{
 await verifyPush(req.headers.get("Authorization"),env("PLAY_PUSH_AUDIENCE"),env("PLAY_PUSH_EMAIL"),env("PLAY_PUSH_SUBJECT"));
 const wrapper=await body(req,24000),message=dict(wrapper.message);
 if(wrapper.subscription!==env("PLAY_PUSH_SUBSCRIPTION")||typeof message.data!=="string")throw new BillingError(400,"Invalid notification.");
 let event;
 try{event=dict(JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(message.data),c=>c.charCodeAt(0)))))}catch{throw new BillingError(400,"Invalid notification.")}
 if(event.packageName!==packageName())throw new BillingError(400,"Unexpected package.");
 if(event.testNotification)return json({ok:true});
 const purchase=dict(event.subscriptionNotification),voided=dict(event.voidedPurchaseNotification);
 const token=purchase.purchaseToken??voided.purchaseToken;
 if(!validToken(token))return json({ok:true}); // not a subscription notification
 // Notification contents are never entitlement evidence. Fetch Google each time.
 try{await verify(token)}catch(e){if(e instanceof BillingError&&[409,422].includes(e.code))return json({ok:true});throw e}
 return json({ok:true});
}));
