import {auth,boundary,json,rate,refresh,rpc} from "../_shared/billing/verification.ts";
Deno.serve(req=>boundary(req,async()=>{
 const a=await auth(req);await rate(a.user);
 const result=await refresh(a.user);
 return json({...result,status:await rpc("sp_billing_status",{},a.token)});
}));
