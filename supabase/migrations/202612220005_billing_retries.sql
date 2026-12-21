-- Durable notification deduplication and reconciliation attempt metadata. The
-- purchase token is still fetched from Google on the first handling of a signal.
create table if not exists public.sp_billing_notifications (
 message_id text primary key check(length(message_id) between 1 and 128),
 done boolean not null default false, attempted_at timestamptz not null default now()
);
create table if not exists public.sp_billing_attempts (
 token_hash text primary key references public.sp_billing_purchases(token_hash) on delete cascade,
 attempted_at timestamptz not null default now(), consecutive_failures integer not null default 0
);
create or replace function public.sp_billing_notification_claim(p_id text)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare claimed text;
begin
 if p_id is null or length(p_id) not between 1 and 128 then raise exception 'Invalid message ID';end if;
 insert into sp_billing_notifications(message_id) values(p_id)
 on conflict(message_id) do update set attempted_at=now() where not sp_billing_notifications.done and sp_billing_notifications.attempted_at<now()-interval '2 minutes'
 returning message_id into claimed;
 if claimed is not null then return 'claimed';end if;
 if exists(select 1 from sp_billing_notifications where message_id=p_id and done) then return 'done';end if;
 return 'busy';
end $$;
create or replace function public.sp_billing_notification_finish(p_id text,p_success boolean)
returns void language sql security definer set search_path=public,pg_temp as $$
 update sp_billing_notifications set done=p_success,attempted_at=case when p_success then now() else now()-interval '3 minutes' end where message_id=p_id and not done
$$;
create or replace function public.sp_billing_attempt(p_hash text,p_success boolean)
returns void language sql security definer set search_path=public,pg_temp as $$
 insert into sp_billing_attempts(token_hash,attempted_at,consecutive_failures) select token_hash,now(),case when p_success then 0 else 1 end from sp_billing_purchases where token_hash=p_hash
 on conflict(token_hash) do update set attempted_at=now(),consecutive_failures=case when p_success then 0 else least(sp_billing_attempts.consecutive_failures+1,1000000) end
$$;
-- Failed tokens move behind other due rows, rather than starving the queue.
create or replace function public.sp_billing_due(p_user uuid default null)
returns jsonb language sql security definer set search_path=public,pg_temp as $$
 select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
 select b.token_hash,b.user_id,b.encrypted_token from sp_billing_purchases b left join sp_billing_attempts a using(token_hash)
 where b.user_id is not null and b.encrypted_token is not null and b.state<>'replaced'
 and (p_user is not null and b.user_id=p_user or p_user is null and
 ((b.state not in ('expired','revoked') and b.checked_at<now()-interval '6 hours')
 or (not b.acknowledged and b.state in ('active','grace','canceled') and b.checked_at<now()-interval '5 minutes'))
 and (a.attempted_at is null or a.attempted_at<now()-interval '5 minutes'))
 order by greatest(b.checked_at,a.attempted_at) limit 30) x
$$;
create or replace function public.sp_billing_prune_notifications()
returns void language sql security definer set search_path=public,pg_temp as $$
 delete from sp_billing_notifications where attempted_at<now()-interval '30 days'
$$;
alter table public.sp_billing_notifications enable row level security;
alter table public.sp_billing_attempts enable row level security;
revoke all on public.sp_billing_notifications,public.sp_billing_attempts from public,anon,authenticated;
revoke all on function public.sp_billing_notification_claim(text),public.sp_billing_notification_finish(text,boolean),public.sp_billing_attempt(text,boolean),public.sp_billing_due(uuid),public.sp_billing_prune_notifications() from public,anon,authenticated;
grant execute on function public.sp_billing_notification_claim(text),public.sp_billing_notification_finish(text,boolean),public.sp_billing_attempt(text,boolean),public.sp_billing_due(uuid),public.sp_billing_prune_notifications() to service_role;
notify pgrst,'reload schema';
