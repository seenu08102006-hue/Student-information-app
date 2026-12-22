-- WebSub subscriptions and the inbound queue the websub Edge Function fills.
-- All service-only: the app never touches these.

create table if not exists public.sp_websub_subscriptions (
    source_id        text primary key references public.sp_sources (id) on delete cascade,
    hub_url          text not null check (hub_url ~ '^https://'),
    topic_url        text not null check (topic_url ~ '^https://'),
    secret           text not null check (char_length(secret) >= 32),
    requested_at     timestamptz not null default now(),
    verified_at      timestamptz,
    lease_expires_at timestamptz,
    active           boolean not null default false
);
alter table public.sp_websub_subscriptions enable row level security;
revoke all on public.sp_websub_subscriptions from public, anon, authenticated;

create table if not exists public.sp_inbound (
    id           bigserial primary key,
    source_id    text not null,
    received_at  timestamptz not null,
    body         text not null check (octet_length(body) <= 1048576),
    processed_at timestamptz,
    error        text
);
create index if not exists sp_inbound_pending on public.sp_inbound (id) where processed_at is null;
alter table public.sp_inbound enable row level security;
revoke all on public.sp_inbound from public, anon, authenticated;

-- The hub confirms a request we made for exactly this topic.
create or replace function public.sp_websub_verify(p_source text, p_topic text, p_mode text, p_lease_seconds integer)
returns boolean language plpgsql security definer set search_path = public, pg_temp as $$
begin
    update public.sp_websub_subscriptions set
        verified_at = now(),
        active = (p_mode = 'subscribe'),
        lease_expires_at = case when p_mode = 'subscribe' and p_lease_seconds > 0
                                then now() + make_interval(secs => p_lease_seconds) end
    where source_id = p_source and topic_url = p_topic;
    return found;
end $$;
revoke all on function public.sp_websub_verify(text, text, text, integer) from public, anon, authenticated;

create or replace function public.sp_websub_secret(p_source text)
returns text language sql stable security definer set search_path = public, pg_temp as $$
    select secret from public.sp_websub_subscriptions where source_id = p_source and active
$$;
revoke all on function public.sp_websub_secret(text) from public, anon, authenticated;

create or replace function public.sp_inbound_add(p_source text, p_body text, p_received_at timestamptz)
returns bigint language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_id bigint;
begin
    if not exists (select 1 from public.sp_websub_subscriptions where source_id = p_source and active) then
        raise exception 'No active subscription.' using errcode = 'P0002';
    end if;
    insert into public.sp_inbound (source_id, received_at, body) values (p_source, p_received_at, p_body)
    returning id into v_id;
    return v_id;
end $$;
revoke all on function public.sp_inbound_add(text, text, timestamptz) from public, anon, authenticated;

-- Edge Functions call these with the service role, explicitly.
grant execute on function public.sp_websub_verify(text, text, text, integer) to service_role;
grant execute on function public.sp_websub_secret(text) to service_role;
grant execute on function public.sp_inbound_add(text, text, timestamptz) to service_role;
