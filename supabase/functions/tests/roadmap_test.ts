import { test } from "node:test";
import assert from "node:assert/strict";
import {input,template,plan,validatePhases} from "../_shared/ai/roadmap.ts";
import {provider,prompt} from "../_shared/ai/providers.ts";
const base={domain:"python",objective:"Learn Python",duration:4,daily_minutes:60,start_date:"2026-12-21",level:"beginner",language:"English"};
for(const duration of [4,365])test(`all ${duration} days immediately available`,()=>{
 const g=input({...base,duration});const p=plan(g,template(g,[]),[]);
 assert.equal(p.days.length,duration);assert.equal(p.days.at(-1)?.day_number,duration);
 for(const d of p.days)assert.equal(d.tasks.reduce((sum,t)=>sum+t.duration_minutes,0),d.total_minutes);
});
test("schedule and rest days fit available time",()=>{
 const g=input({...base,duration:14,weekend_minutes:30,rest_days:[0]});const p=plan(g,template(g,[]),[]);
 assert.equal(p.days.filter(d=>d.total_minutes===0).length,2);
 assert.equal(p.planned_minutes,10*60+2*30);
});
test("invalid duration, domain, date, time rejected",()=>{
 for(const extra of [{duration:3},{duration:366},{domain:"python,java"},{daily_minutes:0},{start_date:"2026-02-30"},{rest_days:[0,1,2,3,4,5,6]}])assert.throws(()=>input({...base,...extra}));
});
test("model cannot invent resource IDs or duplicate concepts",()=>{
 assert.throws(()=>validatePhases({phases:[{topic:"A",objective:"B",practice:"C",resource_ids:["unknown"]},{topic:"B",objective:"B",practice:"C",resource_ids:[]}]},[],4));
 assert.throws(()=>validatePhases({phases:[{topic:"A",objective:"B",practice:"C",resource_ids:[]},{topic:"A",objective:"B",practice:"C",resource_ids:[]}]},[],4));
});
test("mock provider and config policy",async()=>{
 const g=input(base), ai=provider(k=>({AI_PROVIDER:"mock",AI_DEVELOPMENT:"true"} as Record<string,string>)[k]);
 const r=await ai.generate("",g,[]);assert.equal(r.inputTokens,0);assert.ok(validatePhases(r.value,[],4).length);
 assert.throws(()=>provider(k=>({AI_PROVIDER:"gemini",AI_MODEL:"gemini-3.1-flash-lite",GEMINI_API_KEY:"fake"} as Record<string,string>)[k]));
 assert.throws(()=>provider(k=>({AI_PROVIDER:"openai",AI_MODEL:"unknown",AI_HOSTED_APPROVED:"true",OPENAI_API_KEY:"fake"} as Record<string,string>)[k]));
});
test("private course excluded from hosted prompt",()=>{
 const g=input({...base,course:"private secret",course_modules:"private module",objective:"Learn Python contact xyz@example.com",course_url:"https://example.com/course"});
 const p=prompt(g,[]);assert.ok(!p.includes("private secret"));assert.ok(!p.includes("private module"));assert.ok(!p.includes("xyz@example.com"));assert.ok(!p.includes("example.com/course"));
});
test("manual remaining modules incorporated without inventing links",()=>{
 const g=input({...base,resource_preference:"owned",course_modules:"Introduction\nFunctions",completed_modules:"Introduction"});
 assert.equal(template(g,[])[0].topic,"Functions");
});

import {feature,safeText,validateAnswer} from "../_shared/ai/assistant.ts";
test("assistant inputs reject credentials and unverified URLs",()=>{
 assert.throws(()=>safeText("password: mysecret"));
 assert.throws(()=>safeText("https://example.com/private"));
 assert.throws(()=>feature("unknown"));
 assert.throws(()=>validateAnswer("assistant",{answer:"https://example.com"}));
 assert.deepEqual(validateAnswer("assistant",{answer:"Review concepts."}),{answer:"Review concepts."});
});
test("quiz output validates each choice and answer",()=>{
 const questions=[1,2,3].map(i=>({question:"Q"+i,choices:["A","B","C","D"],correct:1,explanation:"B"}));
 assert.deepEqual(validateAnswer("quiz",{questions}),{questions});
 assert.throws(()=>validateAnswer("quiz",{questions:[...questions,{...questions[0]}]}));
 assert.throws(()=>validateAnswer("quiz",{questions:questions.map(q=>({...q,correct:4}))}));
});
