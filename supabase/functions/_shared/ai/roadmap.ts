export type GoalInput = { domain:string; objective:string; duration:number; daily_minutes:number; start_date:string; level:string; learned:string; language:string; schedule:string; course:string; reminder:string; paid:boolean; weekend_minutes:number; rest_days:number[]; resource_preference:string; budget:number; course_url:string; course_modules:string; course_platform:string; instructor:string; course_duration:string; completed_modules:string };
export type Resource = {id:string; title:string; url:string; topics:string[]; difficulty:string; language:string; paid?:boolean};
export type Phase = {topic:string; objective:string; practice:string; resource_ids:string[]};
export const text = (v:unknown,max:number,required=false):string => {
 if(typeof v!=="string" || v.length>max || (required && !v.trim())) throw Error("Invalid text field");
 return v.trim();
};
export function input(raw:unknown):GoalInput {
 if(!raw || typeof raw!=="object" || Array.isArray(raw)) throw Error("Invalid goal");
 const r=raw as Record<string,unknown>, duration=r.duration, daily=r.daily_minutes;
 if(typeof duration!=="number" || !Number.isInteger(duration)||duration<4||duration>365||typeof daily!=="number"||!Number.isInteger(daily)||daily<15||daily>720) throw Error("Use 4–365 days and 15–720 minutes per day.");
 const date=text(r.start_date,10,true);
 if(!/^\d{4}-\d{2}-\d{2}$/.test(date)||!Number.isFinite(Date.parse(date))||new Date(date).toISOString().slice(0,10)!==date) throw Error("Invalid start date");
 const domain=text(r.domain,80,true);
 if(/[,;\n/]/.test(domain)) throw Error("Choose one domain.");
 const level=text(r.level,30,true); if(!["complete beginner","beginner","intermediate","advanced"].includes(level)) throw Error("Invalid skill level");
 const reminder=text(r.reminder??"",5); if(reminder&&!/^([01]\d|2[0-3]):[0-5]\d$/.test(reminder)) throw Error("Invalid reminder time");
 const weekend=r.weekend_minutes??daily, rest=r.rest_days??[];
 if(typeof weekend!=="number"||!Number.isInteger(weekend)||weekend<15||weekend>720||!Array.isArray(rest)||rest.length>6||rest.some(d=>!Number.isInteger(d)||d<0||d>6)||new Set(rest).size!==rest.length)throw Error("Invalid weekly schedule");
 const preference=text(r.resource_preference??"free",12);if(!["free","owned","mixed"].includes(preference))throw Error("Invalid resource preference");
 const budget=r.budget??0;if(typeof budget!=="number"||!Number.isFinite(budget)||budget<0||budget>1000000)throw Error("Invalid budget");
 const courseUrl=text(r.course_url??"",2000);if(courseUrl){const u=new URL(courseUrl);if(u.protocol!=="https:"||u.username||u.password)throw Error("Use a public HTTPS course URL");}
 return {domain,objective:text(r.objective,500,true),duration,daily_minutes:daily,start_date:date,level,learned:text(r.learned??"",1000),language:text(r.language,50,true),schedule:text(r.schedule??"",200),course:text(r.course??"",2000),reminder,paid:false,weekend_minutes:weekend,rest_days:rest,resource_preference:preference,budget,course_url:courseUrl,course_modules:text(r.course_modules??"",3000),course_platform:text(r.course_platform??"",100),instructor:text(r.instructor??"",100),course_duration:text(r.course_duration??"",100),completed_modules:text(r.completed_modules??"",1000)};
}
const curricula:Record<string,string[]> = {
 ai:["Python and linear algebra","Data preparation","Supervised learning","Model evaluation","Neural networks","Responsible AI","End-to-end AI project"],
 ml:["Data and statistics","Regression","Classification","Trees and ensembles","Feature engineering","Evaluation and tuning","ML project"],
 deep_learning:["Tensors and gradients","Neural network foundations","Training and optimization","Convolutional networks","Sequence models","Evaluation","Deep learning project"],
 generative_ai:["Language model foundations","Prompting and evaluation","Embeddings","Retrieval augmented generation","Structured outputs","Safety and cost","Generative AI project"],
 agentic_ai:["LLM foundations","Tool interfaces","State and orchestration","Planning","Evaluation","Safety and guardrails","Agent project"],
 data_science:["Python and data manipulation","Exploratory analysis","Statistics","Visualization","Predictive models","Evaluation","Data science project"],
 cybersecurity:["Networking fundamentals","Operating system security","Threat modeling","Secure coding","Defensive monitoring","Incident response","Defensive security project"],
 cloud:["Networking and identity","Compute and storage","Databases","Infrastructure as code","Monitoring","Security and cost","Cloud project"],
 devops:["Linux and Git","Build and test automation","Containers","CI/CD","Infrastructure as code","Observability","Deployment project"],
 mlops:["Model development","Data versioning","Experiment tracking","Model packaging","CI/CD","Monitoring","MLOps project"],
 software:["Requirements","Design and data modeling","Version control","Implementation","Testing","Deployment","Software project"],
 dsa:["Complexity","Arrays and strings","Stacks and queues","Trees","Graphs","Dynamic programming","Problem solving"],
 java:["Java syntax","Object oriented programming","Collections","Exceptions","Streams","Testing","Java project"],
 design:["User research","Interaction design","Wireframes","Visual hierarchy","Prototyping","Usability testing","Design project"],
 management:["Business fundamentals","Market research","Finance","Operations","Strategy","Presentation","Business project"],
 research:["Research question","Literature review","Research methods","Data collection","Analysis","Ethics and citations","Research report"],
 python:["Variables and data types","Control flow","Functions","Collections","Files and exceptions","Modules and testing","Small application"],
 web:["HTML structure","CSS layout","Responsive design","JavaScript fundamentals","DOM and events","Accessibility","Build a website"],
 flutter:["Dart fundamentals","Widgets and layout","State and navigation","Networking","Persistence","Widget tests","Build an app"],
};
// Pure, deterministic scheduling inputs. New generators can implement the same contract later.
export interface RoadmapGenerator {
 generate(goal:GoalInput, resources:Resource[]): ReturnType<typeof plan> | Promise<ReturnType<typeof plan>>;
}
export class TemplateRoadmapGenerator implements RoadmapGenerator {
 generate(goal:GoalInput, resources:Resource[]):ReturnType<typeof plan>{
  const curated=resources.filter(r=>!r.paid && r.language.toLowerCase()===goal.language.toLowerCase());
  return plan(goal,template(goal,curated),curated);
 }
}
export function template(g:GoalInput, resources:Resource[]):Phase[] {
 const base=curricula[g.domain.toLowerCase()]??["Core concepts","Foundational methods","Applied practice","Intermediate concepts","Integration","Assessment","Final project"];
 const normalized=(s:string)=>s.trim().toLowerCase();
 const completed=new Set(g.learned.split(/[,;\n]/).map(normalized).filter(Boolean));
 const courseDone=new Set(g.completed_modules.split(/[,;\n]/).map(normalized).filter(Boolean));
 const owned=g.resource_preference==="owned"||g.resource_preference==="mixed";
 const modules=g.course_modules.split(/\n/).map(s=>s.trim()).filter(Boolean);
 if(owned&&!modules.length)throw Error("Enter course curriculum");
 const remaining=owned?modules.filter(s=>!courseDone.has(normalized(s))):base.filter(t=>!completed.has(normalized(t)));
 const seen=new Set<string>();
 const topics=remaining.filter(t=>{const k=normalized(t);if(seen.has(k))return false;seen.add(k);return true;});
 if(!topics.length)topics.push("Applied practice","Final review");
 const studyDays=Array.from({length:g.duration},(_,i)=>new Date(Date.parse(g.start_date)+i*86400000)).filter(d=>!g.rest_days.includes(d.getUTCDay())).length;
 if(!studyDays)throw Error("Select at least one study day");
 // Group rather than drop topics when the time budget is short.
 const count=Math.min(20,studyDays,topics.length);
 return Array.from({length:count},(_,i)=>{
  const group=topics.slice(Math.floor(i*topics.length/count),Math.floor((i+1)*topics.length/count));
  const topic=group[0]+(group.length>1?" + "+(group.length-1)+" modules":"");
  const objective="Explain and apply: "+group.join("; ");
  const words=new Set(group.join(" ").toLowerCase().match(/[a-z0-9]+/g)??[]);
  const matching=resources.filter(r=>!r.paid&&(r.difficulty===g.level||g.level==="beginner"||g.level==="complete beginner"))
    .map(r=>({r,score:r.topics.join(" ").toLowerCase().split(/\W+/).filter(w=>words.has(w)&&w.length>2).length}))
    .sort((a,b)=>b.score-a.score).slice(0,2).map(x=>x.r.id);
  return {topic,objective,practice:"Practice each assigned module: "+group.join("; "),resource_ids:matching};
 });
}
export function validatePhases(raw:unknown,resources:Resource[],days:number):Phase[] {
 if(!raw||typeof raw!=="object"||!Array.isArray((raw as {phases?:unknown}).phases)) throw Error("Invalid curriculum");
 const phases=(raw as {phases:unknown[]}).phases;
 if(phases.length<1||phases.length>Math.min(20,days)) throw Error("Invalid phase count");
 const seen=new Set<string>(), allowed=new Set(resources.map(r=>r.id));
 return phases.map(p=>{
  if(!p||typeof p!=="object"||Array.isArray(p)) throw Error("Invalid phase");
  const x=p as Record<string,unknown>, topic=text(x.topic,120,true), objective=text(x.objective,250,true), practice=text(x.practice,350,true);
  if(seen.has(topic.toLowerCase())||[topic,objective,practice].some(s=>/https?:\/\/|www\./i.test(s))) throw Error("Duplicate topic or unverified URL");
  seen.add(topic.toLowerCase());
  if(!Array.isArray(x.resource_ids)||x.resource_ids.length>5||x.resource_ids.some(id=>typeof id!=="string"||!allowed.has(id))) throw Error("Invalid resource reference");
  return {topic,objective,practice,resource_ids:[...new Set(x.resource_ids as string[])]};
 });
}
export function plan(g:GoalInput,phases:Phase[],resources:Resource[]) {
 const dates=Array.from({length:g.duration},(_,i)=>new Date(Date.parse(g.start_date)+i*86400000));
 const studyDates=dates.filter(d=>!g.rest_days.includes(d.getUTCDay()));
 if(!studyDates.length)throw Error("Select at least one study day");
 let studyIndex=0;
 const days=dates.map((d,i)=>{
  const date=d.toISOString().slice(0,10);
  if(g.rest_days.includes(d.getUTCDay()))return {day_number:i+1,date,topic:"Rest day",learning_objective:"Rest and recover",total_minutes:0,tasks:[]};
  const phase=phases[Math.min(phases.length-1,Math.floor(studyIndex*phases.length/studyDates.length))], last=studyIndex===studyDates.length-1, revision=(studyIndex+1)%7===0;
  studyIndex++;
  const minutes=[0,6].includes(d.getUTCDay())?g.weekend_minutes:g.daily_minutes;
  const learn=Math.floor(minutes*.4), practice=Math.floor(minutes*.4), review=minutes-learn-practice;
  return {day_number:i+1,date,topic:phase.topic,learning_objective:phase.objective,total_minutes:minutes,tasks:[
   {title:(revision?"Revise: ":"Study: ")+phase.objective,type:"learning",duration_minutes:learn,resource_ids:phase.resource_ids},
   {title:last?"Complete the final project: "+g.objective+"; "+phase.practice:phase.practice,type:last?"project":"practice",duration_minutes:practice,resource_ids:[]},
   {title:"Summarize key concepts and test yourself",type:"assessment",duration_minutes:review,resource_ids:[]}
  ]};
 });
 return {phases,days,planned_minutes:days.reduce((a,d)=>a+d.total_minutes,0),resources:resources.filter(r=>phases.some(p=>p.resource_ids.includes(r.id))),outcome:"Work toward "+g.objective,notice:resources.length?"":"No verified resources match these preferences. You can use your own course.",scope_note:"This is a study plan, not a guarantee of mastery. Adjust the scope if the available time is insufficient."};
}
