import {ContextBuilder,fingerprint,parseRequest,uuid,validateResponse} from "../_shared/personal_ai/assistant.ts";
import {providerFactory} from "../_shared/personal_ai/provider.ts";
const env=(key:string)=>Deno.env.get(key);
const json=(data:unknown,status=200)=>Response.json(data,{status,headers:{"Cache-Control":"no-store"}});
const url=()=>env("SUPABASE_URL")??"";
async function rpc(name:string,body:unknown){
 const key=env("SUPABASE_SERVICE_ROLE_KEY");if(!key)throw Error("Backend unavailable");
 const r=await fetch(url()+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify(body),signal:AbortSignal.timeout(6000),redirect:"error"});
 if(!r.ok)throw Error("Database unavailable");return r.json();
}
async function read(req:Request){
 const reader=req.body?.getReader();if(!reader)throw Error("Missing body");
 const decoder=new TextDecoder();let size=0,body="";
 for(;;){const x=await reader.read();if(x.done)break;size+=x.value.byteLength;if(size>16000){await reader.cancel();throw Error("Request too large");}body+=decoder.decode(x.value,{stream:true});}
 return JSON.parse(body+decoder.decode());
}
Deno.serve(async request=>{
 if(request.method!=="POST")return json({message:"Method not allowed"},405);
 const auth=request.headers.get("Authorization");if(!auth?.startsWith("Bearer "))return json({message:"Please sign in"},401);
 let user="",key="",reserved=false,inputTokens=0,outputTokens=0;
 const finish=async(success:boolean,question="",response:unknown=null,quiz:unknown=null,roadmap:unknown=null)=>rpc("sp_assistant_finish",{p_user:user,p_key:key,p_success:success,p_question:question,p_response:response,p_quiz:quiz,p_roadmap:roadmap,p_input:inputTokens,p_output:outputTokens});
 try{
  const identity=await fetch(url()+"/auth/v1/user",{headers:{Authorization:auth,apikey:env("SUPABASE_ANON_KEY")??""},redirect:"error",signal:AbortSignal.timeout(6000)});
  if(!identity.ok)return json({message:"Please sign in again"},401);
  user=(await identity.json()).id;if(typeof user!=="string"||!uuid.test(user))return json({message:"Please sign in again"},401);
  let req;try{req=parseRequest(await read(request));}catch{return json({message:"Check the question, mode and preferences."},400);}
  key=req.key;
  let model;try{model=providerFactory(env,req.feature);}catch{return json({message:"StudentSphere AI is not configured or is temporarily unavailable.",error_code:"AI_DISABLED"},503);}
  const r=await rpc("sp_assistant_reserve",{p_user:user,p_key:key,p_thread:req.thread,p_feature:req.feature,p_fingerprint:await fingerprint(req),
   p_provider:model.name,p_model:model.model,p_cost:model.cost,p_daily:model.daily,p_monthly:model.monthly});
  if(r.status==="success"&&r.response)return json({status:"success",response:r.response});
  if(r.status!=="reserved"){
   const messages:Record<string,string>={unknown_thread:"Conversation not found.",consent_required:"Review AI privacy and consent.",conflict:"This request key belongs to a different question.",
    pending:"This request is still processing. Retry the same request.",busy:"Another request is processing.",quota:"Your AI allowance is exhausted.",budget:"AI spending limit reached.",
    disabled:"This mode is not enabled for your plan.",history_required:"Enable conversation history for quizzes and roadmap previews.",draft_required:"Create a standard draft goal first.",
    course_required:"Enter your course curriculum in My Goals first.",rate_limit:"Wait a minute before asking again.",failed:"The previous attempt could not finish. Start a new request.",
    canceled:"The request was stopped.",success:"The previous answer was not saved because history is off."};
   return json({message:messages[r.status]??"AI request unavailable",error_code:r.status},r.status==="quota"||r.status==="rate_limit"?429:409);
  }
  reserved=true;
  const raw=await rpc("sp_assistant_context",{p_user:user,p_key:key,p_query:req.question,p_language:req.language,p_difficulty:req.difficulty});
  const context=new ContextBuilder().build(req,raw,model);
  // No model tools, fallback providers, external links or arbitrary backend actions.
  const generated=await model.generate(context.system,context.data);
  inputTokens=generated.inputTokens;outputTokens=generated.outputTokens;
  const valid=validateResponse(req,generated.value,context);
  const result=await finish(true,req.question,valid.body,valid.quiz,valid.roadmap);
  reserved=false;
  return result.status==="success"?json(result):json({message:"Request was stopped or consent changed.",error_code:"canceled"},409);
 }catch{
  if(reserved)try{await finish(false);}catch{/* Stale reservation expires. Cost remains reserved. */}
  return json({message:"Could not finish the AI request. Your saved learning data is unchanged.",error_code:"AI_FAILURE"},503);
 }
});
