-- Server-planned notifications.
--
-- Planning decides who should hear about what (domains, categories, the Pro
-- category/verified preferences, frequency, quiet hours) and writes one
-- outbox row per student and item and kind (duplicates impossible).
-- Delivery: the app's background check collects due rows
-- (sp_my_notifications, works without Firebase); when Firebase is
-- configured, the collector worker pushes them first (sp_outbox_claim/done).
-- Whichever channel delivers first marks the row sent.

create table if not exists public.sp_devices (
    token        text primary key check (char_length(token) between 20 and 4096),
    user_id      uuid not null references auth.users (id) on delete cascade,
    platform     text not null default 'android' check (platform in ('android', 'ios', 'web')),
    created_at   timestamptz not null default now(),
    last_seen_at timestamptz not null default now()
);
create index if not exists sp_devices_user on public.sp_devices (user_id);
alter table public.sp_devices enable row level security;
revoke all on public.sp_devices from public, anon, authenticated;

create table if not exists public.sp_notify_settings (
    user_id     uuid primary key references auth.users (id) on delete cascade,
    frequency   text not null default 'immediate' check (frequency in ('immediate', 'daily', 'weekly', 'off')),
    quiet_start smallint check (quiet_start between 0 and 23),
    quiet_end   smallint check (quiet_end between 0 and 23),
    timezone    text not null default 'Asia/Kolkata',
    updated_at  timestamptz not null default now()
);
-- Where a student can take part: 'online' and/or 'offline' (empty = any),
-- and up to five places (cities/states) for in-person items (empty = anywhere).
alter table public.sp_notify_settings
    add column if not exists modes  text[] not null default '{}'::text[],
    add column if not exists places text[] not null default '{}'::text[];
alter table public.sp_notify_settings enable row level security;
revoke all on public.sp_notify_settings from public, anon, authenticated;

create table if not exists public.sp_notification_outbox (
    id         bigserial primary key,
    user_id    uuid not null references auth.users (id) on delete cascade,
    event_id   integer not null references public.events (id) on delete cascade,
    kind       text not null,
    due_at     timestamptz not null,
    created_at timestamptz not null default now(),
    claimed_at timestamptz,
    sent_at    timestamptz,
    channel    text check (channel in ('push', 'pull')),
    unique (user_id, event_id, kind)
);
create index if not exists sp_outbox_due on public.sp_notification_outbox (due_at) where sent_at is null;
-- Named, so later kinds can be added by re-running this file.
alter table public.sp_notification_outbox drop constraint if exists sp_notification_outbox_kind_check;
alter table public.sp_notification_outbox add constraint sp_notification_outbox_kind_check
    check (kind in ('new', 'deadline_extended', 'cancelled', 'postponed', 'reopened', 'category_available'));

-- "Notify me when available" on an empty category: one notification when its
-- first new items arrive, then the request ends by itself.
create table if not exists public.sp_category_watches (
    user_id    uuid not null references auth.users (id) on delete cascade,
    category   text not null,
    created_at timestamptz not null default now(),
    primary key (user_id, category)
);
alter table public.sp_category_watches enable row level security;
revoke all on public.sp_category_watches from public, anon, authenticated;
alter table public.sp_notification_outbox enable row level security;
revoke all on public.sp_notification_outbox from public, anon, authenticated;

-- ---------------------------------------------------------------- devices
create or replace function public.sp_register_device(p_token text, p_platform text default 'android')
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_me uuid := public.sp_uid();
begin
    -- A token belongs to whoever registered it last: after an account switch
    -- on the same phone, the previous account no longer receives pushes.
    insert into public.sp_devices (token, user_id, platform)
    values (p_token, v_me, coalesce(nullif(p_platform, ''), 'android'))
    on conflict (token) do update set user_id = excluded.user_id, last_seen_at = now();
    return jsonb_build_object('ok', true);
end $$;
revoke all on function public.sp_register_device(text, text) from public, anon;
grant execute on function public.sp_register_device(text, text) to authenticated;

create or replace function public.sp_unregister_device(p_token text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
    delete from public.sp_devices where token = p_token and user_id = public.sp_uid();
    return jsonb_build_object('ok', true);
end $$;
revoke all on function public.sp_unregister_device(text) from public, anon;
grant execute on function public.sp_unregister_device(text) to authenticated;

-- --------------------------------------------------------------- settings
create or replace function public.sp_notify_settings_get()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    v_me uuid := public.sp_uid();
    s public.sp_notify_settings;
begin
    select * into s from public.sp_notify_settings where user_id = v_me;
    return jsonb_build_object(
        'frequency', coalesce(s.frequency, 'immediate'),
        'quiet_start', s.quiet_start, 'quiet_end', s.quiet_end,
        'timezone', coalesce(s.timezone, 'Asia/Kolkata'),
        'modes', to_jsonb(coalesce(s.modes, '{}'::text[])),
        'places', to_jsonb(coalesce(s.places, '{}'::text[])));
end $$;
revoke all on function public.sp_notify_settings_get() from public, anon;
grant execute on function public.sp_notify_settings_get() to authenticated;

create or replace function public.sp_notify_settings_set(p jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_me    uuid := public.sp_uid();
    v_freq  text := coalesce(p ->> 'frequency', 'immediate');
    v_tz    text := coalesce(nullif(p ->> 'timezone', ''), 'Asia/Kolkata');
    v_start smallint := (p ->> 'quiet_start')::smallint;
    v_end   smallint := (p ->> 'quiet_end')::smallint;
    v_modes  text[];
    v_places text[];
begin
    if v_freq not in ('immediate', 'daily', 'weekly', 'off') then
        raise exception 'Unknown frequency.' using errcode = '22023';
    end if;
    -- Modes and places are optional: an app that does not send them keeps
    -- what was stored.
    select coalesce(modes, '{}'), coalesce(places, '{}') into v_modes, v_places
      from public.sp_notify_settings where user_id = v_me;
    if p ? 'modes' then
        if jsonb_typeof(p -> 'modes') <> 'array'
           or exists (select 1 from jsonb_array_elements_text(p -> 'modes') as t(m) where m not in ('online', 'offline')) then
            raise exception 'Modes must be online and/or offline.' using errcode = '22023';
        end if;
        select coalesce(array_agg(distinct m order by m), '{}') into v_modes
          from jsonb_array_elements_text(p -> 'modes') as t(m);
    end if;
    if p ? 'places' then
        if jsonb_typeof(p -> 'places') <> 'array' then
            raise exception 'Places must be a list.' using errcode = '22023';
        end if;
        select coalesce(array_agg(x.place order by x.first), '{}') into v_places
          from (select (array_agg(btrim(pl) order by ord))[1] as place, min(ord) as first
                from jsonb_array_elements_text(p -> 'places') with ordinality as t(pl, ord)
                where btrim(pl) <> ''
                group by lower(btrim(pl))) x;
        if cardinality(v_places) > 5 then
            raise exception 'At most five places.' using errcode = '22023';
        end if;
        if exists (select 1 from unnest(v_places) pl where pl !~ '^[[:alpha:]][[:alpha:] .''-]{1,59}$') then
            raise exception 'A place is a city, district or state name (letters only).' using errcode = '22023';
        end if;
    end if;
    if p ? 'timezone' then
        begin
            perform now() at time zone v_tz;
        exception when others then
            raise exception 'Unknown time zone.' using errcode = '22023';
        end;
    end if;
    if (v_start is null) <> (v_end is null) then
        raise exception 'Give both quiet-hours start and end, or neither.' using errcode = '22023';
    end if;
    insert into public.sp_notify_settings (user_id, frequency, quiet_start, quiet_end, timezone, modes, places)
    values (v_me, v_freq, v_start, v_end, v_tz, coalesce(v_modes, '{}'), coalesce(v_places, '{}'))
    on conflict (user_id) do update set frequency = excluded.frequency, quiet_start = excluded.quiet_start,
        quiet_end = excluded.quiet_end, timezone = excluded.timezone, modes = excluded.modes,
        places = excluded.places, updated_at = now();
    return public.sp_notify_settings_get();
end $$;
revoke all on function public.sp_notify_settings_set(jsonb) from public, anon;
grant execute on function public.sp_notify_settings_set(jsonb) to authenticated;

-- ---------------------------------------------------------- category watches
create or replace function public.sp_watch_category(p_category text, p_on boolean default true)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_me uuid := public.sp_uid();
begin
    if not exists (select 1 from public.sp_labels where kind = 'category' and key = p_category) then
        raise exception 'Unknown category.' using errcode = '22023';
    end if;
    if coalesce(p_on, true) then
        insert into public.sp_category_watches (user_id, category) values (v_me, p_category)
        on conflict do nothing;
    else
        delete from public.sp_category_watches where user_id = v_me and category = p_category;
    end if;
    return jsonb_build_object('category', p_category, 'watching', coalesce(p_on, true));
end $$;
revoke all on function public.sp_watch_category(text, boolean) from public, anon;
grant execute on function public.sp_watch_category(text, boolean) to authenticated;

create or replace function public.sp_my_category_watches()
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
    select coalesce(jsonb_agg(category order by category), '[]'::jsonb)
    from public.sp_category_watches where user_id = public.sp_uid()
$$;
revoke all on function public.sp_my_category_watches() from public, anon;
grant execute on function public.sp_my_category_watches() to authenticated;

-- ---------------------------------------------------------------- planning
-- When a notification for this student may go out: now, after quiet hours,
-- at the next 08:00 (daily digest) or next Monday 08:00 (weekly), in the
-- student's time zone. Null: notifications are off.
create or replace function public.sp_next_delivery(p_user uuid, p_now timestamptz default now())
returns timestamptz language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    s       public.sp_notify_settings;
    v_tz    text;
    v_local timestamp;
    v_hour  int;
    v_at    timestamp;
begin
    select * into s from public.sp_notify_settings where user_id = p_user;
    if not found or (s.frequency = 'immediate' and (s.quiet_start is null or s.quiet_start = s.quiet_end)) then
        return p_now;  -- the common case needs no time-zone arithmetic
    end if;
    if s.frequency = 'off' then
        return null;
    end if;
    v_tz := s.timezone;
    v_local := p_now at time zone v_tz;
    if found and s.frequency = 'daily' then
        v_at := date_trunc('day', v_local) + interval '8 hours';
        if v_at <= v_local then v_at := v_at + interval '1 day'; end if;
        return v_at at time zone v_tz;
    end if;
    if found and s.frequency = 'weekly' then
        v_at := date_trunc('week', v_local) + interval '8 hours';
        if v_at <= v_local then v_at := v_at + interval '7 days'; end if;
        return v_at at time zone v_tz;
    end if;
    if found and s.quiet_start is not null and s.quiet_start <> s.quiet_end then
        v_hour := extract(hour from v_local);
        if (s.quiet_start < s.quiet_end and v_hour >= s.quiet_start and v_hour < s.quiet_end)
           or (s.quiet_start > s.quiet_end and (v_hour >= s.quiet_start or v_hour < s.quiet_end)) then
            v_at := date_trunc('day', v_local) + make_interval(hours => s.quiet_end);
            if v_at <= v_local then v_at := v_at + interval '1 day'; end if;
            return v_at at time zone v_tz;
        end if;
    end if;
    return p_now;
end $$;
revoke all on function public.sp_next_delivery(uuid, timestamptz) from public, anon, authenticated;

-- Can this student take part, given how (online/offline) and where they
-- said they can? What an item does not state is never held against it:
-- unknown mode passes the mode check, an unknown place passes the place
-- check. Online items (and hybrid ones, for students open to online) need
-- no place. A hybrid item suits online and in-person students alike.
create or replace function public.sp_mode_place_ok(p_mode text, p_location text, p_modes text[], p_places text[])
returns boolean language sql immutable set search_path = public, pg_temp as $$
    with m as (
        select case
                   when p_mode in ('online', 'offline', 'hybrid') then p_mode
                   when coalesce(p_location, '') ~* '\m(online|remote|virtual)\M' then 'online'
                   else ''
               end as mode
    )
    select (coalesce(cardinality(p_modes), 0) = 0 or m.mode in ('', 'hybrid') or m.mode = any(p_modes))
       and (coalesce(cardinality(p_places), 0) = 0
            or m.mode = 'online'
            or (m.mode = 'hybrid' and (coalesce(cardinality(p_modes), 0) = 0 or 'online' = any(p_modes)))
            or btrim(coalesce(p_location, '')) = ''
            or exists (select 1 from unnest(p_places) pl where position(lower(pl) in lower(p_location)) > 0))
    from m
$$;

-- New items: students whose domains and (Pro) category/verified preferences
-- match, and who can take part (mode and place). At most 20 new-item rows
-- per student per call, so a burst never floods anyone. Service-only.
create or replace function public.sp_plan_new(p_ids integer[])
returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare
    planned integer;
begin
    with candidates as (
        select e.id, e.category, e.verified, e.mode, e.location, public.sp_event_domains(e.id) as doms
        from public.sp_recent_events() e
        where e.id = any(p_ids)
          and public.sp_event_status(e) not in ('registration_closed', 'completed', 'cancelled')
    ), matches as (
        select p.user_id, c.id as event_id,
               row_number() over (partition by p.user_id order by c.id desc) as n
        from public.sp_profiles p
        join candidates c on cardinality(p.domains) = 0 or c.doms && p.domains
        left join public.sp_notification_preferences np on np.user_id = p.user_id
        left join public.sp_notify_settings ns on ns.user_id = p.user_id
        where (np.user_id is null or cardinality(np.categories) = 0 or c.category = any(np.categories))
          and (np.user_id is null or not np.verified_only or c.verified)
          and public.sp_mode_place_ok(c.mode, c.location, ns.modes, ns.places)
    ), timed as (
        select m.user_id, m.event_id, public.sp_next_delivery(m.user_id) as due
        from matches m where m.n <= 20
    )
    insert into public.sp_notification_outbox (user_id, event_id, kind, due_at)
    select user_id, event_id, 'new', due from timed where due is not null
    on conflict (user_id, event_id, kind) do nothing;
    get diagnostics planned = row_count;
    return planned;
end $$;
revoke all on function public.sp_plan_new(integer[]) from public, anon, authenticated;

-- New items in categories students follow: one row per student, for the
-- newest open item of the category, and the watch ends. Unlike sp_plan_new
-- this also runs on a source's first fill: that is exactly what they wait
-- for. Students with notifications off keep their watch. Service-only.
create or replace function public.sp_plan_category_watches(p_ids integer[])
returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare
    planned integer;
begin
    with fresh as (
        select distinct on (e.category) e.category, e.id
        from public.sp_recent_events() e
        where e.id = any(p_ids)
          and public.sp_event_status(e) not in ('registration_closed', 'completed', 'cancelled')
        order by e.category, e.id desc
    ), due as (
        select w.user_id, w.category, f.id as event_id, public.sp_next_delivery(w.user_id) as due_at
        from public.sp_category_watches w join fresh f on f.category = w.category
    ), queued as (
        insert into public.sp_notification_outbox (user_id, event_id, kind, due_at)
        select user_id, event_id, 'category_available', due_at from due where due_at is not null
        on conflict (user_id, event_id, kind) do nothing
        returning 1
    ), ended as (
        delete from public.sp_category_watches w using due d
        where w.user_id = d.user_id and w.category = d.category and d.due_at is not null
        returning 1
    )
    select count(*) into planned from queued;
    return planned;
end $$;
revoke all on function public.sp_plan_category_watches(integer[]) from public, anon, authenticated;

-- Changes to an item students saved: deadline extended, cancelled,
-- postponed, reopened.
create or replace function public.sp_plan_saved_changes()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
    insert into public.sp_notification_outbox (user_id, event_id, kind, due_at)
    select s.user_id, ch.id, ch.kind, public.sp_next_delivery(s.user_id)
    from (
        select n.id,
               case
                   when n.lifecycle_override = 'cancelled' and o.lifecycle_override <> 'cancelled' then 'cancelled'
                   when n.lifecycle_override = 'postponed' and o.lifecycle_override <> 'postponed' then 'postponed'
                   when o.closed_at is not null and n.closed_at is null then 'reopened'
                   when n.deadline > o.deadline then 'deadline_extended'
               end as kind
        from new_rows n join old_rows o on o.id = n.id
    ) ch
    join public.sp_saved s on s.event_id = ch.id
    where ch.kind is not null and public.sp_next_delivery(s.user_id) is not null
    on conflict (user_id, event_id, kind) do nothing;
    return null;
end $$;
revoke all on function public.sp_plan_saved_changes() from public, anon, authenticated;

drop trigger if exists sp_events_plan_saved on public.events;
create trigger sp_events_plan_saved
    after update on public.events
    referencing old table as old_rows new table as new_rows
    for each statement execute function public.sp_plan_saved_changes();

-- ---------------------------------------------------------------- delivery
-- Pull: the app's background check collects what is due for this student.
create or replace function public.sp_my_notifications(p_limit integer default 20)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_me uuid := public.sp_uid();
    result jsonb;
begin
    with due as (
        update public.sp_notification_outbox o set sent_at = now(), channel = 'pull'
        where o.id in (
            select id from public.sp_notification_outbox
            where user_id = v_me and sent_at is null and due_at <= now()
            -- What the student asked for (a followed category, a change to a
            -- saved item) never waits behind a backlog of general matches.
            order by (kind = 'new'), due_at, id limit least(greatest(p_limit, 1), 50)
            for update skip locked)
        returning o.event_id, o.kind
    )
    select coalesce(jsonb_agg(jsonb_build_object(
               'event_id', d.event_id, 'kind', d.kind, 'title', e.title,
               'category', e.category, 'category_label', coalesce(l.label, e.category))
           order by (d.kind = 'new'), d.event_id desc), '[]'::jsonb)
      into result
      from due d join public.events e on e.id = d.event_id
      left join public.sp_labels l on l.kind = 'category' and l.key = e.category;
    return jsonb_build_object('items', result);
end $$;
revoke all on function public.sp_my_notifications(integer) from public, anon;
grant execute on function public.sp_my_notifications(integer) to authenticated;

-- Push: the worker claims due rows for students with a registered device.
-- The result columns changed (category_label added): drop first.
drop function if exists public.sp_outbox_claim(integer);
create or replace function public.sp_outbox_claim(p_limit integer default 100)
returns table (id bigint, user_id uuid, event_id integer, kind text, title text, tokens text[],
               category_label text)
language plpgsql security definer set search_path = public, pg_temp as $$
begin
    return query
    with picked as (
        update public.sp_notification_outbox o set claimed_at = now()
        where o.id in (
            select x.id from public.sp_notification_outbox x
            where x.sent_at is null and x.due_at <= now()
              and (x.claimed_at is null or x.claimed_at < now() - interval '10 minutes')
              and exists (select 1 from public.sp_devices d where d.user_id = x.user_id)
            order by (x.kind = 'new'), x.due_at, x.id limit least(greatest(p_limit, 1), 500)
            for update skip locked)
        returning o.id, o.user_id, o.event_id, o.kind
    )
    select p.id, p.user_id, p.event_id, p.kind, e.title::text,
           (select array_agg(d.token) from public.sp_devices d where d.user_id = p.user_id),
           coalesce(l.label, e.category)::text
    from picked p join public.events e on e.id = p.event_id
    left join public.sp_labels l on l.kind = 'category' and l.key = e.category;
end $$;
revoke all on function public.sp_outbox_claim(integer) from public, anon, authenticated;

create or replace function public.sp_outbox_done(p_sent bigint[], p_dead_tokens text[])
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
    update public.sp_notification_outbox set sent_at = now(), channel = 'push'
    where id = any(p_sent) and sent_at is null;
    delete from public.sp_devices where token = any(p_dead_tokens);
end $$;
revoke all on function public.sp_outbox_done(bigint[], text[]) from public, anon, authenticated;
