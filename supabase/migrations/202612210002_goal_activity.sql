create table if not exists public.sp_goal_sessions(
 id uuid primary key default gen_random_uuid(),
 goal_id uuid not null references public.sp_goals(id) on delete cascade,
 day_number integer not null check(day_number between 1 and 365),
 task_index integer not null check(task_index>=0),
 seconds integer not null default 0 check(seconds between 0 and 86400),
 running_since timestamptz, ended_at timestamptz, created_at timestamptz not null default now()
);
create unique index if not exists sp_goal_one_timer on public.sp_goal_sessions(goal_id) where ended_at is null;
create table if not exists public.sp_goal_resources(
 id uuid primary key default gen_random_uuid(), goal_id uuid not null references public.sp_goals(id) on delete cascade,
 title text not null check(length(title) between 1 and 150), url text not null check(url like 'https://%' and length(url)<=2000),
 kind text not null check(kind in ('owned','free','paid','documentation','practice','video','project','paper','other')),
 notes text not null default '' check(length(notes)<=4000),
 day_number integer check(day_number between 1 and 365), completed boolean not null default false
);
create or replace function public.sp_goal_activity(p_goal uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if not exists(select 1 from sp_goals where id=p_goal and user_id=public.sp_uid()) then raise exception 'Unknown goal' using errcode='42501'; end if;
 return jsonb_build_object('sessions',coalesce((select jsonb_agg(to_jsonb(s) order by created_at desc) from sp_goal_sessions s where goal_id=p_goal),'[]'::jsonb),'resources',coalesce((select jsonb_agg(to_jsonb(r) order by title) from sp_goal_resources r where goal_id=p_goal),'[]'::jsonb));
end $$;
-- Reopening a task must not discard its private notes.
alter table public.sp_goal_progress drop constraint if exists sp_goal_progress_state_check;
alter table public.sp_goal_progress add constraint sp_goal_progress_state_check check(state in ('not_started','completed','skipped','in_progress','rescheduled'));
create or replace function public.sp_goal_task_state(p_goal uuid,p_day integer,p_task integer,p_state text,p_date date,p_note text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare g sp_goals;
begin
 select * into g from sp_goals where id=p_goal and user_id=public.sp_uid() and status in ('active','paused') for update;
 if not found or p_day<1 or p_day>g.duration or p_task<0 or p_task>=jsonb_array_length(g.plan->'days'->(p_day-1)->'tasks') then raise exception 'Unknown goal or task' using errcode='42501'; end if;
 if p_state='skipped' and g.plan->'days'->(p_day-1)->'tasks'->p_task->>'type'='project' then raise exception 'The final project is required'; end if;
 if p_state='rescheduled' and p_date is null then raise exception 'Choose a new date'; end if;
 if p_state in ('not_started','completed','skipped','in_progress','rescheduled') then
 insert into sp_goal_progress(goal_id,day_number,task_index,state,scheduled_date,note) values(p_goal,p_day,p_task,p_state,case when p_state='rescheduled' then p_date else null end,coalesce(p_note,''))
 on conflict(goal_id,day_number,task_index) do update set state=excluded.state,scheduled_date=excluded.scheduled_date,note=excluded.note,completed_at=now();
 else raise exception 'Invalid task state'; end if;
 return '{"ok":true}';
end $$;
create or replace function public.sp_goal_timer(p_goal uuid,p_day integer,p_task integer,p_action text,p_seconds integer default 0)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare g sp_goals; s sp_goal_sessions; elapsed integer;
begin
 select * into g from sp_goals where id=p_goal and user_id=public.sp_uid() and status='active' for update;
 if not found or p_day<1 or p_day>g.duration or p_task<0 or p_task>=jsonb_array_length(g.plan->'days'->(p_day-1)->'tasks') then raise exception 'Unknown goal or task' using errcode='42501'; end if;
 select * into s from sp_goal_sessions where goal_id=p_goal and ended_at is null for update;
 if p_action='start' then
  if found then raise exception 'Stop the current timer first'; end if;
  insert into sp_goal_sessions(goal_id,day_number,task_index,running_since) values(p_goal,p_day,p_task,now());
 elsif p_action='manual' then
  if p_seconds<60 or p_seconds>86400 then raise exception 'Invalid study time'; end if;
  insert into sp_goal_sessions(goal_id,day_number,task_index,seconds,ended_at) values(p_goal,p_day,p_task,p_seconds,now());
 else
  if not found or s.day_number<>p_day or s.task_index<>p_task then raise exception 'No timer for that task'; end if;
  elapsed:=least(86400,s.seconds+coalesce(greatest(0,extract(epoch from now()-s.running_since)::integer),0));
  if p_action='pause' and s.running_since is not null then update sp_goal_sessions set seconds=elapsed,running_since=null where id=s.id;
  elsif p_action='resume' and s.running_since is null then update sp_goal_sessions set running_since=now() where id=s.id;
  elsif p_action='stop' then update sp_goal_sessions set seconds=elapsed,running_since=null,ended_at=now() where id=s.id;
  else raise exception 'Invalid timer action'; end if;
 end if;
 return public.sp_goal_activity(p_goal);
end $$;
create or replace function public.sp_goal_resource(p_goal uuid,p_action text,p_id uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare g sp_goals;
begin
 select * into g from sp_goals where id=p_goal and user_id=public.sp_uid() for update;
 if not found then raise exception 'Unknown goal' using errcode='42501'; end if;
 if p_action='add' then
 if (p_data->>'day_number')::integer>g.duration then raise exception 'Invalid day'; end if;
 insert into sp_goal_resources(goal_id,title,url,kind,notes,day_number) values(p_goal,p_data->>'title',p_data->>'url',p_data->>'kind',coalesce(p_data->>'notes',''),(p_data->>'day_number')::integer);
 elsif p_action='delete' then delete from sp_goal_resources where id=p_id and goal_id=p_goal;
 elsif p_action='complete' then update sp_goal_resources set completed=coalesce((p_data->>'completed')::boolean,false) where id=p_id and goal_id=p_goal;
 else raise exception 'Invalid resource action'; end if;
 return public.sp_goal_activity(p_goal);
end $$;
-- Stop persisted timers on pause or completion. Cascades handle deletion.
create or replace function public.sp_goal_stop_timer_on_status()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if new.status in ('paused','completed') and old.status<>new.status then
 update sp_goal_sessions set seconds=least(86400,seconds+coalesce(greatest(0,extract(epoch from now()-running_since)::integer),0)),running_since=null,ended_at=now() where goal_id=new.id and ended_at is null;
 end if;
 return new;
end $$;
drop trigger if exists sp_goal_stop_timer on public.sp_goals;
create trigger sp_goal_stop_timer after update of status on public.sp_goals for each row execute function public.sp_goal_stop_timer_on_status();
alter table public.sp_goal_sessions enable row level security;
alter table public.sp_goal_resources enable row level security;
revoke all on table public.sp_goal_sessions,public.sp_goal_resources from public,anon,authenticated;
revoke all on function public.sp_goal_activity(uuid),public.sp_goal_task_state(uuid,integer,integer,text,date,text),public.sp_goal_timer(uuid,integer,integer,text,integer),public.sp_goal_resource(uuid,text,uuid,jsonb),public.sp_goal_stop_timer_on_status() from public,anon,authenticated;
grant execute on function public.sp_goal_activity(uuid),public.sp_goal_task_state(uuid,integer,integer,text,date,text),public.sp_goal_timer(uuid,integer,integer,text,integer),public.sp_goal_resource(uuid,text,uuid,jsonb) to authenticated;
notify pgrst,'reload schema';
-- Device local wall clock is used only for reminder scheduling, never auth.
create or replace function public.sp_goal_reminder(p_date date,p_time time)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare g sp_goals; n integer; pending integer; reminder time;
begin
 select * into g from sp_goals where user_id=public.sp_uid() and status='active';
 if not found or coalesce(g.preferences->>'reminder','')='' then return '{"due":false}'; end if;
 reminder:=(g.preferences->>'reminder')::time;
 if p_time<reminder or extract(epoch from p_time)-extract(epoch from reminder)>5400 then return '{"due":false}'; end if;
 n:=p_date-g.start_date+1;
 select count(*) into pending
 from jsonb_array_elements(g.plan->'days') with ordinality days(day,day_idx)
 cross join lateral jsonb_array_elements(days.day->'tasks') with ordinality t(task,idx)
 left join sp_goal_progress p on p.goal_id=g.id and p.day_number=days.day_idx and p.task_index=t.idx-1
 where coalesce(p.state,'not_started') not in ('completed','skipped')
 and ((p.state='rescheduled' and p.scheduled_date=p_date) or
      (coalesce(p.state,'not_started')<>'rescheduled' and days.day_idx=n));
 return jsonb_build_object('due',pending>0,'key',g.id::text || ':' || p_date::text);
end $$;
revoke all on function public.sp_goal_reminder(date,time) from public,anon,authenticated;
grant execute on function public.sp_goal_reminder(date,time) to authenticated;
notify pgrst,'reload schema';
