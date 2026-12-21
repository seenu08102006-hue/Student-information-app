import {input,TemplateRoadmapGenerator,type RoadmapGenerator,type Resource} from "../_shared/ai/roadmap.ts";
const generator:RoadmapGenerator=new TemplateRoadmapGenerator();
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
 let key="",user="";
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
  const resources:Resource[]=await rpc("sp_ai_resources",{p_domain:g.domain,p_query:g.objective,p_language:g.language,p_paid:false,p_minutes:Math.max(g.daily_minutes,g.weekend_minutes)});
  let roadmap;
  try{roadmap=await generator.generate(g,resources);}catch{return json({message:"Enter your course curriculum and choose a schedule with at least one study day."},400)}
  const saved=await rpc("sp_goal_create",{p_user:user,p_key:key,p_input:g,p_plan:roadmap,p_source:"template"});
  return json({goal:saved});
 }catch{
  return json({message:"Could not save your goal. Retry using the same request."},503);
 }
});
