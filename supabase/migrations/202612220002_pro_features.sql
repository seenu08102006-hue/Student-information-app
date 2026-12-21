-- Reports derive from existing private study sessions; basic analytics and
-- personal data export remain free. Only the richer report operation is gated.
create or replace function public.sp_learning_report(p_days integer)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare me uuid:=public.sp_uid(); first_day date; today date:=(now() at time zone 'UTC')::date; result jsonb;
begin
 perform public.sp_require_feature('learning_reports');
 if p_days is null or p_days not in (7,30) then raise exception 'Choose 7 or 30 days'; end if;
 first_day:=today-p_days+1;
 with daily as (
 select (s.created_at at time zone 'UTC')::date d,sum(s.seconds)::bigint seconds,count(*) sessions
 from sp_goal_sessions s join sp_goals g on g.id=s.goal_id
 where g.user_id=me and s.ended_at is not null and s.created_at>=first_day::timestamp at time zone 'UTC'
 group by 1
 ), days as (
 select x::date d,coalesce(a.seconds,0) seconds,coalesce(a.sessions,0) sessions from generate_series(first_day,today,interval '1 day') x left join daily a on a.d=x::date
 )
 select jsonb_build_object('days',jsonb_agg(jsonb_build_object('date',d,'seconds',seconds,'sessions',sessions) order by d),
 'total_seconds',sum(seconds),'sessions',sum(sessions),'active_days',count(*) filter(where seconds>0),
 'average_active_seconds',coalesce(round(avg(seconds) filter(where seconds>0)),0),
 'longest_day_seconds',max(seconds),'period_days',p_days,'timezone','UTC') into result from days;
 return result;
end $$;

create table if not exists public.sp_opportunity_tracking (
 user_id uuid not null references auth.users(id) on delete cascade,
 event_id integer not null references public.events(id) on delete cascade,
 status text not null default 'interested' check(status in ('interested','applied','interview','accepted','declined','withdrawn')),
 offsets integer[] not null default '{}', updated_at timestamptz not null default now(),
 primary key(user_id,event_id)
);
create table if not exists public.sp_deadline_deliveries (
 user_id uuid not null references auth.users(id) on delete cascade,
 event_id integer not null references public.events(id) on delete cascade,
 deadline timestamptz not null, offset_minutes integer not null,
 sent_at timestamptz not null default now(), primary key(user_id,event_id,deadline,offset_minutes)
);
create or replace function public.sp_opportunity_tracking_get(p_event integer)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare me uuid:=public.sp_uid(); t sp_opportunity_tracking;
begin
 -- Previously entered tracking data remains visible after downgrade.
 select * into t from sp_opportunity_tracking where user_id=me and event_id=p_event;
 return jsonb_build_object('status',t.status,'offsets',coalesce(to_jsonb(t.offsets),'[]'::jsonb),
 'can_track',public.sp_can_access(me,'opportunity_tracking'),'can_remind',public.sp_can_access(me,'deadline_reminders'));
end $$;
create or replace function public.sp_opportunity_tracking_set(p_event integer,p_status text default null,p_offsets integer[] default null)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare me uuid:=public.sp_uid(); clean integer[];
begin
 if not exists(select 1 from sp_saved where user_id=me and event_id=p_event) then raise exception 'Save this opportunity first'; end if;
 if p_status is null and p_offsets is null then raise exception 'Choose a tracking status or reminders'; end if;
 if p_status is not null then perform public.sp_require_feature('opportunity_tracking'); end if;
 if p_offsets is not null then
  perform public.sp_require_feature('deadline_reminders');
  if cardinality(p_offsets)>3 or exists(select 1 from unnest(p_offsets) o where o is null or o not in (60,360,1440,2880,10080)) then raise exception 'Invalid reminder choices'; end if;
  if cardinality(p_offsets)>0 and not exists(select 1 from events where id=p_event and deadline>now()) then raise exception 'No upcoming deadline'; end if;
  select coalesce(array_agg(distinct o order by o),'{}') into clean from unnest(p_offsets) o;
 end if;
 insert into sp_opportunity_tracking(user_id,event_id,status,offsets) values(me,p_event,coalesce(p_status,'interested'),coalesce(clean,'{}'))
 on conflict(user_id,event_id) do update set status=coalesce(p_status,sp_opportunity_tracking.status),offsets=coalesce(clean,sp_opportunity_tracking.offsets),updated_at=now();
 return public.sp_opportunity_tracking_get(p_event);
end $$;
-- Polling uses server time and current entitlements. Atomic delivery receipts
-- avoid duplicates across concurrent devices. A missed device delivery is
-- best effort (same scheduling guarantee as standard opportunity notifications).
create or replace function public.sp_due_deadline_reminders()
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare me uuid:=public.sp_uid(); result jsonb;
begin
 if not public.sp_can_access(me,'deadline_reminders') then return '{"items":[]}'; end if;
 with due as (
 select t.event_id,e.deadline,o.offset_minutes,e.title
 from sp_opportunity_tracking t join sp_saved s using(user_id,event_id) join events e on e.id=t.event_id
 cross join lateral unnest(t.offsets) o(offset_minutes)
 where t.user_id=me and e.active and e.deadline>now()
 and e.deadline-make_interval(mins=>o.offset_minutes)<=now()
 and e.deadline-make_interval(mins=>o.offset_minutes)>=now()-interval '24 hours'
 and not exists(select 1 from sp_deadline_deliveries d where d.user_id=me and d.event_id=t.event_id and d.deadline=e.deadline and d.offset_minutes=o.offset_minutes)
 order by e.deadline limit 10
 ), inserted as (
 insert into sp_deadline_deliveries(user_id,event_id,deadline,offset_minutes)
 select me,event_id,deadline,offset_minutes from due on conflict do nothing returning event_id,deadline,offset_minutes
 )
 select jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('event_id',d.event_id,'title',d.title,'deadline',sp_iso(d.deadline),'offset_minutes',d.offset_minutes)),'[]')) into result from due d join inserted i using(event_id,deadline,offset_minutes);
 return result;
end $$;
alter table public.sp_opportunity_tracking enable row level security;
alter table public.sp_deadline_deliveries enable row level security;
revoke all on public.sp_opportunity_tracking,public.sp_deadline_deliveries from public,anon,authenticated;
revoke all on function public.sp_learning_report(integer),public.sp_opportunity_tracking_get(integer),public.sp_opportunity_tracking_set(integer,text,integer[]),public.sp_due_deadline_reminders() from public,anon,authenticated;
grant execute on function public.sp_learning_report(integer),public.sp_opportunity_tracking_get(integer),public.sp_opportunity_tracking_set(integer,text,integer[]),public.sp_due_deadline_reminders() to authenticated;
notify pgrst,'reload schema';
