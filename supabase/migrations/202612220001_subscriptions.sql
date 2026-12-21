-- Reapplied by the hourly collector. No grants, checkout activation, or test
-- subscriptions are created automatically. premium_until remains legacy grants.
create table if not exists public.sp_billing_accounts (
 user_id uuid primary key references auth.users(id) on delete cascade,
 binding uuid not null unique default gen_random_uuid()
);
create table if not exists public.sp_subscription_plans (
 product text not null, base_plan text not null, period_months integer not null,
 primary key(product,base_plan), check(period_months in (1,12))
);
insert into public.sp_subscription_plans values ('studentsphere_pro','monthly',1),('studentsphere_pro','yearly',12) on conflict do nothing;
create table if not exists public.sp_billing_purchases (
 token_hash text primary key check(token_hash ~ '^[a-f0-9]{64}$'),
 user_id uuid references auth.users(id) on delete set null,
 encrypted_token text check(length(encrypted_token)<=20000),
 product text not null, base_plan text not null,
 state text not null check(state in ('pending','active','grace','canceled','hold','paused','expired','revoked','unknown','replaced')),
 started_at timestamptz, expires_at timestamptz, auto_renew boolean not null default false,
 acknowledged boolean not null default false,
 is_test boolean not null default false,
 checked_at timestamptz not null, updated_at timestamptz not null default now(),
 foreign key(product,base_plan) references public.sp_subscription_plans(product,base_plan)
);
create index if not exists sp_billing_user on public.sp_billing_purchases(user_id,expires_at);
create index if not exists sp_billing_recheck on public.sp_billing_purchases(checked_at) where encrypted_token is not null;
create table if not exists public.sp_billing_replacements (
 old_hash text primary key, new_hash text not null, created_at timestamptz not null default now()
);
create table if not exists public.sp_billing_events (
 id bigint generated always as identity primary key,
 token_hash text not null references public.sp_billing_purchases(token_hash),
 state text not null, created_at timestamptz not null default now()
);
create table if not exists public.sp_billing_limits (
 user_id uuid primary key references auth.users(id) on delete cascade,
 minute timestamptz not null, requests integer not null
);
create table if not exists public.sp_feature_config (
 feature text primary key, name text not null, description text not null,
 free_enabled boolean not null, pro_enabled boolean not null,
 free_limit integer, pro_limit integer, reset_period text check(reset_period in ('day','month')),
 enabled boolean not null default false, implemented boolean not null default false
);
insert into public.sp_feature_config values
 ('learning_reports','Learning reports','Weekly and monthly study summaries, habit statistics and formatted export.',false,true,null,null,null,true,true),
 ('deadline_reminders','Custom deadline reminders','Choose multiple alerts for saved opportunity deadlines.',false,true,null,null,null,true,true),
 ('opportunity_tracking','Opportunity tracking','Track application status for saved opportunities.',false,true,null,null,null,true,true),
 ('calendar_sync','Calendar integration','Add saved opportunity deadlines to an external calendar.',false,true,null,null,null,false,false),
 ('advanced_filtering','Advanced filtering','Personalized saved opportunity filters.',false,true,null,null,null,false,false),
 ('advanced_notifications','Advanced notifications','Rule-based notification preferences.',false,true,null,null,null,false,false),
 ('ad_free','Ad-free','No advertisements.',false,true,null,null,null,false,false),
 ('ai_assistant','AI assistant','Future feature.',true,true,5,30,'day',false,false),
 ('ai_goal_generation','AI roadmap','Future feature.',true,true,1,5,'month',false,false),
 ('ai_course_analysis','AI course analysis','Future feature.',false,true,0,5,'month',false,false),
 ('ai_quiz_generation','AI quiz','Future feature.',true,true,2,20,'month',false,false),
 ('ai_practice_generation','AI practice','Future feature.',false,true,0,null,'month',false,false),
 ('ai_skill_gap_analysis','AI skill gap','Future feature.',false,true,0,null,'month',false,false),
 ('ai_research_summary','AI research summary','Future feature.',false,true,0,null,'month',false,false),
 ('ai_news_summary','AI news summary','Future feature.',false,true,0,null,'month',false,false),
 ('ai_resume_analysis','AI resume analysis','Future feature.',false,true,0,null,'month',false,false),
 ('ai_mock_interview','AI mock interview','Future feature.',false,true,0,null,'month',false,false),
 ('ai_opportunity_matching','AI matching','Future feature.',false,true,0,null,'month',false,false),
 ('ai_career_recommendations','AI career recommendations','Future feature.',false,true,0,null,'month',false,false)
on conflict(feature) do nothing;
create table if not exists public.sp_feature_usage (
 user_id uuid not null references auth.users(id) on delete cascade,
 feature text not null references public.sp_feature_config(feature), period_start date not null,
 used integer not null default 0 check(used>=0), primary key(user_id,feature,period_start)
);
insert into public.sp_settings values ('play_checkout_enabled','false'),('play_test_mode','false') on conflict(key) do nothing;
delete from public.sp_settings where key='free_domain_limit';

-- Legacy premium grants stay intact. Verified Play access is time-bounded by
-- both Google expiry and freshness, never copied into the legacy grant column.
create or replace function public.sp_effective_premium_until(p public.sp_profiles)
returns timestamptz language sql stable set search_path=public,pg_temp as $$
 select greatest(p.premium_until, (select max(least(b.expires_at,b.checked_at+interval '48 hours'))
 from sp_billing_purchases b where b.user_id=p.user_id and b.acknowledged
 and b.state in ('active','grace','canceled') and b.expires_at>now()
 and b.checked_at>now()-interval '48 hours'
 and (not b.is_test or (select value='true'::jsonb from sp_settings where key='play_test_mode'))))
$$;
create or replace function public.sp_can_access(p_user uuid,p_feature text)
returns boolean language sql stable set search_path=public,pg_temp as $$
 select coalesce((select c.enabled and c.implemented and left(c.feature,3)<>'ai_'
 and (c.free_enabled or (c.pro_enabled and public.sp_is_premium(p)))
 from sp_feature_config c join sp_profiles p on p.user_id=p_user where c.feature=p_feature),false)
$$;
create or replace function public.sp_require_feature(p_feature text)
returns void language plpgsql stable set search_path=public,pg_temp as $$
begin
 if not public.sp_can_access(public.sp_uid(),p_feature) then
  raise exception 'This feature requires an active Student Pro entitlement.' using errcode='42501';
 end if;
end $$;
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
 'remaining',case when public.sp_is_premium(p) then c.pro_limit else c.free_limit end,'reset_period',c.reset_period)
 order by c.feature) from sp_feature_config c where c.enabled and c.implemented and left(c.feature,3)<>'ai_'),'[]'::jsonb));
end $$;

-- Only backend service role may retrieve account association and encrypted tokens.
create or replace function public.sp_billing_context(p_user uuid)
returns jsonb language sql security definer set search_path=public,pg_temp as $$
 select jsonb_build_object('binding', (select binding from sp_billing_accounts where user_id=p_user),
 'checkout_enabled',coalesce((select value='true'::jsonb from sp_settings where key='play_checkout_enabled'),false),
 'test_mode',coalesce((select value='true'::jsonb from sp_settings where key='play_test_mode'),false))
$$;
create or replace function public.sp_billing_rate(p_user uuid)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $$
declare n integer; bucket timestamptz:=date_trunc('minute',clock_timestamp());
begin
 insert into sp_billing_limits(user_id,minute,requests) values(p_user,bucket,1)
 on conflict(user_id) do update set requests=case when sp_billing_limits.minute=bucket then sp_billing_limits.requests+1 else 1 end,minute=bucket
 returning requests into n;
 return n<=8;
end $$;
create or replace function public.sp_billing_lookup(p_hash text)
returns jsonb language sql security definer set search_path=public,pg_temp as $$
 select to_jsonb(b) from sp_billing_purchases b where token_hash=p_hash
$$;
create or replace function public.sp_billing_owner(p_binding uuid)
returns uuid language sql security definer set search_path=public,pg_temp as $$
 select user_id from sp_billing_accounts where binding=p_binding
$$;
create or replace function public.sp_billing_due(p_user uuid default null)
returns jsonb language sql security definer set search_path=public,pg_temp as $$
 select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
 select token_hash,user_id,encrypted_token from sp_billing_purchases
 where user_id is not null and encrypted_token is not null and state<>'replaced'
 and (p_user is not null and user_id=p_user or p_user is null and
 ((state not in ('expired','revoked') and checked_at<now()-interval '6 hours')
 or (not acknowledged and state in ('active','grace','canceled') and checked_at<now()-interval '5 minutes')))
 order by checked_at limit 30) x
$$;

-- A single short transaction serializes token claims and replacement chains.
-- Network calls are never performed while the lock is held.
create or replace function public.sp_billing_record(p_user uuid,p_hash text,p_cipher text,p_linked text,p_product text,p_plan text,p_state text,
 p_start timestamptz,p_expiry timestamptz,p_renew boolean,p_ack boolean,p_test boolean,p_checked timestamptz)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare old sp_billing_purchases; prior sp_billing_purchases; ctx jsonb;
begin
 perform pg_advisory_xact_lock(71203226);
 if not exists(select 1 from sp_billing_accounts where user_id=p_user) then raise exception 'Unknown account' using errcode='42501'; end if;
 ctx:=public.sp_billing_context(p_user);
 if p_test and not (ctx->>'test_mode')::boolean then raise exception 'Test purchase not permitted' using errcode='42501'; end if;
 if p_checked is null or p_checked>clock_timestamp()+interval '1 minute' or p_checked<clock_timestamp()-interval '5 minutes'
 or p_hash is null or p_hash !~ '^[a-f0-9]{64}$' or p_cipher is null or p_linked=p_hash then raise exception 'Invalid verification'; end if;
 select * into old from sp_billing_purchases where token_hash=p_hash;
 if found and old.user_id is distinct from p_user then raise exception 'Purchase belongs to another account' using errcode='42501'; end if;
 if exists(select 1 from sp_billing_replacements where old_hash=p_hash) then return '{"result":"replaced"}'; end if;
 if old.checked_at>p_checked then return '{"result":"stale"}'; end if;
 if p_linked is not null then
  select * into prior from sp_billing_purchases where token_hash=p_linked;
  if found and prior.user_id is distinct from p_user then raise exception 'Purchase belongs to another account' using errcode='42501'; end if;
  if exists(select 1 from sp_billing_replacements where old_hash=p_linked and new_hash<>p_hash) then
   raise exception 'Purchase already replaced' using errcode='42501';
  end if;
 end if;
 insert into sp_billing_purchases(token_hash,user_id,encrypted_token,product,base_plan,state,started_at,expires_at,auto_renew,acknowledged,is_test,checked_at)
 values(p_hash,p_user,p_cipher,p_product,p_plan,p_state,p_start,p_expiry,p_renew,p_ack,p_test,p_checked)
 on conflict(token_hash) do update set encrypted_token=excluded.encrypted_token,base_plan=excluded.base_plan,state=excluded.state,
 started_at=excluded.started_at,expires_at=excluded.expires_at,auto_renew=excluded.auto_renew,acknowledged=excluded.acknowledged,
 checked_at=excluded.checked_at,updated_at=now();
 if old.token_hash is null or old.state<>p_state or old.expires_at is distinct from p_expiry or old.acknowledged<>p_ack then
  insert into sp_billing_events(token_hash,state) values(p_hash,p_state);
 end if;
 if p_linked is not null and p_ack and p_state in ('active','grace','canceled') and p_expiry>now() then
  insert into sp_billing_replacements(old_hash,new_hash) values(p_linked,p_hash) on conflict do nothing;
  update sp_billing_purchases set state='replaced',encrypted_token=null,updated_at=now() where token_hash=p_linked;
 end if;
 return '{"result":"recorded"}';
end $$;
-- Deletion removes personal association and ciphertext but retains an opaque
-- hash tombstone (prevents reclaiming a previously owned Play token).
create or replace function public.sp_billing_redact_orphan()
returns trigger language plpgsql set search_path=public,pg_temp as $$
begin
 if new.user_id is null then new.encrypted_token:=null;end if;
 return new;
end $$;
drop trigger if exists sp_billing_redact on public.sp_billing_purchases;
create trigger sp_billing_redact before insert or update on public.sp_billing_purchases for each row execute function public.sp_billing_redact_orphan();
create or replace function public.sp_billing_forget_user()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
begin
 update sp_billing_purchases set encrypted_token=null where user_id=old.id;
 return old;
end $$;
drop trigger if exists sp_billing_forget on auth.users;
create trigger sp_billing_forget before delete on auth.users for each row execute function public.sp_billing_forget_user();

-- Aggregate-only service metrics. Prices/proceeds not inferred from list prices.
create or replace function public.sp_billing_metrics()
returns jsonb language sql security definer set search_path=public,pg_temp as $$
 select jsonb_build_object('registered',(select count(*) from auth.users),
 'pro',(select count(*) from sp_profiles p where public.sp_is_premium(p)),
 'free',(select count(*) from sp_profiles p where not public.sp_is_premium(p)),
 'active_monthly',(select count(distinct user_id) from sp_billing_purchases where base_plan='monthly' and acknowledged and state in ('active','grace','canceled') and least(expires_at,checked_at+interval '48 hours')>now() and user_id is not null and not is_test),
 'active_yearly',(select count(distinct user_id) from sp_billing_purchases where base_plan='yearly' and acknowledged and state in ('active','grace','canceled') and least(expires_at,checked_at+interval '48 hours')>now() and user_id is not null and not is_test),
 'states',(select coalesce(jsonb_object_agg(state,n),'{}') from (select state,count(*) n from sp_billing_events group by state) s))
$$;
-- Explicit grants must be restored after schema.sql revokes every public function.
do $$
declare t text; f record;
begin
 foreach t in array array['sp_billing_accounts','sp_subscription_plans','sp_billing_purchases','sp_billing_replacements','sp_billing_events','sp_billing_limits','sp_feature_config','sp_feature_usage'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
 end loop;
 for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
 and (p.proname like 'sp_billing_%' or p.proname in ('sp_effective_premium_until','sp_can_access','sp_require_feature')) loop
  execute format('revoke all on function %s from public,anon,authenticated',f.sig);
 end loop;
end $$;
grant execute on function public.sp_billing_status() to authenticated;
grant execute on function public.sp_billing_context(uuid),public.sp_billing_rate(uuid),public.sp_billing_lookup(text),
 public.sp_billing_owner(uuid),public.sp_billing_due(uuid),public.sp_billing_record(uuid,text,text,text,text,text,text,timestamptz,timestamptz,boolean,boolean,boolean,timestamptz),public.sp_billing_metrics() to service_role;
revoke all on sequence public.sp_billing_events_id_seq from public,anon,authenticated;
notify pgrst,'reload schema';
