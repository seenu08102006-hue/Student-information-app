import {input,template,validatePhases,plan,type Resource} from "../_shared/ai/roadmap.ts";
import {provider,prompt} from "../_shared/ai/providers.ts";
const env=(key:string)=>Deno.env.get(key);
const json=(data:unknown,status=200)=>Response.json(data,{status,headers:{"Cache-Control":"no-store"}});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const url=()=>env("SUPABASE_URL")!;
async function rpc(name:string,body:unknown,token?:string) {
 const key=token?env("SUPABASE_ANON_KEY"):env("SUPABASE_SERVICE_ROLE_KEY");
 if(!key)throw Error("Unavailable");
 const res=await fetch(url()+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:key,Authorization:"Bearer "+(token??key),"Content-Type":"application/json"},body:JSON.stringify(body),signal:AbortSignal.timeout(8000)});
 if(!res.ok)throw Error("Database request failed");
 const result=await res.text();return result?JSON.parse(result):null;
}
Deno.serve(async req=>{
 if(req.method!=="POST")return json({message:"Method not allowed"},405);
 const auth=req.headers.get("Authorization");
 if(!auth?.startsWith("Bearer "))return json({message:"Please sign in"},401);
 const token=auth.slice(7);
 let key="",user="",reserved=false;
 try{
  const identity=await fetch(url()+"/auth/v1/user",{headers:{Authorization:auth,apikey:env("SUPABASE_ANON_KEY")!},signal:AbortSignal.timeout(8000)});
  if(!identity.ok)return json({message:"Please sign in again"},401);
  user=(await identity.json()).id;
  if(!uuid.test(user))return json({message:"Please sign in"},401);
  if(!req.body)return json({message:"Missing body"},400);
  // Stream with a hard byte cap, including chunked requests.
  const reader=req.body.getReader(), decoder=new TextDecoder();let body="",size=0;
  for(;;){const x=await reader.read();if(x.done)break;size+=x.value.byteLength;if(size>12000){await reader.cancel();return json({message:"Request too large"},413)}body+=decoder.decode(x.value,{stream:true});}
  body+=decoder.decode();
  let raw,g;
  try{raw=JSON.parse(body);key=raw.request_key;if(typeof key!=="string"||!uuid.test(key))throw Error();g=input(raw.goal);}catch{return json({message:"Check the goal details (4–365 days, one domain, 15–720 minutes)."},400)}
  const existing=await rpc("sp_goals_list",{},token);
  const prior=existing.items.find((x:{request_key:string})=>x.request_key===key);
  if(prior)return json({goal:prior});
  if(existing.items.some((x:{status:string})=>x.status!=="completed"))return json({message:"Complete or delete your existing goal first."},409);
  const resources:Resource[]=await rpc("sp_ai_resources",{p_domain:g.domain,p_query:g.objective,p_language:g.language,p_paid:g.paid,p_minutes:Math.max(g.daily_minutes,g.weekend_minutes)});
  let phases=template(g,resources),source="template",notice="",usage={inputTokens:0,outputTokens:0};
  if(raw.use_ai===true && env("AI_ENABLED")==="true"){
   try{
    const ai=provider(env);
    // Development providers are not permitted on a real hosted project.
    if(ai.capabilities.developmentOnly && !/^http:\/\/(localhost|127\.0\.0\.1|kong|host\.docker\.internal)(:|\/|$)/.test(url()))throw Error("Development only");
    // Explicit, conservative budget estimates in micro USD; no paid call if absent.
    const daily=Number(env("AI_DAILY_BUDGET_MICROUSD")??0),monthly=Number(env("AI_MONTHLY_BUDGET_MICROUSD")??0),cost=ai.name==="mock"||ai.name==="ollama"?0:Number(env("AI_RESERVE_MICROUSD")??0);
    if(![daily,monthly,cost].every(x=>Number.isSafeInteger(x)&&x>=0)||(!ai.capabilities.developmentOnly&&cost<=0))throw Error("Budget missing");
    const reservation=await rpc("sp_ai_reserve",{p_user:user,p_key:key,p_feature:"goal_planner",p_provider:ai.name,p_model:ai.model,p_cost:cost,p_daily:daily,p_monthly:monthly});
    if(reservation.status==="pending"||reservation.status==="busy")return json({message:"Generation is already in progress. Retry shortly."},409);
    if(reservation.status==="reserved"){
     reserved=true;
     const result=await ai.generate(prompt(g,resources),g,resources);usage=result;
     phases=validatePhases(result.value,resources,g.duration);source=ai.name==="mock"?"mock":"ai";
    } else notice="AI unavailable ("+reservation.status+"). A template plan was prepared.";
   }catch{notice="AI could not complete this request. A template plan was prepared.";source="template";phases=template(g,resources);}
  }else if(raw.use_ai===true)notice="AI is disabled. A template plan was prepared.";
  const roadmap=plan(g,phases,resources);
  const saved=await rpc("sp_goal_create",{p_user:user,p_key:key,p_input:g,p_plan:{...roadmap,generation_notice:notice},p_source:source});
  if(reserved)await rpc("sp_ai_finish",{p_user:user,p_key:key,p_success:source!=="template",p_input:usage.inputTokens,p_output:usage.outputTokens});
  return json({goal:saved,notice});
 }catch{
  if(reserved)try{await rpc("sp_ai_finish",{p_user:user,p_key:key,p_success:false,p_input:0,p_output:0})}catch{/* stale reservation is recoverable */}
  return json({message:"Could not save your goal. Retry using the same request."},503);
 }
});
