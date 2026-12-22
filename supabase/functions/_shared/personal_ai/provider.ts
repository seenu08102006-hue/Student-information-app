export type Env = (key:string)=>string|undefined;
export type AIResult = {value:unknown;inputTokens:number;outputTokens:number};
export interface AIProvider {
 readonly name:string; readonly model:string; readonly maxInput:number; readonly maxOutput:number;
 readonly cost:number; readonly daily:number; readonly monthly:number;
 generate(system:string,data:string):Promise<AIResult>;
}
const integer=(env:Env,k:string,fallback:number,min:number,max:number)=>{
 const v=Number(env(k)??fallback);if(!Number.isSafeInteger(v)||v<min||v>max)throw Error("Invalid AI configuration");return v;
};
export const bytes=(s:string)=>new TextEncoder().encode(s).length;
async function post(url:string,headers:Record<string,string>,body:unknown,timeout:number){
 const r=await fetch(url,{method:"POST",headers:{"Content-Type":"application/json",...headers},body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(timeout)});
 if(!r.ok)throw Error("AI provider unavailable");
 const reader=r.body?.getReader();if(!reader)throw Error("Empty provider output");
 const decoder=new TextDecoder();let raw="",size=0;
 for(;;){const x=await reader.read();if(x.done)break;size+=x.value.byteLength;if(size>256000){await reader.cancel();throw Error("Provider output too large");}raw+=decoder.decode(x.value,{stream:true});}
 return JSON.parse(raw+decoder.decode());
}
const tokens=(v:unknown)=>{if(typeof v!=="number"||!Number.isSafeInteger(v)||v<0||v>10000000)throw Error("Missing usage data");return v;};
const breakers=new Map<string,{failures:number;until:number}>();
export function providerFactory(env:Env,feature:string):AIProvider {
 if(env("AI_ENABLED")!=="true")throw Error("AI disabled");
 const name=env("AI_PROVIDER")??"",development=env("AI_DEVELOPMENT")==="true";
 const maxInput=integer(env,"AI_MAX_INPUT_TOKENS",16000,2000,32000);
 const maxOutput=integer(env,"AI_MAX_OUTPUT_TOKENS",1200,256,4000);
 const timeout=integer(env,"AI_REQUEST_TIMEOUT",12000,1000,15000);
 const daily=integer(env,"AI_DAILY_BUDGET",0,0,1000000000);
 const monthly=integer(env,"AI_MONTHLY_BUDGET",0,0,10000000000);
 const complex=["ai_goal_generation","ai_quiz_generation","ai_course_analysis","ai_research_summary"].includes(feature);
 const model=(complex?env("AI_COMPLEX_MODEL"):undefined)??env("AI_MODEL")??"";
 const allowed=(env("AI_ALLOWED_MODELS")??"").split(",").map(s=>s.trim());
 const local=development && env("AI_LOCAL_TEST_ONLY")==="true";
 if(name==="mock"&&local){
  return {name,model:"mock-v2",maxInput,maxOutput,cost:0,daily,monthly,async generate(system,data){
   const payload=JSON.parse(data);
   // This is a deterministic fixture provider, not an AI model. Never use real student data.
   const ct=payload.context?.goal;
   const text="TEST FIXTURE — "+(ct?.day?.topic??"general education")+". "+payload.question;
   if(feature==="ai_quiz_generation")return {value:{text:"TEST FIXTURE quiz",references:[],followups:[],questions:Array.from({length:payload.quiz_count},(_,i)=>({question:"Fixture question "+(i+1),choices:payload.quiz_type==="true_false"?["True","False"]:["A","B","C","D"],correct:i%(payload.quiz_type==="true_false"?2:4),explanation:"Fixture explanation"}))},inputTokens:0,outputTokens:0};
   if(feature==="ai_goal_generation")return {value:{text:"TEST FIXTURE roadmap preview",references:[],followups:[],enhancements:payload.base_phases.map((_:unknown,i:number)=>({index:i,practice:"Fixture practice "+(i+1)}))},inputTokens:0,outputTokens:0};
   return {value:{text,references:[],followups:["Summarize the concept"]},inputTokens:0,outputTokens:0};
  }};
 }
 if(!model||!allowed.includes(model)||!/^[a-zA-Z0-9_.:-]{1,100}$/.test(model))throw Error("Model not approved");
 let run:(system:string,data:string)=>Promise<AIResult>,cost=0;
 if(name==="openai"&&!development&&env("AI_HOSTED_APPROVED")==="true"&&env("OPENAI_API_KEY")){
  // Operator-maintained official per-million-token USD prices, per allowed model.
  const prices=JSON.parse(env("AI_MODEL_PRICES")??"{}")[model];
  if(!prices||typeof prices.input!=="number"||typeof prices.output!=="number"||!Number.isFinite(prices.input)||!Number.isFinite(prices.output)||prices.input<=0||prices.output<=0||!daily||!monthly)throw Error("Configure cost caps and model prices");
  cost=Math.ceil(maxInput*prices.input+maxOutput*prices.output);
  if(!Number.isSafeInteger(cost)||cost>daily||cost>monthly)throw Error("Budget too small for one request");
  run=async(system,data)=>{
   const j=await post("https://api.openai.com/v1/responses",{Authorization:"Bearer "+env("OPENAI_API_KEY")},{model,instructions:system,input:data,store:false,max_output_tokens:maxOutput,text:{format:{type:"json_object"}}},timeout);
   if(j.status!=="completed"||!Array.isArray(j.output))throw Error("Incomplete provider response");
   const value=j.output.flatMap((o:{content?:{type:string;text?:string}[]})=>o.content??[]).filter((c:{type:string})=>c.type==="output_text").map((c:{text?:string})=>c.text??"").join("");
   return {value:JSON.parse(value),inputTokens:tokens(j.usage?.input_tokens),outputTokens:tokens(j.usage?.output_tokens)};
  };
 }else if(name==="ollama"&&local){
  run=async(system,data)=>{
   const j=await post("http://host.docker.internal:11434/api/chat",{}, {model,messages:[{role:"system",content:system},{role:"user",content:data}],stream:false,format:"json",options:{num_predict:maxOutput,num_ctx:maxInput}},timeout);
   return {value:JSON.parse(j.message.content),inputTokens:tokens(j.prompt_eval_count),outputTokens:tokens(j.eval_count)};
  };
 }else throw Error("AI provider not permitted");
 const key=name+":"+model;
 return {name,model,maxInput,maxOutput,cost,daily,monthly,async generate(system,data){
  if(bytes(system)+bytes(data)+512>maxInput)throw Error("Input budget exceeded");
  const previous=breakers.get(key);
  if(previous&&previous.until>Date.now())throw Error("Provider cooling down");
  try{const r=await run(system,data);if(r.inputTokens>maxInput||r.outputTokens>maxOutput)throw Error("Provider usage exceeded bounds");breakers.delete(key);return r;}
  catch(e){const failures=(previous?.until&&Date.now()>previous.until?0:previous?.failures??0)+1;breakers.set(key,{failures,until:failures>=3?Date.now()+60000:0});throw e;}
 }};
}
// Gemini's terms exclude applications likely to be accessed by minors. This
// isolated fixture adapter is deliberately not registered in providerFactory.
// No student endpoint can invoke it, even with an environment flag.
export async function geminiSyntheticFixture(env:Env,system:string,data:string):Promise<AIResult>{
 if(env("AI_DEVELOPMENT")!=="true"||env("AI_LOCAL_TEST_ONLY")!=="true"||env("AI_GEMINI_TERMS_APPROVED")!=="true"||!env("GEMINI_API_KEY"))throw Error("Gemini not permitted");
 const model=env("AI_MODEL")??"";
 if(!/^gemini-[a-z0-9.-]+$/.test(model)||!(env("AI_ALLOWED_MODELS")??"").split(",").includes(model))throw Error("Model not approved");
 const j=await post("https://generativelanguage.googleapis.com/v1beta/models/"+model+":generateContent",{"x-goog-api-key":env("GEMINI_API_KEY")!},{systemInstruction:{parts:[{text:system}]},contents:[{parts:[{text:data}]}],generationConfig:{responseMimeType:"application/json",maxOutputTokens:1000}},12000);
 return {value:JSON.parse(j.candidates[0].content.parts.map((p:{text:string})=>p.text).join("")),inputTokens:tokens(j.usageMetadata.promptTokenCount),outputTokens:tokens(j.usageMetadata.candidatesTokenCount)};
}
