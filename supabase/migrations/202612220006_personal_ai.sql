-- Versioned assistant; legacy goal-assistant remains retired. Repeatable after collector setup.
insert into public.sp_settings(key,value) values
 ('assistant_v2_enabled','false'),('assistant_v2_provider','"openai"'),('assistant_v2_development','false')
on conflict do nothing;
create table if not exists public.sp_assistant_test_users(
 user_id uuid primary key references auth.users(id) on delete cascade
);
create table if not exists public.sp_assistant_privacy(
 user_id uuid primary key references auth.users(id) on delete cascade,
 provider text check(provider in ('openai','mock','ollama')),
 adult_confirmed boolean not null default false, personalization boolean not null default false,
 history boolean not null default false, memory boolean not null default false,
 version integer not null default 1, updated_at timestamptz not null default now()
);
create table if not exists public.sp_assistant_threads(
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 title text not null default 'New conversation' check(length(title) between 1 and 100),
 goal_id uuid references public.sp_goals(id) on delete cascade,
 day_number integer check(day_number between 1 and 365), task_index integer check(task_index>=0),
 event_id integer references public.events(id) on delete cascade,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check(day_number is null or goal_id is not null), check(task_index is null or day_number is not null)
);
create index if not exists sp_assistant_threads_owner on public.sp_assistant_threads(user_id,updated_at desc,id);
create table if not exists public.sp_assistant_messages(
 id bigint generated always as identity primary key, thread_id uuid not null references public.sp_assistant_threads(id) on delete cascade,
 request_key uuid not null, role text not null check(role in ('user','assistant')),
 body jsonb not null check(jsonb_typeof(body)='object' and octet_length(body::text)<=50000),
 saved boolean not null default false, feedback integer check(feedback in (-1,1)),
 created_at timestamptz not null default now(), unique(thread_id,request_key,role)
);
create index if not exists sp_assistant_messages_thread on public.sp_assistant_messages(thread_id,id desc);
create table if not exists public.sp_assistant_summaries(
 thread_id uuid primary key references public.sp_assistant_threads(id) on delete cascade,
 through_id bigint not null, summary text not null check(length(summary)<=1600), updated_at timestamptz not null default now()
);
create table if not exists public.sp_assistant_memory(
 user_id uuid not null references auth.users(id) on delete cascade,
 kind text not null check(kind in ('language','difficulty','style','learning_preference','revision_topic')),
 value text not null check(length(value) between 1 and 300), primary key(user_id,kind)
);
create table if not exists public.sp_assistant_requests(
 user_id uuid not null references auth.users(id) on delete cascade, request_key uuid not null,
 thread_id uuid references public.sp_assistant_threads(id) on delete set null,
 feature text not null references public.sp_feature_config(feature), fingerprint text not null check(length(fingerprint)=64),
 provider text not null, model text not null, privacy_version integer not null,
 status text not null check(status in ('pending','success','failed','canceled')),
 reserved_microusd bigint not null check(reserved_microusd>=0),
 input_tokens integer not null default 0, output_tokens integer not null default 0,
 created_at timestamptz not null default now(), finished_at timestamptz,
 primary key(user_id,request_key)
);
create index if not exists sp_assistant_requests_owner on public.sp_assistant_requests(user_id,created_at desc);
create table if not exists public.sp_assistant_quizzes(
 id uuid primary key, thread_id uuid not null references public.sp_assistant_threads(id) on delete cascade,
 questions jsonb not null check(jsonb_typeof(questions)='array' and jsonb_array_length(questions) between 2 and 10),
 result jsonb, created_at timestamptz not null default now()
);
-- Feature configuration is additive. Never turn on a feature during migration.
update public.sp_feature_config set implemented=true,description='Personalized educational assistance with bounded AI usage.'
 where feature in ('ai_assistant','ai_goal_generation','ai_course_analysis','ai_quiz_generation','ai_practice_generation',
 'ai_skill_gap_analysis','ai_research_summary','ai_news_summary','ai_opportunity_matching','ai_career_recommendations');
update public.sp_feature_config set free_limit=coalesce(free_limit,0),pro_limit=coalesce(pro_limit,10)
 where feature like 'ai_%' and implemented;
insert into public.sp_ai_prompt_versions values ('assistant_v2',1,1) on conflict do nothing;

create or replace function public.sp_assistant_allowed(p_user uuid)
returns boolean language sql stable set search_path=public,pg_temp as $$
 select coalesce((select value='true'::jsonb from sp_settings where key='assistant_v2_enabled'),false)
 and (not coalesce((select value='true'::jsonb from sp_settings where key='assistant_v2_development'),false)
 or exists(select 1 from sp_assistant_test_users where user_id=p_user))
$$;
create or replace function public.sp_assistant_consent(p_user uuid,p_provider text)
returns boolean language sql stable set search_path=public,pg_temp as $$
 select sp_assistant_allowed(p_user) and p_provider=(select value#>>'{}' from sp_settings where key='assistant_v2_provider')
 and exists(select 1 from sp_assistant_privacy where user_id=p_user and adult_confirmed and provider=p_provider)
 and (p_provider='openai' or (p_provider in ('mock','ollama')
 and (select value='true'::jsonb from sp_settings where key='assistant_v2_development')
 and exists(select 1 from sp_assistant_test_users where user_id=p_user)))
$$;
create or replace function public.sp_can_access(p_user uuid,p_feature text)
returns boolean language sql stable set search_path=public,pg_temp as $$
 select coalesce((select c.enabled and c.implemented
 and (c.free_enabled or (c.pro_enabled and public.sp_is_premium(p)))
 and (left(c.feature,3)<>'ai_' or
 (sp_assistant_consent(p_user,(select value#>>'{}' from sp_settings where key='assistant_v2_provider'))
 and case when public.sp_is_premium(p) then c.pro_limit else c.free_limit end>0))
 from sp_feature_config c join sp_profiles p on p.user_id=p_user where c.feature=p_feature),false)
$$;
create or replace function public.sp_feature_remaining(p_user uuid,p_feature text)
returns integer language sql stable set search_path=public,pg_temp as $$
 select greatest(0,(case when public.sp_is_premium(p) then c.pro_limit else c.free_limit end)-
 coalesce((select used from sp_feature_usage u where u.user_id=p_user and u.feature=c.feature
 and u.period_start=date_trunc(c.reset_period,now() at time zone 'UTC')::date),0))
 from sp_feature_config c join sp_profiles p on p.user_id=p_user where c.feature=p_feature and c.reset_period is not null
$$;
create or replace function public.sp_billing_status()
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare p sp_profiles:=public.sp_profile_for_me(); b sp_billing_purchases; account uuid; enabled boolean;
begin
 insert into sp_billing_accounts(user_id) values(p.user_id) on conflict do nothing;
 select binding into account from sp_billing_accounts where user_id=p.user_id;
 select * into b from sp_billing_purchases where user_id=p.user_id and state<>'replaced'
 order by (acknowledged and state in ('active','grace','canceled') and expires_at>now()) desc nulls last,
 checked_at desc limit 1;
 select value='true'::jsonb into enabled from sp_settings where key='play_checkout_enabled';
 return jsonb_build_object('account_binding',account,'payments_enabled',coalesce(enabled,false),
 'is_premium',public.sp_is_premium(p),'premium_until',public.sp_iso(public.sp_effective_premium_until(p)),
 'verified_at',public.sp_iso(now()),
 'subscription',case when b.token_hash is null then null else jsonb_build_object(
 'plan',b.base_plan,'status',b.state,'renews_or_ends',public.sp_iso(b.expires_at),'will_cancel_at_period_end',not b.auto_renew,'auto_renew',b.auto_renew) end,
 'features',coalesce((select jsonb_agg(jsonb_build_object('id',c.feature,'name',c.name,'description',c.description,
 'available',public.sp_can_access(p.user_id,c.feature),'free',c.free_enabled,'pro',c.pro_enabled,
 'limit',case when public.sp_is_premium(p) then c.pro_limit else c.free_limit end,
 'remaining',public.sp_feature_remaining(p.user_id,c.feature),'reset_period',c.reset_period)
 order by c.feature) from sp_feature_config c where c.enabled and c.implemented and (left(c.feature,3)<>'ai_' or sp_assistant_allowed(p.user_id))),'[]'::jsonb));
end $$;


-- All client operations use the verified JWT identity. No arbitrary owner parameters.
create or replace function public.sp_assistant_manage(p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare me uuid:=sp_uid(); t sp_assistant_threads; s sp_assistant_privacy; q sp_assistant_quizzes;
 gid uuid; eid integer; d integer; task integer; v jsonb; mid bigint; graded jsonb; prov text;
begin
 if jsonb_typeof(p_data) is distinct from 'object' or octet_length(p_data::text)>12000 then raise exception 'Invalid request'; end if;
 select * into s from sp_assistant_privacy where user_id=me;
 if p_action='settings' then
  select value#>>'{}' into prov from sp_settings where key='assistant_v2_provider';
  return jsonb_build_object('enabled',sp_assistant_allowed(me),'configured_provider',prov,
   'privacy',coalesce(to_jsonb(s)-'user_id','{}'::jsonb),
   'features',coalesce((select jsonb_agg(jsonb_build_object('id',feature,'name',name,'enabled',enabled and implemented,
   'allowed',sp_can_access(me,feature),'remaining',sp_feature_remaining(me,feature),'period',reset_period)
   order by feature) from sp_feature_config where left(feature,3)='ai_' and implemented),'[]'::jsonb),
   'memories',coalesce((select jsonb_agg(jsonb_build_object('kind',kind,'value',value) order by kind) from sp_assistant_memory where user_id=me),'[]'::jsonb));
 elsif p_action='privacy' then
  perform pg_advisory_xact_lock(70123981);
  prov:=p_data->>'provider';
  if prov is not null and (not sp_assistant_allowed(me) or prov is distinct from (select value#>>'{}' from sp_settings where key='assistant_v2_provider')
    or prov not in ('openai','mock','ollama') or not coalesce((p_data->>'adult_confirmed')::boolean,false)) then raise exception 'Provider consent unavailable'; end if;
  insert into sp_assistant_privacy(user_id,provider,adult_confirmed,personalization,history,memory)
  values(me,prov,coalesce((p_data->>'adult_confirmed')::boolean,false),coalesce((p_data->>'personalization')::boolean,false),
   coalesce((p_data->>'history')::boolean,false),coalesce((p_data->>'memory')::boolean,false))
  on conflict(user_id) do update set provider=excluded.provider,adult_confirmed=excluded.adult_confirmed,
   personalization=excluded.personalization,history=excluded.history,memory=excluded.memory,
   version=sp_assistant_privacy.version+1,updated_at=now() returning * into s;
  update sp_assistant_requests set status='canceled',finished_at=now() where user_id=me and status='pending';
  if not s.history then delete from sp_assistant_threads where user_id=me; end if;
  if not s.memory then delete from sp_assistant_memory where user_id=me; end if;
  return '{"ok":true}';
 elsif p_action='memory_set' then
  perform pg_advisory_xact_lock(70123981);
  select * into s from sp_assistant_privacy where user_id=me;
  if not coalesce(s.memory,false) then raise exception 'Enable memory first'; end if;
  if p_data->>'kind' not in ('language','difficulty','style','learning_preference','revision_topic')
   or length(trim(p_data->>'value')) not between 1 and 300
   or p_data->>'value' ~* '(https?://|[[:alnum:]._%+-]+@[[:alnum:].-]+\.[A-Za-z]{2,}|[0-9]{7,}|password|otp|api.?key|token)' then raise exception 'Enter a non-sensitive learning preference'; end if;
  insert into sp_assistant_memory values(me,p_data->>'kind',trim(p_data->>'value'))
  on conflict(user_id,kind) do update set value=excluded.value;
  return '{"ok":true}';
 elsif p_action='memory_delete' then
  delete from sp_assistant_memory where user_id=me and kind=p_data->>'kind'; return '{"ok":true}';
 elsif p_action='memory_clear' then delete from sp_assistant_memory where user_id=me; return '{"ok":true}';
 elsif p_action in ('clear','delete_data') then
  perform pg_advisory_xact_lock(70123981);
  update sp_assistant_requests set status='canceled',finished_at=now() where user_id=me and status='pending';
  delete from sp_assistant_threads where user_id=me;
  if p_action='delete_data' then
   delete from sp_assistant_memory where user_id=me; delete from sp_assistant_privacy where user_id=me;
   -- Delete legacy assistant content too; retain learning plans and usage counters.
   delete from sp_goal_ai_history where goal_id in (select id from sp_goals where user_id=me);
  end if;
  return '{"ok":true}';
 elsif p_action='list' then
  return jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(x)-'user_id' order by updated_at desc,id desc)
    from (select * from sp_assistant_threads th where user_id=me and (title ilike '%'||left(coalesce(p_data->>'search',''),100)||'%'
     or exists(select 1 from sp_assistant_messages m where m.thread_id=th.id and to_tsvector('simple',coalesce(m.body->>'text','')) @@ plainto_tsquery('simple',left(coalesce(p_data->>'search',''),100))))
    order by updated_at desc,id desc limit 30 offset least(10000,greatest(0,coalesce((p_data->>'offset')::int,0)))) x),'[]'::jsonb));
 elsif p_action='saved' then
  return jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(x) order by id desc) from
   (select m.* from sp_assistant_messages m join sp_assistant_threads th on th.id=m.thread_id
    where th.user_id=me and m.saved and m.role='assistant'
    and m.id<coalesce((p_data->>'before')::bigint,9223372036854775807) order by m.id desc limit 30) x),'[]'::jsonb));
 elsif p_action='create' then
  perform pg_advisory_xact_lock(70123981);
  select * into s from sp_assistant_privacy where user_id=me;
  if not sp_assistant_consent(me,(select value#>>'{}' from sp_settings where key='assistant_v2_provider')) then raise exception 'Enable AI processing in privacy settings'; end if;
  if (select count(*) from sp_assistant_threads where user_id=me)>=300 then raise exception 'Delete an old conversation first'; end if;
  gid:=(p_data->>'goal_id')::uuid; eid:=(p_data->>'event_id')::integer; d:=(p_data->>'day')::integer; task:=(p_data->>'task')::integer;
  if gid is not null and not exists(select 1 from sp_goals g where g.id=gid and g.user_id=me
    and (d is null or d between 1 and g.duration)
    and (task is null or (d is not null and task>=0 and task<jsonb_array_length(g.plan->'days'->(d-1)->'tasks'))))
   then raise exception 'Unknown goal or task' using errcode='42501'; end if;
  if (gid is not null or eid is not null) and not coalesce(s.personalization,false) then raise exception 'Enable context sharing first'; end if;
  if eid is not null and not exists(select 1 from sp_recent_events() where id=eid and verified) then raise exception 'Verified opportunity unavailable'; end if;
  if not coalesce(s.history,false) then delete from sp_assistant_threads where user_id=me; end if;
  insert into sp_assistant_threads(user_id,goal_id,day_number,task_index,event_id) values(me,gid,d,task,eid) returning * into t;
  return to_jsonb(t)-'user_id';
 end if;
 select * into t from sp_assistant_threads where id=(p_data->>'thread_id')::uuid and user_id=me;
 if not found then raise exception 'Unknown conversation' using errcode='42501'; end if;
 if p_action='messages' then
  return jsonb_build_object('thread',to_jsonb(t)-'user_id','items',coalesce((select jsonb_agg(to_jsonb(x) order by id)
   from (select * from sp_assistant_messages where thread_id=t.id and id<coalesce((p_data->>'before')::bigint,9223372036854775807)
   order by id desc limit 30) x),'[]'::jsonb));
 elsif p_action='rename' then
  update sp_assistant_threads set title=left(trim(p_data->>'title'),100) where id=t.id; return '{"ok":true}';
 elsif p_action='delete' then
  perform pg_advisory_xact_lock(70123981);
  update sp_assistant_requests set status='canceled',finished_at=now() where thread_id=t.id and status='pending';
  delete from sp_assistant_threads where id=t.id; return '{"ok":true}';
 elsif p_action='cancel' then
  perform pg_advisory_xact_lock(70123981);
  update sp_assistant_requests set status='canceled',finished_at=now() where thread_id=t.id and user_id=me and request_key=(p_data->>'request_key')::uuid and status='pending';
  return '{"ok":true}';
 elsif p_action in ('save','feedback') then
  mid:=(p_data->>'message_id')::bigint;
  if p_action='save' then update sp_assistant_messages set saved=coalesce((p_data->>'saved')::boolean,false) where id=mid and thread_id=t.id and role='assistant';
  else update sp_assistant_messages set feedback=(p_data->>'feedback')::integer where id=mid and thread_id=t.id and role='assistant'; end if;
  return '{"ok":true}';
 elsif p_action='quiz_result' then
  select * into q from sp_assistant_quizzes where id=(p_data->>'quiz_id')::uuid and thread_id=t.id;
  if not found then raise exception 'Unknown quiz' using errcode='42501'; end if;
  return jsonb_build_object('result',q.result);
 elsif p_action='grade' then
  select * into q from sp_assistant_quizzes where id=(p_data->>'quiz_id')::uuid and thread_id=t.id for update;
  if not found then raise exception 'Unknown quiz' using errcode='42501'; end if;
  if q.result is not null then return q.result; end if;
  v:=p_data->'answers';
  if jsonb_typeof(v) is distinct from 'array' or jsonb_array_length(v)<>jsonb_array_length(q.questions)
   or exists(select 1 from jsonb_array_elements(v) a where a::text not in ('0','1','2','3'))
   or exists(select 1 from jsonb_array_elements(q.questions) with ordinality a(j,n) where (v->>(n::int-1))::int>=jsonb_array_length(j->'choices')) then raise exception 'Choose an answer for each question'; end if;
  select jsonb_build_object('score',count(*) filter(where (j->>'correct')::integer=(v->>(n::int-1))::integer),
   'total',count(*),'review',jsonb_agg(jsonb_build_object('question',j->>'question','correct',j->'correct','choice',j->'choices'->((j->>'correct')::integer),
   'selected',v->(n::int-1),'explanation',j->>'explanation') order by n)) into graded
  from jsonb_array_elements(q.questions) with ordinality a(j,n);
  update sp_assistant_quizzes sq set result=graded where sq.id=q.id;
  return graded;
 end if;
 raise exception 'Unknown assistant action';
end $$;

-- Reservations serialize consent changes, quota updates and cost accounting.
-- Quota counts dispatched requests (including ambiguous failures and cancellation).
-- No request can be replayed with a different payload or a different thread.
create or replace function public.sp_assistant_reserve(p_user uuid,p_key uuid,p_thread uuid,p_feature text,p_fingerprint text,
 p_provider text,p_model text,p_cost bigint,p_daily bigint,p_monthly bigint)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare r sp_assistant_requests; s sp_assistant_privacy; c sp_feature_config; start_day date;
begin
 perform pg_advisory_xact_lock(70123981);
 if not sp_assistant_consent(p_user,p_provider) then return '{"status":"consent_required"}'; end if;
 if not exists(select 1 from sp_assistant_threads where id=p_thread and user_id=p_user) then return '{"status":"unknown_thread"}'; end if;
 select * into s from sp_assistant_privacy where user_id=p_user;
 select * into r from sp_assistant_requests where user_id=p_user and request_key=p_key;
 if found then
  if r.thread_id is distinct from p_thread or r.feature<>p_feature or r.fingerprint<>p_fingerprint or r.provider<>p_provider then return '{"status":"conflict"}'; end if;
  if r.status='pending' and r.created_at<now()-interval '2 minutes' then
   update sp_assistant_requests set status='failed',finished_at=now() where user_id=p_user and request_key=p_key;
   return '{"status":"failed"}';
  end if;
  if r.status='success' and s.history and r.privacy_version=s.version then
   return jsonb_build_object('status','success','response',(select body from sp_assistant_messages where thread_id=p_thread and request_key=p_key and role='assistant'));
  end if;
  return jsonb_build_object('status',r.status);
 end if;
 if not s.personalization and exists(select 1 from sp_assistant_threads where id=p_thread and (goal_id is not null or event_id is not null)) then return '{"status":"consent_required"}'; end if;
 if not sp_can_access(p_user,p_feature) then return '{"status":"disabled"}'; end if;
 if p_feature in ('ai_quiz_generation','ai_goal_generation') and not s.history then return '{"status":"history_required"}'; end if;
 if p_feature='ai_goal_generation' and not exists(select 1 from sp_assistant_threads t join sp_goals g on g.id=t.goal_id where t.id=p_thread and g.user_id=p_user and g.status='draft') then return '{"status":"draft_required"}'; end if;
 if p_feature='ai_course_analysis' and not exists(select 1 from sp_assistant_threads t join sp_goals g on g.id=t.goal_id where t.id=p_thread and g.user_id=p_user and length(trim(coalesce(g.preferences->>'course_modules','')))>0) then return '{"status":"course_required"}'; end if;
 update sp_assistant_requests set status='failed',finished_at=now() where user_id=p_user and status='pending' and created_at<now()-interval '2 minutes';
 if exists(select 1 from sp_assistant_requests where user_id=p_user and status='pending') then return '{"status":"busy"}'; end if;
 if (select count(*) from sp_assistant_requests where user_id=p_user and created_at>now()-interval '1 minute')>=3 then return '{"status":"rate_limit"}'; end if;
 if coalesce(sp_feature_remaining(p_user,p_feature),0)<=0 then return '{"status":"quota"}'; end if;
 if p_cost is null or p_daily is null or p_monthly is null or p_cost<0 or p_daily<0 or p_monthly<0 or
 (p_provider='openai' and (p_cost=0 or p_daily=0 or p_monthly=0)) or
 (select coalesce(sum(reserved_microusd),0) from sp_ai_budget_ledger where created_at>=date_trunc('day',now() at time zone 'UTC') at time zone 'UTC')+p_cost>p_daily or
 (select coalesce(sum(reserved_microusd),0) from sp_ai_budget_ledger where created_at>=date_trunc('month',now() at time zone 'UTC') at time zone 'UTC')+p_cost>p_monthly then return '{"status":"budget"}'; end if;
 select * into c from sp_feature_config where feature=p_feature;
 start_day:=date_trunc(c.reset_period,now() at time zone 'UTC')::date;
 insert into sp_feature_usage(user_id,feature,period_start,used) values(p_user,p_feature,start_day,1)
 on conflict(user_id,feature,period_start) do update set used=sp_feature_usage.used+1;
 insert into sp_assistant_requests(user_id,request_key,thread_id,feature,fingerprint,provider,model,privacy_version,status,reserved_microusd)
 values(p_user,p_key,p_thread,p_feature,p_fingerprint,p_provider,p_model,s.version,'pending',p_cost);
 insert into sp_ai_budget_ledger(reserved_microusd) values(p_cost);
 return '{"status":"reserved"}';
end $$;

-- Context builder: never return email, institution, credentials, full roadmap,
-- complete conversation or arbitrary document text. Server-only RPC.
create or replace function public.sp_assistant_context(p_user uuid,p_key uuid,p_query text,p_language text,p_difficulty text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare r sp_assistant_requests; t sp_assistant_threads; s sp_assistant_privacy; g sp_goals; prefs jsonb:='{}';
 selected integer; today_day integer; context jsonb:='{}'; history jsonb:='[]'; prior_summary text:=''; memories jsonb:='[]'; resources jsonb:='[]'; opportunities jsonb:='[]'; domain_keys text[]:='{}';
begin
 select * into r from sp_assistant_requests where user_id=p_user and request_key=p_key and status='pending';
 if not found then raise exception 'Unknown request'; end if;
 select * into s from sp_assistant_privacy where user_id=p_user and version=r.privacy_version;
 if not found or not sp_assistant_consent(p_user,r.provider) then raise exception 'Consent changed'; end if;
 select * into t from sp_assistant_threads where id=r.thread_id and user_id=p_user;
 if not found then raise exception 'Unknown thread'; end if;
 if s.history and (s.personalization or (t.goal_id is null and t.event_id is null)) then
  select coalesce(jsonb_agg(jsonb_build_object('role',role,'text',left(body->>'text',900)) order by id),'[]') into history
   from (select id,role,body from sp_assistant_messages where thread_id=t.id order by id desc limit 8) x;
  select summary into prior_summary from sp_assistant_summaries where thread_id=t.id;
 end if;
 if s.memory then select coalesce(jsonb_agg(jsonb_build_object('kind',kind,'value',value)),'[]') into memories from sp_assistant_memory where user_id=p_user; end if;
 if s.personalization then
  select domains,jsonb_build_object('domains',to_jsonb(domains[1:8]),'skills',to_jsonb(skills[1:12])) into domain_keys,context from sp_profiles where user_id=p_user;
  if t.goal_id is not null then
   select * into g from sp_goals where id=t.goal_id and user_id=p_user;
   if not found then raise exception 'Goal unavailable'; end if;
   domain_keys:=array[g.domain];
   today_day:=current_date-g.start_date+1;
   selected:=coalesce(t.day_number,case when today_day between 1 and g.duration then today_day else 1 end);
   if selected not between 1 and g.duration then raise exception 'Selected day no longer exists'; end if;
   prefs:=g.preferences;
   context:=context||jsonb_build_object('goal',jsonb_build_object('domain',g.domain,'objective',left(g.objective,500),
    'level',prefs->'level','duration',g.duration,'daily_minutes',g.daily_minutes,'start_date',g.start_date,
    'today_day',today_day,'selected_day',selected,'day',g.plan->'days'->(selected-1),'selected_task',case when t.task_index is null then null else g.plan->'days'->(selected-1)->'tasks'->t.task_index end,
    'completed_count',(select count(*) from sp_goal_progress where goal_id=g.id and state='completed'),
    'skipped_count',(select count(*) from sp_goal_progress where goal_id=g.id and state='skipped'),
    'total_tasks',(select coalesce(sum(jsonb_array_length(x->'tasks')),0) from jsonb_array_elements(g.plan->'days') x),
    'logged_seconds',(select coalesce(sum(seconds),0) from sp_goal_sessions where goal_id=g.id),
    'selected_day_progress',coalesce((select jsonb_agg(jsonb_build_object('task',task_index,'state',state)) from sp_goal_progress where goal_id=g.id and day_number=selected),'[]'),
    'recent_quiz_scores',case when s.history then coalesce((select jsonb_agg(to_jsonb(x)) from (select q.result->'score' as score,q.result->'total' as total from sp_assistant_quizzes q join sp_assistant_threads th on th.id=q.thread_id where th.user_id=p_user and th.goal_id=g.id and q.result is not null order by q.created_at desc limit 3) x),'[]') else '[]'::jsonb end,
    'recent_progress',coalesce((select jsonb_agg(to_jsonb(x)) from
      (select day_number,task_index,state,left(g.plan->'days'->(day_number-1)->'tasks'->task_index->>'title',150) as topic from sp_goal_progress where goal_id=g.id order by completed_at desc limit 12) x),'[]'),
    'course',jsonb_build_object('name',left(prefs->>'course',150),'platform',left(prefs->>'course_platform',100),
      'curriculum',left(prefs->>'course_modules',3000),'completed_modules',left(prefs->>'completed_modules',1000))));
   if r.feature='ai_goal_generation' then
    -- Only existing draft inputs; never transmit URLs or the complete generated plan.
    context:=context||jsonb_build_object('roadmap_input',jsonb_build_object('domain',g.domain,'objective',g.objective,'duration',g.duration,'daily_minutes',g.daily_minutes,'start_date',g.start_date)
     || (prefs-'course_url'-'instructor'-'reminder'), 'draft_etag',md5(g.plan::text));
   end if;
  end if;
 end if;
 select coalesce(jsonb_agg(to_jsonb(x)),'[]') into resources from
  (select id,title,url,domain,topics,difficulty,language,paid,source,verified_at from sp_learning_resources
   where available and verified_at>=current_date-interval '180 days' and not paid
   and (lower(language)=lower(p_language) or lower(language)='english')
   and (domain=any(domain_keys) or to_tsvector('simple',title||' '||array_to_string(topics,' ')) @@ plainto_tsquery('simple',left(p_query,500)))
   order by (domain=any(domain_keys)) desc,(difficulty=p_difficulty) desc,
   (to_tsvector('simple',title||' '||array_to_string(topics,' ')) @@ plainto_tsquery('simple',left(p_query,500))) desc,quality desc,id limit 6) x;
 if r.feature in ('ai_opportunity_matching','ai_news_summary','ai_research_summary') then
  select coalesce(jsonb_agg(to_jsonb(x)),'[]') into opportunities from
   (select 'event:'||e.id as id,left(e.title,220) as title,e.url,e.category,e.source,left(e.summary,900) as summary,
    left(e.eligibility,400) as eligibility,e.deadline,e.starts_at,e.published_at,
    (e.deadline is null or e.deadline>=now()) as deadline_not_passed
    from sp_recent_events() e where e.verified
    and (t.event_id is null or (s.personalization and e.id=t.event_id))
    and (r.feature<>'ai_opportunity_matching' or e.deadline>=now() or (e.deadline is null and e.starts_at>=now()) or (t.event_id=e.id and s.personalization))
    and (t.event_id=e.id or (r.feature='ai_research_summary' and e.category='research') or
    (r.feature='ai_news_summary' and e.category='news') or
    (r.feature='ai_opportunity_matching' and e.category in ('hackathon','internship','contest','quiz')
     and (cardinality(domain_keys)=0 or sp_event_domains(e.id)&&domain_keys)))
    order by (e.id=t.event_id) desc nulls last,(to_tsvector('simple',e.title||' '||coalesce(e.summary,'')) @@ plainto_tsquery('simple',left(p_query,500))) desc,e.deadline asc nulls last,e.id desc limit 5) x;
 end if;
 return jsonb_build_object('context',context,'history',history,'summary',coalesce(prior_summary,''),'memories',memories,'resources',resources,'opportunities',opportunities);
end $$;

create table if not exists public.sp_assistant_roadmaps(
 id uuid primary key, thread_id uuid not null references public.sp_assistant_threads(id) on delete cascade,
 goal_id uuid not null references public.sp_goals(id) on delete cascade,
 draft_etag text not null, plan jsonb not null check(octet_length(plan::text)<=2000000),
 applied boolean not null default false, created_at timestamptz not null default now()
);
-- Completion rechecks live consent and entitlement, discards canceled output.
-- Quiz answer keys exist only in the private table, separate from student messages.
create or replace function public.sp_assistant_finish(p_user uuid,p_key uuid,p_success boolean,p_question text,p_response jsonb,
 p_quiz jsonb,p_roadmap jsonb,p_input integer,p_output integer)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare r sp_assistant_requests; s sp_assistant_privacy; t sp_assistant_threads; g sp_goals; m bigint; cutoff bigint; summary_text text;
begin
 perform pg_advisory_xact_lock(70123981);
 select * into r from sp_assistant_requests where user_id=p_user and request_key=p_key and status='pending' for update;
 if not found then return '{"status":"canceled"}'; end if;
 select * into s from sp_assistant_privacy where user_id=p_user and version=r.privacy_version;
 select * into t from sp_assistant_threads where id=r.thread_id and user_id=p_user;
 if t.id is null or s.user_id is null or not sp_assistant_consent(p_user,r.provider) or not sp_can_access(p_user,r.feature) then p_success:=false; end if;
 update sp_assistant_requests set status=case when p_success then 'success' else 'failed' end,finished_at=now(),
 input_tokens=greatest(0,coalesce(p_input,0)),output_tokens=greatest(0,coalesce(p_output,0)) where user_id=p_user and request_key=p_key;
 if not p_success then return '{"status":"failed"}'; end if;
 if s.history then
  if r.feature='ai_quiz_generation' and p_quiz is null then raise exception 'Quiz missing'; end if;
  if r.feature='ai_goal_generation' and p_roadmap is null then raise exception 'Proposal missing'; end if;
  if p_quiz is not null then
   if r.feature<>'ai_quiz_generation' then raise exception 'Invalid quiz feature'; end if;
   if exists(select 1 from jsonb_array_elements(p_quiz) q where jsonb_array_length(q->'choices') not in (2,4) or (q->>'correct')::int not between 0 and jsonb_array_length(q->'choices')-1) then raise exception 'Invalid answer key'; end if;
   insert into sp_assistant_quizzes(id,thread_id,questions) values(p_key,t.id,p_quiz);
   -- Independently derive the public projection; model prose cannot leak a key.
   p_response:=jsonb_build_object('text','Choose one answer for each question.','mode','quiz','quiz_id',p_key,'references','[]'::jsonb,'followups','[]'::jsonb,
    'questions',(select jsonb_agg(jsonb_build_object('question',j->'question','choices',j->'choices') order by n) from jsonb_array_elements(p_quiz) with ordinality a(j,n)));
  end if;
  if p_roadmap is not null then
   select * into g from sp_goals where id=t.goal_id and user_id=p_user and status='draft' for update;
   if r.feature<>'ai_goal_generation' or not found or md5(g.plan::text) is distinct from p_roadmap->>'etag'
    or jsonb_array_length(p_roadmap->'plan'->'days')<>g.duration then raise exception 'Draft changed'; end if;
   insert into sp_assistant_roadmaps(id,thread_id,goal_id,draft_etag,plan) values(p_key,t.id,g.id,p_roadmap->>'etag',p_roadmap->'plan');
  end if;
  insert into sp_assistant_messages(thread_id,request_key,role,body) values(t.id,p_key,'user',jsonb_build_object('text',left(p_question,4000)));
  insert into sp_assistant_messages(thread_id,request_key,role,body) values(t.id,p_key,'assistant',p_response) returning id into m;
  update sp_assistant_threads set updated_at=now(),title=case when title='New conversation' then left(p_question,70) else title end where id=t.id;
  -- Extractive summary of earlier user questions, not inferred personal facts.
  -- Bound historical storage and model context without sending another AI request.
  select id into cutoff from sp_assistant_messages where thread_id=t.id order by id desc offset 7 limit 1;
  if cutoff is not null then
   select left(string_agg(left(body->>'text',190),'; ' order by id),1600) into summary_text from
    (select id,body from sp_assistant_messages where thread_id=t.id and role='user' and id<cutoff order by id desc limit 8) x;
   if summary_text is not null then insert into sp_assistant_summaries(thread_id,through_id,summary) values(t.id,cutoff,summary_text)
    on conflict(thread_id) do update set through_id=excluded.through_id,summary=excluded.summary,updated_at=now(); end if;
  end if;
 end if;
 return jsonb_build_object('status','success','message_id',m,'response',p_response);
end $$;

-- Explicit user review & approval. Never replace an active/paused/completed plan.
create or replace function public.sp_assistant_roadmap(p_id uuid,p_apply boolean default false,p_offset integer default 0)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare a sp_assistant_roadmaps; g sp_goals; me uuid:=sp_uid();
begin
 select x.* into a from sp_assistant_roadmaps x join sp_assistant_threads t on t.id=x.thread_id where x.id=p_id and t.user_id=me;
 if not found then raise exception 'Unknown proposal' using errcode='42501'; end if;
 select * into g from sp_goals where id=a.goal_id and user_id=me for update;
 if not found then raise exception 'Unknown goal'; end if;
 if p_apply then
  if a.applied then return '{"ok":true}'; end if;
  if g.status<>'draft' or md5(g.plan::text)<>a.draft_etag or exists(select 1 from sp_goal_progress where goal_id=g.id)
   or not sp_can_access(me,'ai_goal_generation') then raise exception 'Draft or entitlement changed; keep the standard roadmap'; end if;
  update sp_goals set plan=a.plan,source='ai' where id=g.id;
  update sp_assistant_roadmaps set applied=true where id=a.id;
  return '{"ok":true}';
 end if;
 return jsonb_build_object('phases',a.plan->'phases','planned_minutes',a.plan->'planned_minutes','applied',a.applied,
  'days',coalesce((select jsonb_agg(d order by n) from jsonb_array_elements(a.plan->'days') with ordinality x(d,n)
   where n>greatest(0,p_offset) and n<=greatest(0,p_offset)+14),'[]'));
end $$;

do $$ declare t text; begin
 foreach t in array array['sp_assistant_test_users','sp_assistant_privacy','sp_assistant_threads','sp_assistant_messages','sp_assistant_memory',
 'sp_assistant_requests','sp_assistant_quizzes','sp_assistant_roadmaps','sp_assistant_summaries'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on table public.%I from public,anon,authenticated',t);
 end loop;
end $$;
revoke all on sequence public.sp_assistant_messages_id_seq from public,anon,authenticated;
revoke all on function public.sp_assistant_allowed(uuid),public.sp_assistant_consent(uuid,text),public.sp_feature_remaining(uuid,text),
 public.sp_assistant_reserve(uuid,uuid,uuid,text,text,text,text,bigint,bigint,bigint),
 public.sp_assistant_context(uuid,uuid,text,text,text),public.sp_assistant_finish(uuid,uuid,boolean,text,jsonb,jsonb,jsonb,integer,integer)
 from public,anon,authenticated;
grant execute on function public.sp_assistant_reserve(uuid,uuid,uuid,text,text,text,text,bigint,bigint,bigint),
 public.sp_assistant_context(uuid,uuid,text,text,text),public.sp_assistant_finish(uuid,uuid,boolean,text,jsonb,jsonb,jsonb,integer,integer) to service_role;
revoke all on function public.sp_assistant_manage(text,jsonb),public.sp_assistant_roadmap(uuid,boolean,integer) from public,anon,authenticated;
grant execute on function public.sp_assistant_manage(text,jsonb),public.sp_assistant_roadmap(uuid,boolean,integer) to authenticated;
notify pgrst,'reload schema';
