import {test} from "node:test";
import assert from "node:assert/strict";
import {providerFactory} from "../_shared/personal_ai/provider.ts";
import {ContextBuilder,parseRequest,validateResponse,redact,fingerprint,AIRoadmapGenerator} from "../_shared/personal_ai/assistant.ts";
import {input,template} from "../_shared/ai/roadmap.ts";
const env=(k:string)=>({AI_ENABLED:"true",AI_PROVIDER:"mock",AI_DEVELOPMENT:"true",AI_LOCAL_TEST_ONLY:"true",AI_MAX_INPUT_TOKENS:"16000"} as Record<string,string>)[k];
const request=(mode="ask",extra:Record<string,unknown>={})=>parseRequest({thread_id:"00000000-0000-4000-8000-000000000001",request_key:"00000000-0000-4000-8000-000000000002",question:"Explain this topic",mode,...extra});
const raw={context:{goal:{day:{topic:"Linear regression"},selected_day:365,today_day:1}},history:[{role:"user",text:"Earlier topic"}],memories:[],resources:[{id:"python",title:"Python",url:"https://docs.python.org/",topics:["python"],language:"English",difficulty:"beginner"}],opportunities:[]};
test("disabled and public development providers fail closed",()=>{
 assert.throws(()=>providerFactory(()=>undefined,"ai_assistant"));
 assert.throws(()=>providerFactory(k=>k==="AI_LOCAL_TEST_ONLY"?"false":env(k),"ai_assistant"));
 assert.throws(()=>providerFactory(k=>k==="AI_PROVIDER"?"gemini":env(k),"ai_assistant"));
 assert.throws(()=>providerFactory(k=>k==="AI_PROVIDER"?"openai":env(k),"ai_assistant"));
});
test("general/learning and language context use mock, selected day is not today",async()=>{
 const req=request("learn",{language:"Telugu"}),provider=providerFactory(env,req.feature),ctx=new ContextBuilder().build(req,raw,provider);
 assert.match(ctx.data,/"selected_day":365/);assert.match(ctx.data,/"today_day":1/);assert.match(ctx.data,/Telugu/);
 const output=validateResponse(req,(await provider.generate(ctx.system,ctx.data)).value,ctx);
 assert.match(String(output.body.text),/Linear regression/);
 assert(!ctx.data.includes("https://docs.python.org/"));
});
test("validate request shape, fingerprint, redact credentials",async()=>{
 assert.throws(()=>request("toString"));assert.throws(()=>request("ask",{quiz_count:11}));
 assert.throws(()=>request("ask",{question:"a".repeat(4001)}));
 assert(!redact("email a@foo.com OTP:123456 password=secret sk-abcdefghijk").includes("secret"));
 assert.equal(await fingerprint(request()),await fingerprint(request()));
 assert.notEqual(await fingerprint(request()),await fingerprint(request("coding")));
});
test("trusted references only, reject output hyperlinks and unknown ids",()=>{
 const req=request(),ctx=new ContextBuilder().build(req,raw,providerFactory(env,req.feature));
 assert.throws(()=>validateResponse(req,{text:"a",references:["x"],followups:[]},ctx));
 assert.throws(()=>validateResponse(req,{text:"https://evil.example",references:[],followups:[]},ctx));
 assert.throws(()=>validateResponse(req,{text:"[click](javascript:evil)",references:[],followups:[]},ctx));
 const out=validateResponse(req,{text:"See source",references:["python"],followups:[]},ctx);
 assert.equal((out.body.references as {url:string}[])[0].url,"https://docs.python.org/");
});
test("quiz answer key withheld before grading; invalid duplicates rejected",async()=>{
 const req=request("quiz"),p=providerFactory(env,req.feature),ctx=new ContextBuilder().build(req,raw,p);
 const out=validateResponse(req,(await p.generate(ctx.system,ctx.data)).value,ctx);
 assert(!JSON.stringify(out.body).includes('"correct"'));assert(!JSON.stringify(out.body).includes('"explanation"'));
 assert.equal((out.quiz as unknown[]).length,3);
 assert.throws(()=>validateResponse(req,{text:"quiz",references:[],followups:[],questions:[{question:"x"}]},ctx));
});
test("research and opportunity without verified records are honest",()=>{
 for(const mode of ["research","opportunity","news"]){const req=request(mode),ctx=new ContextBuilder().build(req,{},providerFactory(env,req.feature));
 const v=validateResponse(req,{text:"Invented opportunity",references:[],followups:[]},ctx);assert.match(String(v.body.text),/No verified source/);}
});
test("AI enhancement preserves all days, minutes and supplied course modules",()=>{
 const g=input({domain:"python",objective:"Improve coding",duration:365,daily_minutes:45,start_date:"2026-12-22",level:"beginner",language:"English",resource_preference:"owned",course_modules:"Variables\nLoops\nTesting",completed_modules:"Variables",rest_days:[0],weekend_minutes:30});
 const phases=template(g,[]),p=new AIRoadmapGenerator(phases.map((_,index)=>({index,practice:"Extra "+index}))).generate(g,[]);
 assert.equal(p.days.length,365);assert.equal(p.days[0].day_number,1);assert.equal(p.days[364].day_number,365);
 assert(p.phases.some(x=>x.objective.includes("Loops")));assert(p.phases.some(x=>x.objective.includes("Testing")));
 assert(!p.phases.some(x=>x.objective.includes("Variables")));
 assert.equal(p.planned_minutes,p.days.reduce((a,d)=>a+d.total_minutes,0));
 assert.throws(()=>new AIRoadmapGenerator([]).generate(g,[]));
});
test("input size and context relevance are bounded",()=>{
 const req=request(),provider=providerFactory(env,req.feature);
 const ctx=new ContextBuilder().build(req,{...raw,history:Array.from({length:100},()=>({role:"user",text:"x".repeat(1000)}))},provider);
 assert(ctx.data.length<16000);assert.throws(()=>new ContextBuilder().build(req,{context:{goal:"x".repeat(20000)}},provider));
});
test("hosted model and costs must be explicitly configured",()=>{
 const e:Record<string,string>={AI_ENABLED:"true",AI_PROVIDER:"openai",AI_HOSTED_APPROVED:"true",AI_MODEL:"gpt-5.4-mini",AI_ALLOWED_MODELS:"gpt-5.4-mini",OPENAI_API_KEY:"fixture",AI_MODEL_PRICES:'{"gpt-5.4-mini":{"input":0.75,"output":4.5}}',AI_DAILY_BUDGET:"100000",AI_MONTHLY_BUDGET:"1000000"};
 const model=providerFactory(k=>e[k],"ai_assistant");assert.equal(model.cost,17400);assert.equal(model.name,"openai");
 delete e.AI_MODEL_PRICES;assert.throws(()=>providerFactory(k=>e[k],"ai_assistant"));
});
test("true/false quiz has two choices and no leaked answer",async()=>{
 const req=request("quiz",{quiz_type:"true_false",quiz_count:2}),p=providerFactory(env,req.feature),ctx=new ContextBuilder().build(req,raw,p);
 const out=validateResponse(req,(await p.generate(ctx.system,ctx.data)).value,ctx);
 assert.equal((out.body.questions as {choices:string[]}[])[0].choices.length,2);
 assert(!JSON.stringify(out.body).includes('"correct"'));
});
test("hosted adapter makes a fixed, non-storing, tool-free request (mock transport)",async()=>{
 const e:Record<string,string>={AI_ENABLED:"true",AI_PROVIDER:"openai",AI_HOSTED_APPROVED:"true",AI_MODEL:"gpt-5.4-mini",AI_ALLOWED_MODELS:"gpt-5.4-mini",OPENAI_API_KEY:"fixture",AI_MODEL_PRICES:'{"gpt-5.4-mini":{"input":0.75,"output":4.5}}',AI_DAILY_BUDGET:"100000",AI_MONTHLY_BUDGET:"1000000"};
 const actualFetch=globalThis.fetch;let calls=0;
 try{
  globalThis.fetch=async(u,opts)=>{
   calls++;assert.equal(u,"https://api.openai.com/v1/responses");
   const b=JSON.parse(String(opts?.body));assert.equal(b.store,false);assert.equal(b.model,"gpt-5.4-mini");assert(!b.tools);assert.equal(opts?.redirect,"error");
   return Response.json({status:"completed",output:[{content:[{type:"output_text",text:JSON.stringify({text:"Example",references:[],followups:[]})}]}],usage:{input_tokens:100,output_tokens:20}});
  };
  const p=providerFactory(k=>e[k],"ai_assistant");
  const result=await p.generate("Fixture system","Fixture question");
  assert.deepEqual(result,{value:{text:"Example",references:[],followups:[]},inputTokens:100,outputTokens:20});assert.equal(calls,1);
 }finally{globalThis.fetch=actualFetch;}
});
test("provider failures are bounded and circuit breaker does not fall back",async()=>{
 const e:Record<string,string>={AI_ENABLED:"true",AI_PROVIDER:"openai",AI_HOSTED_APPROVED:"true",AI_MODEL:"gpt-5.4-mini-fixture-breaker",AI_ALLOWED_MODELS:"gpt-5.4-mini-fixture-breaker",OPENAI_API_KEY:"fixture",AI_MODEL_PRICES:'{"gpt-5.4-mini-fixture-breaker":{"input":0.75,"output":4.5}}',AI_DAILY_BUDGET:"100000",AI_MONTHLY_BUDGET:"1000000"};
 const original=globalThis.fetch;let count=0;
 try{
  globalThis.fetch=async()=>{count++;return new Response("Provider down",{status:503});};
  const p=providerFactory(k=>e[k],"ai_assistant");
  for(let i=0;i<4;i++)await assert.rejects(p.generate("fixture","fixture"));
  assert.equal(count,3);
 }finally{globalThis.fetch=original;}
});
