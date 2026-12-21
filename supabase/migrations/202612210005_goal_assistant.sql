create table if not exists public.sp_goal_ai_history(
 id uuid primary key default gen_random_uuid(), goal_id uuid not null references public.sp_goals(id) on delete cascade,
 request_key uuid not null, feature text not null check(feature in ('assistant','quiz','course_analysis')),
 question text not null check(length(question)<=2000), result jsonb not null check(jsonb_typeof(result)='object' and octet_length(result::text)<=40000),
 score integer check(score>=0), total integer check(total between 1 and 10), created_at timestamptz not null default now(),
 unique(goal_id,request_key)
);
alter table public.sp_goal_ai_history enable row level security;
revoke all on public.sp_goal_ai_history from public,anon,authenticated;
create or replace function public.sp_goal_ai_history(p_goal uuid,p_action text,p_id uuid default null,p_answers jsonb default null)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare g sp_goals; h sp_goal_ai_history; n integer; score_count integer;
begin
 select * into g from sp_goals where id=p_goal and user_id=public.sp_uid() for update;
 if not found then raise exception 'Unknown goal' using errcode='42501'; end if;
 if p_action='list' then
  return jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(x) order by created_at desc) from (select * from sp_goal_ai_history where goal_id=g.id order by created_at desc limit 50) x),'[]'::jsonb));
 elsif p_action='clear' then
  delete from sp_goal_ai_history where goal_id=g.id;
  return '{"ok":true}';
 elsif p_action='grade' then
  select * into h from sp_goal_ai_history where id=p_id and goal_id=g.id and feature='quiz';
  if not found then raise exception 'Unknown quiz' using errcode='42501'; end if;
  n:=jsonb_array_length(h.result->'questions');
  if jsonb_typeof(p_answers) is distinct from 'array' or jsonb_array_length(p_answers)<>n or exists(select 1 from jsonb_array_elements(p_answers) a where a::text not in ('0','1','2','3')) then raise exception 'Invalid answers'; end if;
  select count(*) into score_count from jsonb_array_elements(h.result->'questions') with ordinality q(question,idx)
  where q.question->>'correct'=p_answers->>(q.idx::integer-1);
  update sp_goal_ai_history set score=score_count,total=n where id=h.id;
  return jsonb_build_object('score',score_count,'total',n);
 end if;
 raise exception 'Invalid assistant action';
end $$;
create or replace function public.sp_goal_ai_store(p_user uuid,p_goal uuid,p_key uuid,p_feature text,p_question text,p_result jsonb)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare h sp_goal_ai_history; g sp_goals;
begin
 select * into g from sp_goals where id=p_goal and user_id=p_user and status in ('active','paused') for update;
 if not found then raise exception 'Unknown goal' using errcode='42501'; end if;
 if not exists(select 1 from sp_ai_requests where user_id=p_user and request_key=p_key and feature=p_feature and status='pending') then raise exception 'Unknown AI request' using errcode='42501'; end if;
 insert into sp_goal_ai_history(goal_id,request_key,feature,question,result) values(g.id,p_key,p_feature,p_question,p_result) on conflict(goal_id,request_key) do update set result=sp_goal_ai_history.result returning * into h;
 return to_jsonb(h);
end $$;
revoke all on function public.sp_goal_ai_history(uuid,text,uuid,jsonb),public.sp_goal_ai_store(uuid,uuid,uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.sp_goal_ai_history(uuid,text,uuid,jsonb) to authenticated;
grant execute on function public.sp_goal_ai_store(uuid,uuid,uuid,text,text,jsonb) to service_role;
notify pgrst,'reload schema';
