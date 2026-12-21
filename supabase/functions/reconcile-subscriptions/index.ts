import {env} from "../_shared/billing/google_play.ts";
import {hash} from "../_shared/billing/crypto.ts";
import {BillingError} from "../_shared/billing/subscription_state.ts";
import {boundary,json,refresh,rpc} from "../_shared/billing/verification.ts";
Deno.serve(req=>boundary(req,async()=>{
 const secret=env("PLAY_RECONCILE_SECRET"),auth=req.headers.get("Authorization")??"";
 if(secret.length<32||auth.length>12000||await hash(auth)!==await hash("Bearer "+secret))throw new BillingError(401,"Unauthorized.");
 const result=await refresh();
 await rpc("sp_billing_prune",{});
 await rpc("sp_billing_prune_notifications",{});
 return json(result);
}));
