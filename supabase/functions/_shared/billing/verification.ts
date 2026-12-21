import {hash,seal,unseal} from "./crypto.ts";
import {acknowledge,env,getPurchase,packageName} from "./google_play.ts";
import {BillingError,dict,eligible,normalize,product,uuid,validToken} from "./subscription_state.ts";
export const json=(data:unknown,status=200)=>Response.json(data,{status,headers:{"Cache-Control":"no-store"}});
export async function boundary(req:Request,fn:()=>Promise<Response>){
 if(req.method!=="POST")return json({message:"Method not allowed."},405);
 try{return await fn()}catch(e){if(e instanceof BillingError)return json({message:e.safe},e.code);return json({message:"Billing service unavailable. Please retry."},503)}
}
export async function body(req:Request,limit=12000){
 if(!req.body)throw new BillingError(400,"Missing request.");
 const reader=req.body.getReader(),decoder=new TextDecoder();let text="",len=0;
 for(;;){const {value,done}=await reader.read();if(done)break;len+=value.length;if(len>limit){await reader.cancel();throw new BillingError(413,"Request too large.")}text+=decoder.decode(value,{stream:true})}
 try{return dict(JSON.parse(text+decoder.decode()))}catch{throw new BillingError(400,"Invalid request.")}
}
export async function rpc(name:string,args:unknown,token?:string){
 const key=env(token?"SUPABASE_ANON_KEY":"SUPABASE_SERVICE_ROLE_KEY");
 if(!key)throw Error();
 const res=await fetch(env("SUPABASE_URL")+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:key,Authorization:"Bearer "+(token??key),"Content-Type":"application/json"},body:JSON.stringify(args),signal:AbortSignal.timeout(8000)});
 if(!res.ok){if(res.status===403)throw new BillingError(409,"Purchase already associated with another account or is not eligible.");throw new BillingError(503,"Billing database unavailable.")}
 const raw=await res.text();return raw?JSON.parse(raw):null;
}
export async function auth(req:Request){
 const a=req.headers.get("Authorization");
 if(!a?.startsWith("Bearer ")||a.length>12000)throw new BillingError(401,"Sign in first.");
 const r=await fetch(env("SUPABASE_URL")+"/auth/v1/user",{headers:{Authorization:a,apikey:env("SUPABASE_ANON_KEY")},signal:AbortSignal.timeout(8000)});
 if(!r.ok)throw new BillingError(401,"Sign in again.");
 const u=dict(await r.json());
 if(typeof u.id!=="string"||!uuid.test(u.id))throw new BillingError(401,"Sign in again.");
 return {user:u.id,token:a.slice(7)};
}
export async function rate(user:string){
 if(!await rpc("sp_billing_rate",{p_user:user}))throw new BillingError(429,"Too many checks. Try again in one minute.");
}
export async function verify(token:string,requestUser?:string){
 if(!validToken(token))throw new BillingError(400,"Invalid purchase token.");
 packageName(); // fail closed without explicit environment
 const h=await hash(token),old=dict(await rpc("sp_billing_lookup",{p_hash:h}));
 if(old.token_hash&&(!old.user_id||(requestUser&&old.user_id!==requestUser)))throw new BillingError(409,"Purchase belongs to a different or deleted StudentSphere account.");
 if(old.state==="replaced")return {result:"replaced",acknowledged:false};
 const checked=new Date().toISOString();
 let normalized=normalize(await getPurchase(token));
 const linked=normalized.linked?await hash(normalized.linked):null;
 const linkedRow=linked?dict(await rpc("sp_billing_lookup",{p_hash:linked})):{};
 if(linkedRow.token_hash&&!linkedRow.user_id)throw new BillingError(409,"Original purchase belongs to a deleted account.");
 const bound=normalized.binding?await rpc("sp_billing_owner",{p_binding:normalized.binding}):null;
 // Existing tokens and replacements are allowed only for their registered
 // owner. A new token must carry a known server-generated account binding.
 const user=bound||old.user_id||linkedRow.user_id;
 if(typeof user!=="string"||!uuid.test(user)||
    (normalized.binding&&!bound)||(requestUser&&requestUser!==user)||
    (old.user_id&&old.user_id!==user)||(linkedRow.user_id&&linkedRow.user_id!==user))
  throw new BillingError(409,"Use the StudentSphere account originally associated with this purchase.");
 const ctx=dict(await rpc("sp_billing_context",{p_user:user}));
 const staging=env("PLAY_ENVIRONMENT")==="staging";
 if(staging!==normalized.test||staging!==ctx.test_mode)throw new BillingError(422,"Purchase is not valid for this billing environment.");
 const cipher=await seal(token,env("PLAY_TOKEN_ENCRYPTION_KEY"),h);
 const record=async(s:typeof normalized,stamp:string)=>dict(await rpc("sp_billing_record",{p_user:user,p_hash:h,p_cipher:cipher,p_linked:linked,p_product:product,p_plan:s.plan,p_state:s.state,p_start:s.start,p_expiry:s.expiry,p_renew:s.autoRenew,p_ack:s.ack,p_test:s.test,p_checked:stamp}));
 const saved=await record(normalized,checked);
 if(saved.result!=="recorded")return {result:saved.result,acknowledged:false};
 if(eligible(normalized)&&normalized.ackPending){
  // Ownership and immutable token claim committed before acknowledging.
  // A retry can recover if the API succeeded but the response was lost.
  try{await acknowledge(token)}catch{ /* Re-read authoritative state, not error text. */ }
  const stamp=new Date().toISOString(),next=normalize(await getPurchase(token));
  if(next.plan!==normalized.plan||next.test!==normalized.test||(next.binding&&next.binding!==normalized.binding)||next.linked!==normalized.linked)throw new BillingError(503,"Subscription changed. Retry verification.");
  normalized=next;
  await record(normalized,stamp);
  if(!normalized.ack&&eligible(normalized))throw new BillingError(503,"Purchase received. Verification is still pending.");
 }
 return {result:normalized.state,acknowledged:normalized.ack};
}
export async function refresh(user?:string){
 const items=await rpc("sp_billing_due",{p_user:user??null});
 if(!Array.isArray(items))throw Error();
 let checked=0,failed=0;
 // Bounded parallelism; tokens never reach the client or logs.
 for(let i=0;i<items.length;i+=4){await Promise.all(items.slice(i,i+4).map(async x=>{
  try{
   const token=await unseal(x.encrypted_token,env("PLAY_TOKEN_ENCRYPTION_KEY"),x.token_hash);
   await verify(token,x.user_id);
   await rpc("sp_billing_attempt",{p_hash:x.token_hash,p_success:true});checked++;
  }catch{
   failed++;
   try{await rpc("sp_billing_attempt",{p_hash:x.token_hash,p_success:false})}catch{/* Retry during next scheduled pass. */}
  }
 }))}
 return {checked,failed};
}
