-- Source registry and per-category coverage.
--
-- Additive. Every source the collector knows (and every candidate that is not
-- connected yet, with the reason) is a row here. Health is derived from the
-- collector's own run log, so it is the same truth the collector writes.
-- The app may only call sp_category_status(); the table itself is private.

create table if not exists public.sp_sources (
    id                   text primary key check (id ~ '^[a-z0-9_.-]{2,64}$'),
    name                 text not null,
    website_url          text not null default '',
    source_type          text not null default 'rss'
        check (source_type in ('api', 'rss', 'atom', 'websub', 'webhook', 'sitemap', 'page', 'organizer')),
    categories           text[] not null default '{}',
    domains              text[] not null default '{}',
    endpoint_url         text not null default '',
    trusted_hosts        text[] not null default '{}',
    collection_tier      smallint not null default 3 check (collection_tier between 1 and 4),
    min_interval_seconds integer not null default 3600 check (min_interval_seconds >= 15),
    permission_status    text not null default 'permitted'
        check (permission_status in ('permitted', 'awaiting_credentials', 'awaiting_permission',
                                     'unsupported', 'unavailable')),
    permission_note      text not null default '',
    attribution          text not null default '',
    complete_listing     boolean not null default false,
    enabled              boolean not null default true,
    adapter_version      text not null default '1',
    last_attempt_at      timestamptz,
    last_success_at      timestamptz,
    last_item_at         timestamptz,
    consecutive_failures integer not null default 0,
    health               text not null default 'unknown'
        check (health in ('healthy', 'degraded', 'failing', 'unknown')),
    items_seen_last      integer not null default 0,
    created_at           timestamptz not null default now(),
    updated_at           timestamptz not null default now(),
    check (website_url = '' or website_url ~ '^https://'),
    check (endpoint_url = '' or endpoint_url ~ '^https://')
);

alter table public.sp_sources add column if not exists complete_listing boolean not null default false;
alter table public.sp_sources enable row level security;
revoke all on public.sp_sources from public, anon, authenticated;

-- Recompute health from collector_runs (written by every collection run).
-- Healthy: last run succeeded. Degraded: 1-2 failures since the last success.
-- Failing: 3 or more. Unknown: never ran.
create or replace function public.sp_sources_refresh_health()
returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare
    changed integer;
begin
    with runs as (
        select r.source,
               max(r.finished_at) as last_attempt,
               max(r.finished_at) filter (where r.error is null) as last_success
        from public.collector_runs r
        group by r.source
    ), fails as (
        select r.source, count(*) as n
        from public.collector_runs r
        join runs on runs.source = r.source
        where r.error is not null
          and r.finished_at > coalesce(runs.last_success, '-infinity'::timestamptz)
        group by r.source
    ), latest as (
        select distinct on (r.source) r.source, r.found
        from public.collector_runs r
        order by r.source, r.finished_at desc
    ), items as (
        select e.source, max(coalesce(e.published_at, e.first_seen_at)) as newest
        from public.events e group by e.source
    )
    update public.sp_sources s set
        last_attempt_at      = runs.last_attempt,
        last_success_at      = runs.last_success,
        consecutive_failures = coalesce(fails.n, 0),
        items_seen_last      = coalesce(latest.found, 0),
        last_item_at         = items.newest,
        health = case
            when runs.last_attempt is null then 'unknown'
            when coalesce(fails.n, 0) = 0 then 'healthy'
            when fails.n < 3 then 'degraded'
            else 'failing' end,
        updated_at = now()
    from runs
    left join fails on fails.source = runs.source
    left join latest on latest.source = runs.source
    left join items on items.source = runs.source
    where s.id = runs.source;
    get diagnostics changed = row_count;
    return changed;
end $$;

revoke all on function public.sp_sources_refresh_health() from public, anon, authenticated;

-- Per category: how many authorized sources are connected, their health, and
-- how many items a student can currently see. Drives the app's empty states,
-- so "no source connected" is never hard-coded in the APK.
create or replace function public.sp_category_status()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    result jsonb;
begin
    perform public.sp_uid();
    with cats as (
        select key, label, position from public.sp_labels where kind = 'category'
    ), live as (
        select s.* from public.sp_sources s
        where s.enabled and s.permission_status = 'permitted'
    ), visible as (
        -- Same rule as the feed itself.
        select e.category, count(*) as n
        from public.sp_recent_events() e
        group by e.category
    )
    select coalesce(jsonb_agg(jsonb_build_object(
               'category', c.key,
               'label', c.label,
               'sources', (select count(*) from live where c.key = any(live.categories)),
               'healthy', (select count(*) from live where c.key = any(live.categories) and live.health = 'healthy'),
               'failing', (select count(*) from live where c.key = any(live.categories) and live.health = 'failing'),
               'pending', (select count(*) from public.sp_sources p
                           where c.key = any(p.categories) and p.permission_status <> 'permitted'),
               'last_success_at', public.sp_iso((select max(live.last_success_at) from live
                                                 where c.key = any(live.categories))),
               'items', coalesce((select n from visible where visible.category = c.key), 0)
           ) order by c.position), '[]'::jsonb)
      into result
      from cats c;
    return result;
end $$;

revoke all on function public.sp_category_status() from public, anon;
grant execute on function public.sp_category_status() to authenticated;
