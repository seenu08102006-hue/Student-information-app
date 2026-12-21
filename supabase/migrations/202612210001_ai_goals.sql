-- Repeatable, applied AFTER schema.sql, in the same transaction.
create table if not exists public.sp_ai_feature_config (
 feature text primary key, enabled boolean not null default false,
 free_limit integer not null default 0 check(free_limit>=0),
 pro_limit integer not null default 0 check(pro_limit>=0),
 period text not null default 'month' check(period in ('day','month'))
);
insert into public.sp_ai_feature_config(feature,free_limit,pro_limit,period) values
 ('goal_planner',0,5,'month'),('roadmap',1,5,'month'),('resources',0,0,'month'),
 ('course_analysis',0,5,'month'),('assistant',0,30,'day'),('practice',0,0,'month'),
 ('quiz',0,20,'month'),('projects',0,0,'month'),('revision',0,0,'month'),
 ('skill_gap',0,0,'month'),('internship_matching',0,0,'month'),('hackathon_matching',0,0,'month'),
 ('contest_matching',0,0,'month'),('news_summary',0,0,'month'),('paper_summary',0,0,'month'),
 ('resume_analysis',0,0,'month'),('interview',0,0,'month'),('career',0,0,'month')
 on conflict do nothing;
create table if not exists public.sp_ai_prompt_versions (
 feature text not null, version integer not null, schema_version integer not null,
 primary key(feature,version)
);
insert into public.sp_ai_prompt_versions values ('goal_planner',1,1) on conflict do nothing;
create table if not exists public.sp_ai_privacy (
 user_id uuid primary key references auth.users(id) on delete cascade,
 external_provider text check(external_provider in ('openai','gemini')),
 adult_confirmed boolean not null default false,
 personalization boolean not null default false,
 updated_at timestamptz not null default now()
);
create table if not exists public.sp_learning_resources (
 id text primary key, title text not null, instructor text not null,
 url text not null check(url like 'https://%'), platform text not null,
 domain text not null, topics text[] not null default '{}', difficulty text not null,
 language text not null, minutes integer check(minutes>0), paid boolean not null default false,
 price numeric check(price>=0), verified_at date not null, available boolean not null default true,
 source text not null, quality integer not null default 50 check(quality between 0 and 100)
);
create index if not exists sp_resources_domain on public.sp_learning_resources(domain,language,available);
create index if not exists sp_resources_fts on public.sp_learning_resources using gin(to_tsvector('simple',title || ' ' || domain));
insert into public.sp_learning_resources(id,title,instructor,url,platform,domain,topics,difficulty,language,verified_at,source,quality) values
 ('python-tutorial','Python Tutorial','Python Software Foundation','https://docs.python.org/3/tutorial/','Official documentation','python',array['python','programming','variables','functions'],'beginner','English','2026-12-21','Official publisher documentation',95),
 ('mdn-learn','Learn web development','MDN contributors','https://developer.mozilla.org/en-US/docs/Learn_web_development','Official documentation','web',array['html','css','javascript','web'],'beginner','English','2026-12-21','Official publisher documentation',95),
 ('flutter-docs','Flutter documentation','Flutter team','https://docs.flutter.dev/','Official documentation','flutter',array['flutter','dart','widgets','mobile'],'beginner','English','2026-12-21','Official publisher documentation',95)
 on conflict do nothing;
create table if not exists public.sp_goals (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 request_key uuid not null, domain text not null check(length(domain) between 1 and 80),
 objective text not null check(length(objective) between 1 and 500),
 duration integer not null check(duration between 4 and 365),
 daily_minutes integer not null check(daily_minutes between 15 and 720),
 start_date date not null, preferences jsonb not null default '{}',
 status text not null default 'draft' check(status in ('draft','active','paused','completed')),
 plan jsonb not null check(jsonb_typeof(plan)='object'),
 source text not null check(source in ('template','ai','mock')),
 prompt_version integer not null default 1, schema_version integer not null default 1,
 created_at timestamptz not null default now(), unique(user_id,request_key)
);
create unique index if not exists sp_one_active_goal on public.sp_goals(user_id) where status in ('draft','active','paused');
create table if not exists public.sp_goal_progress (
 goal_id uuid not null references public.sp_goals(id) on delete cascade,
 day_number integer not null check(day_number between 1 and 365),
 task_index integer not null check(task_index>=0), completed_at timestamptz not null default now(),
 state text not null default 'completed' check(state in ('completed','skipped','in_progress','rescheduled')), scheduled_date date, note text not null default '' check(length(note)<=4000),
 primary key(goal_id,day_number,task_index)
);
create table if not exists public.sp_ai_requests (
 user_id uuid not null references auth.users(id) on delete cascade,
 request_key uuid not null, feature text not null references public.sp_ai_feature_config(feature),
 provider text not null, model text not null, status text not null check(status in ('pending','success','failed')),
 reserved_microusd bigint not null check(reserved_microusd>=0),
 input_tokens integer not null default 0, output_tokens integer not null default 0,
 created_at timestamptz not null default now(), finished_at timestamptz,
 primary key(user_id,request_key)
);
create table if not exists public.sp_ai_budget_ledger (
 id bigint generated always as identity primary key, reserved_microusd bigint not null check(reserved_microusd>=0),
 created_at timestamptz not null default now()
);
create index if not exists sp_budget_ledger_time on public.sp_ai_budget_ledger(created_at);
create index if not exists sp_ai_requests_time on public.sp_ai_requests(created_at,feature,user_id);
-- Usage ledger doubles as cost audit. Failed/incomplete calls retain conservative
-- spending reservations, since a timeout may still incur provider charges.
create or replace function public.sp_ai_reserve(p_user uuid,p_key uuid,p_feature text,p_provider text,p_model text,p_cost bigint,p_daily bigint,p_monthly bigint)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare cfg sp_ai_feature_config; lim integer; since timestamptz; old sp_ai_requests;
begin
 perform pg_advisory_xact_lock(70123981);
 select * into old from sp_ai_requests where user_id=p_user and request_key=p_key;
 if found then
  if old.status='pending' and old.created_at<=now()-interval '5 minutes' then
   update sp_ai_requests set status='failed',finished_at=now() where user_id=p_user and request_key=p_key; return '{"status":"failed"}';
  end if;
  return jsonb_build_object('status',old.status);
 end if;
 select * into cfg from sp_ai_feature_config where feature=p_feature;
 if not found or not cfg.enabled then return '{"status":"disabled"}'; end if;
 if p_provider not in ('mock','ollama') and not exists(select 1 from sp_ai_privacy where user_id=p_user and adult_confirmed and personalization and external_provider=p_provider) then
 return '{"status":"consent_required"}'; end if;
 if p_feature='goal_planner' and exists(select 1 from sp_goals where user_id=p_user and status in ('draft','active','paused')) then return '{"status":"active_goal"}'; end if;
 if p_feature in ('assistant','quiz','course_analysis') and not coalesce((select public.sp_is_premium(p) from sp_profiles p where user_id=p_user),false) then return '{"status":"quota"}'; end if;
 if exists(select 1 from sp_ai_requests where user_id=p_user and status='pending' and created_at>now()-interval '5 minutes') then return '{"status":"busy"}'; end if;
 update sp_ai_requests set status='failed',finished_at=now() where user_id=p_user and status='pending' and created_at<=now()-interval '5 minutes';
 select case when coalesce((select public.sp_is_premium(p) from sp_profiles p where user_id=p_user),false) then cfg.pro_limit else cfg.free_limit end into lim;
 since := date_trunc(cfg.period,now() at time zone 'UTC') at time zone 'UTC';
 if (select count(*) from sp_ai_requests where user_id=p_user and feature=p_feature and status in ('pending','success') and created_at>=since)>=lim then return '{"status":"quota"}'; end if;
 if (select count(*) from sp_ai_requests where user_id=p_user and created_at>=now()-interval '1 minute')>=3 then return '{"status":"rate_limit"}'; end if;
 if p_cost<0 or p_daily<0 or p_monthly<0 or
 (select coalesce(sum(reserved_microusd),0) from sp_ai_budget_ledger where created_at>=(date_trunc('day',now() at time zone 'UTC') at time zone 'UTC'))+p_cost>p_daily or
 (select coalesce(sum(reserved_microusd),0) from sp_ai_budget_ledger where created_at>=(date_trunc('month',now() at time zone 'UTC') at time zone 'UTC'))+p_cost>p_monthly then return '{"status":"budget"}'; end if;
 insert into sp_ai_requests(user_id,request_key,feature,provider,model,status,reserved_microusd) values(p_user,p_key,p_feature,p_provider,p_model,'pending',p_cost);
 insert into sp_ai_budget_ledger(reserved_microusd) values(p_cost);
 return '{"status":"reserved"}';
end $$;
create or replace function public.sp_ai_finish(p_user uuid,p_key uuid,p_success boolean,p_input integer,p_output integer)
returns void language sql security definer set search_path=public,pg_temp as $$
 update sp_ai_requests set status=case when p_success then 'success' else 'failed' end,input_tokens=greatest(0,p_input),output_tokens=greatest(0,p_output),finished_at=now() where user_id=p_user and request_key=p_key and status='pending'
$$;
create or replace function public.sp_goal_create(p_user uuid,p_key uuid,p_input jsonb,p_plan jsonb,p_source text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare g sp_goals; n integer;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_user::text,0));
 select * into g from sp_goals where user_id=p_user and request_key=p_key;
 if found then return to_jsonb(g)-'user_id'; end if;
 n := (p_input->>'duration')::integer;
 if jsonb_typeof(p_plan->'days') is distinct from 'array' or jsonb_array_length(p_plan->'days')<>n then raise exception 'Invalid roadmap'; end if;
 insert into sp_goals(user_id,request_key,domain,objective,duration,daily_minutes,start_date,preferences,plan,source)
 values(p_user,p_key,p_input->>'domain',p_input->>'objective',n,(p_input->>'daily_minutes')::integer,(p_input->>'start_date')::date,p_input-'domain'-'objective'-'duration'-'daily_minutes'-'start_date',p_plan,p_source) returning * into g;
 return to_jsonb(g)-'user_id';
end $$;
create or replace function public.sp_goals_list()
returns jsonb language sql security definer set search_path=public,pg_temp as $$
 select jsonb_build_object('items',coalesce(jsonb_agg((to_jsonb(g)-'user_id')||jsonb_build_object('progress',coalesce((select jsonb_agg(jsonb_build_object('day',day_number,'task',task_index,'state',state,'date',scheduled_date,'note',note,'updated_at',completed_at)) from sp_goal_progress where goal_id=g.id),'[]'::jsonb)) order by g.created_at desc),'[]'::jsonb)) from sp_goals g where user_id=public.sp_uid()
$$;
create or replace function public.sp_goal_task(p_goal uuid,p_day integer,p_task integer,p_done boolean)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare g sp_goals;
begin
 select * into g from sp_goals where id=p_goal and user_id=public.sp_uid() and status in ('active','paused') for update;
 if not found or p_day<1 or p_day>g.duration or p_task<0 or p_task>=jsonb_array_length(g.plan->'days'->(p_day-1)->'tasks') then raise exception 'Unknown goal or task' using errcode='42501'; end if;
 if p_done then insert into sp_goal_progress(goal_id,day_number,task_index) values(p_goal,p_day,p_task) on conflict(goal_id,day_number,task_index) do update set state='completed',completed_at=now();
 else delete from sp_goal_progress where goal_id=p_goal and day_number=p_day and task_index=p_task; end if;
 return '{"ok":true}';
end $$;
create or replace function public.sp_goal_status(p_goal uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare g sp_goals; total integer; finished integer;
begin
 select * into g from sp_goals where id=p_goal and user_id=public.sp_uid() for update;
 if not found then raise exception 'Unknown goal' using errcode='42501'; end if;
 if g.status='draft' and p_status='active' then null;
 elsif g.status in ('active','paused') and p_status in ('active','paused') then null;
 elsif g.status in ('active','paused') and p_status='completed' then
  select sum(jsonb_array_length(d->'tasks')) into total from jsonb_array_elements(g.plan->'days') d;
  select count(*) into finished from sp_goal_progress where goal_id=g.id and state in ('completed','skipped');
  if finished<>total then raise exception 'Complete or skip all required tasks first'; end if;
  if exists(select 1 from jsonb_array_elements(g.plan->'days') with ordinality d(day,day_idx)
    cross join lateral jsonb_array_elements(d.day->'tasks') with ordinality t(task,task_idx)
    where t.task->>'type'='project' and not exists(select 1 from sp_goal_progress p where p.goal_id=g.id and p.day_number=d.day_idx and p.task_index=t.task_idx-1 and p.state='completed')) then
    raise exception 'Complete the final project before finishing'; end if;
 else raise exception 'Invalid goal transition'; end if;
 update sp_goals set status=p_status where id=g.id;
 return '{"ok":true}';
end $$;
create or replace function public.sp_goal_delete(p_goal uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
begin delete from sp_goals where id=p_goal and user_id=public.sp_uid(); return '{"ok":true}'; end $$;
create or replace function public.sp_ai_privacy_set(p_provider text,p_adult boolean,p_personalization boolean)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if p_provider is not null and (p_provider not in ('openai','gemini') or not p_adult or not p_personalization) then raise exception 'External processing requires adult confirmation and consent'; end if;
 insert into sp_ai_privacy(user_id,external_provider,adult_confirmed,personalization) values(public.sp_uid(),p_provider,p_adult,p_personalization)
 on conflict(user_id) do update set external_provider=excluded.external_provider,adult_confirmed=excluded.adult_confirmed,personalization=excluded.personalization,updated_at=now();
 return '{"ok":true}';
end $$;
create or replace function public.sp_ai_privacy_get()
returns jsonb language sql security definer set search_path=public,pg_temp as $$
 select coalesce((select to_jsonb(p)-'user_id' from sp_ai_privacy p where user_id=public.sp_uid()),'{"adult_confirmed":false,"personalization":false}'::jsonb)
$$;
create or replace function public.sp_ai_resources(p_domain text,p_query text,p_language text,p_paid boolean,p_minutes integer)
returns jsonb language sql security definer set search_path=public,pg_temp as $$
 select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from (
 select * from sp_learning_resources where available and verified_at>=current_date-interval '180 days'
 and lower(domain)=lower(p_domain) and lower(language)=lower(p_language)
 and (p_paid or not paid) and (minutes is null or minutes<=p_minutes)
 order by (to_tsvector('simple',title || ' ' || array_to_string(topics,' ')) @@ plainto_tsquery('simple',left(p_query,500))) desc,quality desc,id limit 20) r
$$;
-- No client table access, even with Supabase's default grants.
do $$ declare t text; begin
 foreach t in array array['sp_ai_feature_config','sp_ai_prompt_versions','sp_ai_privacy','sp_learning_resources','sp_goals','sp_goal_progress','sp_ai_requests','sp_ai_budget_ledger'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on table public.%I from public,anon,authenticated',t);
 end loop;
end $$;
revoke all on function public.sp_ai_reserve(uuid,uuid,text,text,text,bigint,bigint,bigint),public.sp_ai_finish(uuid,uuid,boolean,integer,integer),public.sp_goal_create(uuid,uuid,jsonb,jsonb,text),public.sp_ai_resources(text,text,text,boolean,integer) from public,anon,authenticated;
grant execute on function public.sp_ai_reserve(uuid,uuid,text,text,text,bigint,bigint,bigint),public.sp_ai_finish(uuid,uuid,boolean,integer,integer),public.sp_goal_create(uuid,uuid,jsonb,jsonb,text),public.sp_ai_resources(text,text,text,boolean,integer) to service_role;
revoke all on function public.sp_goals_list(),public.sp_goal_task(uuid,integer,integer,boolean),public.sp_goal_status(uuid,text),public.sp_goal_delete(uuid),public.sp_ai_privacy_set(text,boolean,boolean),public.sp_ai_privacy_get() from public,anon,authenticated;
grant execute on function public.sp_goals_list(),public.sp_goal_task(uuid,integer,integer,boolean),public.sp_goal_status(uuid,text),public.sp_goal_delete(uuid),public.sp_ai_privacy_set(text,boolean,boolean),public.sp_ai_privacy_get() to authenticated;
revoke all on sequence public.sp_ai_budget_ledger_id_seq from public,anon,authenticated;
notify pgrst,'reload schema';
