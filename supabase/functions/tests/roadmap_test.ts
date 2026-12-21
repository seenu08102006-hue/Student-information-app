import { test } from "node:test";
import assert from "node:assert/strict";
import {input,template,plan,TemplateRoadmapGenerator, type RoadmapGenerator} from "../_shared/ai/roadmap.ts";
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

const generator:RoadmapGenerator=new TemplateRoadmapGenerator();
test("manual course modules stay in order, skip completed and never disappear in short plans",async()=>{
 const modules=["Introduction","Functions","Collections","Testing","Project","Advanced"];
 const g=input({...base,resource_preference:"owned",course_modules:modules.join("\n"),completed_modules:"Introduction",rest_days:[1,2]});
 const p=await generator.generate(g,[]);
 const objectives=p.phases.map(x=>x.objective).join(" ");
 assert.ok(!objectives.includes("Introduction"));
 for(const m of modules.slice(1))assert.ok(objectives.includes(m));
 assert.equal(p.days.length,4);
 assert.ok(!objectives.includes("Variables and data types"));
});
test("free curated resources only; deterministic without models or network",async()=>{
 const g=input(base);
 const resources=[{id:"free",title:"Python",url:"https://docs.python.org/3/tutorial/",topics:["python","functions"],difficulty:"beginner",language:"English",paid:false},{id:"paid",title:"Paid",url:"https://example.com",topics:["python"],difficulty:"beginner",language:"English",paid:true}];
 const p=await generator.generate(g,resources);
 assert.deepEqual(p,await generator.generate(g,resources));
 assert.deepEqual(p.resources.map(x=>x.id),["free"]);
 assert.ok(p.days.some(d=>d.learning_objective.includes("Small application")));
});
test("no study day and empty manual course are rejected",async()=>{
 await assert.rejects(async()=>generator.generate(input({...base,rest_days:[1,2,3,4]}),[]));
 await assert.rejects(async()=>generator.generate(input({...base,resource_preference:"owned"}),[]));
 assert.throws(()=>input({...base,resource_preference:"paid"}));
});

import {readFileSync} from "node:fs";
test("Phase 1 generation has no external provider path and assistant is retired",()=>{
 const edge=readFileSync(new URL("../generate-roadmap/index.ts",import.meta.url),"utf8");
 const assistant=readFileSync(new URL("../goal-assistant/index.ts",import.meta.url),"utf8");
 assert.ok(edge.includes("new TemplateRoadmapGenerator()"));
 assert.doesNotMatch(edge,/AI_ENABLED|use_ai|providers\.ts|sp_ai_reserve|\.generate\(prompt/);
 assert.doesNotMatch(assistant,/fetch\(|provider\(|Deno\.env/);
 assert.ok(assistant.includes("410"));
});
