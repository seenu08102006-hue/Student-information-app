import {provider} from "../_shared/ai/providers.ts";
import {input} from "../_shared/ai/roadmap.ts";
import {feature,safeText,instruction,validateAnswer} from "../_shared/ai/assistant.ts";
const env=(name:string)=>Deno.env.get(name);
const json=(data:unknown,status=200)=>Response.json(data,{status,headers:{"Cache-Control":"no-store"}});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const url=()=>env("SUPABASE_URL")!;
async function rpc(name:string,body:unknown,token?:string) {
 const key=token?env("SUPABASE_ANON_KEY"):env("SUPABASE_SERVICE_ROLE_KEY");
 if(!key)throw Error("Unavailable");
 const r=await fetch(url()+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:key,Authorization:"Bearer "+(token??key),"Content-Type":"application/json"},body:JSON.stringify(body),signal:AbortSignal.timeout(8000)});
 if(!r.ok)throw Error("Database request failed");
 const t=await r.text();return t?JSON.parse(t):null;
}
Deno.serve(async req=>{
 if(req.method!=="POST")return json({message:"Method not allowed"},405);
 const auth=req.headers.get("Authorization");
 if(!auth?.startsWith("Bearer "))return json({message:"Sign in first"},401);
 const token=auth.slice(7);
 let key="",user="",reserved=false;
 try{
  const identity=await fetch(url()+"/auth/v1/user",{headers:{Authorization:auth,apikey:env("SUPABASE_ANON_KEY")!},signal:AbortSignal.timeout(8000)});
  if(!identity.ok)return json({message:"Sign in again"},401);
  user=(await identity.json()).id;if(!uuid.test(user))return json({message:"Sign in again"},401);
  if(!req.body)return json({message:"Missing body"},400);
  const reader=req.body.getReader(),decoder=new TextDecoder();let body="",size=0;
  for(;;){const x=await reader.read();if(x.done)break;size+=x.value.byteLength;if(size>10000){await reader.cancel();return json({message:"Request too large"},413)}body+=decoder.decode(x.value,{stream:true});}
  body+=decoder.decode();
  let data,f,question,goalId;
  try{data=JSON.parse(body);key=data.request_key;goalId=data.goal_id;if(!uuid.test(key)||!uuid.test(goalId)||data.consent!==true)throw Error();f=feature(data.feature);question=safeText(data.question);}catch{return json({message:"Check question, consent and goal. Remove credentials, links and personal identifiers."},400)}
  const goals=await rpc("sp_goals_list",{},token);
  const goal=goals.items.find((g:{id:string;status:string})=>g.id===goalId&&["active","paused"].includes(g.status));
  if(!goal)return json({message:"Unknown active goal"},404);
  const history=await rpc("sp_goal_ai_history",{p_goal:goalId,p_action:"list"},token);
  const existing=history.items.find((x:{request_key:string})=>x.request_key===key);
  if(existing)return json({item:existing});
  if(env("AI_ENABLED")!=="true")return json({message:"AI service is not enabled. Your study plan remains available."},503);
  const ai=provider(env);
  // This endpoint never sends attachment data, URLs, notes or full roadmaps.
  if(ai.capabilities.developmentOnly&&!/^http:\/\/(localhost|127\.0\.0\.1|kong|host\.docker\.internal)(:|\/|$)/.test(url()))return json({message:"Development provider unavailable"},503);
  const domain=safeText(goal.domain,80);
  const daily=Number(env("AI_DAILY_BUDGET_MICROUSD")??0),monthly=Number(env("AI_MONTHLY_BUDGET_MICROUSD")??0),cost=ai.name==="mock"||ai.name==="ollama"?0:Number(env("AI_RESERVE_MICROUSD")??0);
  if(![daily,monthly,cost].every(x=>Number.isSafeInteger(x)&&x>=0)||(!ai.capabilities.developmentOnly&&cost<=0))return json({message:"AI budget is not configured"},503);
  const reservation=await rpc("sp_ai_reserve",{p_user:user,p_key:key,p_feature:f,p_provider:ai.name,p_model:ai.model,p_cost:cost,p_daily:daily,p_monthly:monthly});
  if(reservation.status!=="reserved")return json({message:"AI unavailable: "+reservation.status},reservation.status==="quota"?403:409);
  reserved=true;
  const g=input({domain,objective:"Learning support",duration:4,daily_minutes:60,start_date:"2026-01-01",level:"beginner",language:"English"});
  let value:unknown,usage={inputTokens:0,outputTokens:0};
  if(ai.name==="mock"){
   // All mock responses are synthetic and explicitly labelled. No paid call.
   value=f==="quiz"?{questions:[1,2,3].map(i=>({question:"Mock question "+i+": identify the study method that checks understanding.",choices:["Explain it in your own words","Copy without reading","Skip all review","Ignore questions"],correct:0,explanation:"Explaining a concept tests understanding."}))}:{answer:"Mock development response. For "+domain+", explain one idea in your own words, practise it, then review mistakes."};
  }else{const result=await ai.generate(instruction(f,domain,question),g,[]);usage=result;value=result.value;}
  const validated=validateAnswer(f,value);
  const item=await rpc("sp_goal_ai_store",{p_user:user,p_goal:goalId,p_key:key,p_feature:f,p_question:question,p_result:validated});
  await rpc("sp_ai_finish",{p_user:user,p_key:key,p_success:true,p_input:usage.inputTokens,p_output:usage.outputTokens});
  return json({item});
 }catch{
  if(reserved)try{await rpc("sp_ai_finish",{p_user:user,p_key:key,p_success:false,p_input:0,p_output:0})}catch{/* stale request recovered later */}
  return json({message:"Could not complete AI request. Your roadmap is unchanged."},503);
 }
});
