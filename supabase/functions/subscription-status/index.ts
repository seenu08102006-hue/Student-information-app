import {auth,boundary,json,rpc} from "../_shared/billing/verification.ts";
Deno.serve(req=>boundary(req,async()=>{const a=await auth(req);return json(await rpc("sp_billing_status",{},a.token))}));
