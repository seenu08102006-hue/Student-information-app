import {auth,body,boundary,json,rate,rpc,verify} from "../_shared/billing/verification.ts";
Deno.serve(req=>boundary(req,async()=>{
 const a=await auth(req);await rate(a.user);
 const b=await body(req);
 // Ensure a stable binding exists even for a previously signed-in account.
 await rpc("sp_billing_status",{},a.token);
 const result=await verify(b.purchase_token as string,a.user);
 return json({...result,status:await rpc("sp_billing_status",{},a.token)});
}));
