-- StudentPulse on Supabase: the app-facing schema.
--
-- Applied by `python -m app.cli supabase-setup` (and again by every
-- `collect-once` run), after the backend's Alembic migrations. Safe to run
-- any number of times.
--
-- Security model
--   * The app holds only the public "anon" key and a student's own login.
--   * No table is readable or writable through the API: row level security
--     is on everywhere with no policies, and table grants are revoked.
--   * Everything the app does goes through the sp_* functions below. They
--     run as the owner but only ever act on auth.uid(), the signed-in
--     student, so one student can never see or change another's data.
--   * Supabase Auth stores passwords (bcrypt). Nobody, the owner included,
--     can read them.



-- ---------------------------------------------------------------------------
-- App tables (the collector's tables come from Alembic)
-- ---------------------------------------------------------------------------

create table if not exists public.sp_profiles (
    user_id         uuid primary key references auth.users (id) on delete cascade,
    name            text not null default '',
    institution     text not null default '',
    graduation_year integer,
    domains         text[] not null default '{}',
    categories      text[] not null default '{}',
    role            text not null default 'student',
    premium_until   timestamptz,
    created_at      timestamptz not null default now()
);

-- Profile details from the app's profile setup. All optional; added later,
-- so they are columns of their own rather than part of the create above.
alter table public.sp_profiles add column if not exists degree        text   not null default '';
alter table public.sp_profiles add column if not exists department    text   not null default '';
alter table public.sp_profiles add column if not exists academic_year text   not null default '';
alter table public.sp_profiles add column if not exists skills        text[] not null default '{}';

create table if not exists public.sp_saved (
    user_id     uuid not null references auth.users (id) on delete cascade,
    event_id    integer not null references public.events (id) on delete cascade,
    created_at  timestamptz not null default now(),
    primary key (user_id, event_id)
);

create table if not exists public.sp_seen (
    user_id     uuid not null references auth.users (id) on delete cascade,
    event_id    integer not null references public.events (id) on delete cascade,
    seen_at     timestamptz not null default now(),
    primary key (user_id, event_id)
);

-- Display names for domains, categories and sources, written by
-- supabase-setup from the backend's own taxonomy so the two never drift.
create table if not exists public.sp_labels (
    kind      text not null,          -- 'domain' | 'category' | 'source'
    key       text not null,
    label     text not null,
    position  integer not null default 0,
    primary key (kind, key)
);

create table if not exists public.sp_settings (
    key    text primary key,
    value  jsonb not null
);

insert into public.sp_settings (key, value) values
    ('feed_max_age_days', '120'::jsonb)
on conflict (key) do nothing;

create index if not exists sp_saved_user_created on public.sp_saved (user_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Helpers (not callable from the app)
-- ---------------------------------------------------------------------------

create or replace function public.sp_setting_int(p_key text, p_default integer)
returns integer language sql stable set search_path = public, pg_temp as $$
    select coalesce((select (value #>> '{}')::integer from public.sp_settings where key = p_key), p_default)
$$;

-- The backend's ISO format: 2026-12-10T12:00:00+00:00
create or replace function public.sp_iso(ts timestamptz)
returns text language sql immutable set search_path = public, pg_temp as $$
    select case when ts is null then null
           else to_char(ts at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00' end
$$;

create or replace function public.sp_uid()
returns uuid language plpgsql stable set search_path = public, pg_temp as $$
declare
    v uuid := auth.uid();
begin
    if v is null then
        raise exception 'Please sign in again.' using errcode = '42501';
    end if;
    return v;
end
$$;

create or replace function public.sp_event_domains(p_event_id integer)
returns text[] language sql stable set search_path = public, pg_temp as $$
    select coalesce(array_agg(domain order by rank), '{}')
    from public.event_domains where event_id = p_event_id
$$;

-- Compatibility hook; subscription migration extends this calculation.
create or replace function public.sp_effective_premium_until(p public.sp_profiles)
returns timestamptz language sql stable set search_path = public, pg_temp as $$
    select p.premium_until
$$;

create or replace function public.sp_is_premium(p public.sp_profiles)
returns boolean language sql stable set search_path = public, pg_temp as $$
    select coalesce(public.sp_effective_premium_until(p) > now(), false)
$$;

-- Same rules as processing/classifier.py: is_match and relevance_score.
create or replace function public.sp_is_match(
    ev_domains text[], ev_category text, u_domains text[], u_categories text[])
returns boolean language sql immutable set search_path = public, pg_temp as $$
    select (ev_domains && u_domains) or (ev_category = any (u_categories))
$$;

create or replace function public.sp_score(
    ev_domains text[], ev_category text, u_domains text[], u_categories text[],
    published timestamptz)
returns numeric language plpgsql stable set search_path = public, pg_temp as $$
declare
    score    double precision := 0;
    overlap  integer;
    age_days double precision;
begin
    select count(*) into overlap
    from (select unnest(ev_domains) intersect select unnest(u_domains)) s;
    if overlap > 0 then
        score := score + 10 + 3 * (overlap - 1);
        if cardinality(ev_domains) > 0 and ev_domains[1] = any (u_domains) then
            score := score + 4;
        end if;
    elsif 'general' = any (ev_domains) then
        score := score + 2;
    end if;

    if ev_category = any (u_categories) then
        score := score + 6;
    elsif cardinality(u_categories) > 0 then
        score := score - 1;
    end if;

    if published is not null then
        age_days := extract(epoch from (now() - published)) / 86400.0;
        score := score + greatest(0, 8 - (age_days / 14.0) * 8);
    end if;
    return round(score::numeric, 3);
end
$$;

-- Where an item is in its life, worked out from stored facts. Papers and
-- news are simply "published". An override set by an administrator or a
-- verified organizer (postponed, cancelled, under review) wins.
create or replace function public.sp_event_status(e public.events)
returns text language sql stable set search_path = public, pg_temp as $$
    select case
        when e.lifecycle_override in ('postponed', 'cancelled', 'under_review') then e.lifecycle_override
        when e.category in ('news', 'research') then 'published'
        when e.closed_at is not null then 'registration_closed'
        when e.starts_at is not null and e.starts_at <= now()
             and (e.deadline is null or e.deadline <= now())
            then case when e.starts_at > now() - interval '1 day' then 'ongoing' else 'completed' end
        when e.deadline is not null and e.deadline <= now() then 'registration_closed'
        when e.deadline is not null and e.deadline <= now() + interval '3 days' then 'closing_soon'
        when e.deadline is not null then 'registration_open'
        when e.starts_at is not null and e.starts_at > now() then 'upcoming'
        else 'open'
    end
$$;

create or replace function public.sp_event_json(
    e public.events, p_bookmarked boolean, p_score numeric)
returns jsonb language sql stable set search_path = public, pg_temp as $$
    with d as (select public.sp_event_domains(e.id) as domains)
    select jsonb_build_object(
        'id', e.id,
        'title', e.title,
        'summary', coalesce(e.summary, ''),
        'short_summary', coalesce(e.short_summary, ''),
        'url', e.url,
        'application_url', coalesce(e.application_url, ''),
        'source', e.source,
        'source_label', coalesce(
            (select label from public.sp_labels where kind = 'source' and key = e.source),
            initcap(replace(e.source, '_', ' '))),
        'category', e.category,
        'category_label', coalesce(
            (select label from public.sp_labels where kind = 'category' and key = e.category),
            initcap(e.category)),
        'domains', to_jsonb(d.domains),
        'domain_labels', (
            select coalesce(jsonb_agg(coalesce(l.label, x.dom) order by x.ord), '[]'::jsonb)
            from unnest(d.domains) with ordinality as x(dom, ord)
            left join public.sp_labels l on l.kind = 'domain' and l.key = x.dom),
        'organizer', coalesce(e.organizer, ''),
        'location', coalesce(e.location, ''),
        'mode', coalesce(e.mode, ''),
        'prize', regexp_replace(coalesce(e.prize, ''), '^\$\s+', '$'),
        'eligibility', coalesce(e.eligibility, ''),
        'verified', coalesce(e.verified, false),
        'verification_note', coalesce(e.verification_note, ''),
        'deadline', public.sp_iso(e.deadline),
        'starts_at', public.sp_iso(e.starts_at),
        'published_at', public.sp_iso(e.published_at),
        'first_seen_at', coalesce(public.sp_iso(e.first_seen_at), ''),
        'updated_at', public.sp_iso(e.updated_at),
        'last_verified_at', public.sp_iso(e.last_verified_at),
        'closed_at', public.sp_iso(e.closed_at),
        'status', public.sp_event_status(e),
        'details', coalesce(e.details::jsonb, '{}'::jsonb),
        -- The same item as other sources list it (HTTPS links only).
        'also_listed', coalesce((
            select jsonb_agg(jsonb_build_object(
                       'source', a ->> 'source',
                       'source_label', coalesce(l.label, a ->> 'source'),
                       'url', a ->> 'url'))
            from jsonb_array_elements(
                     case when jsonb_typeof(e.alternates::jsonb) = 'array' then e.alternates::jsonb
                          else '[]'::jsonb end) a
            left join public.sp_labels l on l.kind = 'source' and l.key = a ->> 'source'
            where left(a ->> 'url', 8) = 'https://'), '[]'::jsonb),
        'bookmarked', coalesce(p_bookmarked, false),
        'score', p_score
    )
    from d
$$;

create or replace function public.sp_user_json(p public.sp_profiles)
returns jsonb language sql stable set search_path = public, pg_temp as $$
    select jsonb_build_object(
        'id', p.user_id,
        'email', (select email from auth.users where id = p.user_id),
        'name', p.name,
        'institution', p.institution,
        'graduation_year', p.graduation_year,
        'domains', to_jsonb(p.domains),
        'categories', to_jsonb(p.categories),
        'degree', p.degree,
        'department', p.department,
        'academic_year', p.academic_year,
        'skills', to_jsonb(p.skills),
        'created_at', public.sp_iso(p.created_at),
        'role', p.role,
        'is_premium', public.sp_is_premium(p),
        'premium_until', public.sp_iso(public.sp_effective_premium_until(p)),
        'domain_limit', null
    )
$$;

-- Keep only known keys, in order, without duplicates.
create or replace function public.sp_clean_keys(p_kind text, p_keys text[])
returns text[] language sql stable set search_path = public, pg_temp as $$
    select coalesce(array_agg(k order by first_pos), '{}')
    from (
        select k, min(pos) as first_pos
        from unnest(coalesce(p_keys, '{}')) with ordinality as x(k, pos)
        where exists (select 1 from public.sp_labels l where l.kind = p_kind and l.key = x.k)
        group by k
    ) s
$$;

-- Skills as the student typed them: trimmed, blanks and repeats (in any
-- case) dropped, first spelling kept, at most 20 of at most 40 characters.
-- Anything that is not a JSON list means none.
create or replace function public.sp_clean_skills(p jsonb)
returns text[] language sql immutable set search_path = public, pg_temp as $$
    select coalesce(array_agg(s order by pos), '{}')
    from (
        select s, pos
        from (
            select distinct on (lower(s)) s, pos
            from (
                select left(trim(x.v), 40) as s, x.pos
                from jsonb_array_elements_text(
                         case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end
                     ) with ordinality as x(v, pos)
            ) typed
            where s <> ''
            order by lower(s), pos
        ) unique_skills
        order by pos
        limit 20
    ) kept
$$;

create or replace function public.sp_text_array(p jsonb)
returns text[] language sql immutable set search_path = public, pg_temp as $$
    select case when p is null or jsonb_typeof(p) <> 'array' then null
           else array(select jsonb_array_elements_text(p) limit 256) end
$$;

create or replace function public.sp_profile_for_me()
returns public.sp_profiles language plpgsql security definer
set search_path = public, pg_temp as $$
declare
    me  uuid := public.sp_uid();
    row public.sp_profiles;
begin
    select * into row from public.sp_profiles where user_id = me;
    if not found then
        -- An account made before the trigger existed, or one whose sign-up
        -- metadata was empty: give it an empty profile instead of failing.
        insert into public.sp_profiles (user_id) values (me)
        on conflict (user_id) do nothing;
        select * into row from public.sp_profiles where user_id = me;
    end if;
    return row;
end
$$;

-- Recent, active events: the candidate pool for feed and search.
create or replace function public.sp_recent_events()
returns setof public.events language sql stable set search_path = public, pg_temp as $$
    select e.* from public.events e
    where e.active
      and e.closed_at is null
      and e.lifecycle_override <> 'cancelled'
      and (coalesce(e.published_at, e.first_seen_at)
               >= now() - make_interval(days => public.sp_setting_int('feed_max_age_days', 120))
           or e.deadline >= now()
           -- Still listed at its source (an open job posting from months ago).
           or (e.category not in ('news', 'research')
               and e.last_verified_at >= now() - interval '2 days'))
$$;

-- ---------------------------------------------------------------------------
-- New account -> profile, from the sign-up form's metadata
-- ---------------------------------------------------------------------------

create or replace function public.sp_on_new_user()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
    meta    jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
    domains text[] := public.sp_clean_keys('domain', public.sp_text_array(meta -> 'domains'));
    year    integer;
begin
    begin
        year := nullif(meta ->> 'graduation_year', '')::integer;
        if year < 1950 or year > 2100 then year := null; end if;
    exception when others then
        year := null;
    end;
    insert into public.sp_profiles (user_id, name, institution, graduation_year, domains, categories,
                                    degree, department, academic_year, skills)
    values (
        new.id,
        left(coalesce(meta ->> 'name', ''), 120),
        left(coalesce(meta ->> 'institution', ''), 200),
        year,
        domains,
        public.sp_clean_keys('category', public.sp_text_array(meta -> 'categories')),
        left(trim(coalesce(meta ->> 'degree', '')), 80),
        left(trim(coalesce(meta ->> 'department', '')), 120),
        left(trim(coalesce(meta ->> 'academic_year', '')), 40),
        public.sp_clean_skills(meta -> 'skills')
    )
    on conflict (user_id) do nothing;
    return new;
end
$$;

drop trigger if exists sp_on_auth_user_created on auth.users;
create trigger sp_on_auth_user_created
    after insert on auth.users
    for each row execute function public.sp_on_new_user();

-- ---------------------------------------------------------------------------
-- API: what the app calls (POST /rest/v1/rpc/<name>)
-- ---------------------------------------------------------------------------

create or replace function public.sp_taxonomy()
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
    select jsonb_build_object(
        'free_domain_limit', null,
        'domains', coalesce((select jsonb_agg(jsonb_build_object('key', key, 'label', label) order by position)
                             from public.sp_labels where kind = 'domain'), '[]'::jsonb),
        'categories', coalesce((select jsonb_agg(jsonb_build_object('key', key, 'label', label) order by position)
                                from public.sp_labels where kind = 'category'), '[]'::jsonb)
    )
$$;

create or replace function public.sp_me()
returns jsonb language sql security definer set search_path = public, pg_temp as $$
    select public.sp_user_json(public.sp_profile_for_me())
$$;

create or replace function public.sp_update_profile(p jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    row     public.sp_profiles := public.sp_profile_for_me();
    domains text[];
begin
    if p ? 'name' and p ->> 'name' is not null then
        row.name := left(trim(p ->> 'name'), 120);
    end if;
    if p ? 'institution' and p ->> 'institution' is not null then
        row.institution := left(trim(p ->> 'institution'), 200);
    end if;
    if p ? 'graduation_year' and p ->> 'graduation_year' is not null then
        row.graduation_year := (p ->> 'graduation_year')::integer;
        if row.graduation_year < 1950 or row.graduation_year > 2100 then
            raise exception 'Enter a graduation year between 1950 and 2100.' using errcode = '22023';
        end if;
    end if;
    if p ? 'domains' and jsonb_typeof(p -> 'domains') = 'array' then
        domains := public.sp_clean_keys('domain', public.sp_text_array(p -> 'domains'));
        if jsonb_array_length(p -> 'domains') > 256 then
            raise exception 'Too many domain values.' using errcode = '22023';
        end if;
        row.domains := domains;
    end if;
    if p ? 'categories' and jsonb_typeof(p -> 'categories') = 'array' then
        row.categories := public.sp_clean_keys('category', public.sp_text_array(p -> 'categories'));
    end if;
    if p ? 'degree' and p ->> 'degree' is not null then
        row.degree := left(trim(p ->> 'degree'), 80);
    end if;
    if p ? 'department' and p ->> 'department' is not null then
        row.department := left(trim(p ->> 'department'), 120);
    end if;
    if p ? 'academic_year' and p ->> 'academic_year' is not null then
        row.academic_year := left(trim(p ->> 'academic_year'), 40);
    end if;
    if p ? 'skills' and jsonb_typeof(p -> 'skills') = 'array' then
        row.skills := public.sp_clean_skills(p -> 'skills');
    end if;

    update public.sp_profiles
       set name = row.name, institution = row.institution,
           graduation_year = row.graduation_year,
           domains = row.domains, categories = row.categories,
           degree = row.degree, department = row.department,
           academic_year = row.academic_year, skills = row.skills
     where user_id = row.user_id;
    return public.sp_user_json(row);
end
$$;

create or replace function public.sp_feed(
    p_category text default null, p_page integer default 1, p_page_size integer default 20)
returns jsonb language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
    me        public.sp_profiles := public.sp_profile_for_me();
    page      integer := greatest(coalesce(p_page, 1), 1);
    size      integer := least(greatest(coalesce(p_page_size, 20), 1), 50);
    has_prefs boolean := cardinality(me.domains) > 0 or cardinality(me.categories) > 0;
    result    jsonb;
begin
    with candidates as (
        select e, public.sp_event_domains(e.id) as doms
        from public.sp_recent_events() e
        where p_category is null or p_category = '' or e.category = p_category
        order by coalesce(e.published_at, e.first_seen_at) desc
        limit 600
    ),
    scored as (
        select (c.e).id as id, c.e, coalesce((c.e).published_at, (c.e).first_seen_at) as sort_time,
               public.sp_score(c.doms, (c.e).category, me.domains, me.categories,
                               coalesce((c.e).published_at, (c.e).first_seen_at)) as score,
               public.sp_is_match(c.doms, (c.e).category, me.domains, me.categories) as is_match
        from candidates c
    ),
    pool as (
        -- Only matching items, unless nothing matches: a student with very
        -- narrow interests still sees a feed instead of a blank page.
        select * from scored
        where not has_prefs
           or is_match
           or not exists (select 1 from scored where is_match)
    ),
    ranked as (
        select p.*, row_number() over (order by p.score desc, p.sort_time desc, p.id desc) as rn,
               count(*) over () as total
        from pool p
    )
    select jsonb_build_object(
        'items', coalesce(jsonb_agg(
            public.sp_event_json(r.e,
                exists (select 1 from public.sp_saved s where s.user_id = me.user_id and s.event_id = r.id),
                r.score)
            order by r.rn) filter (where r.rn > (page - 1) * size and r.rn <= page * size), '[]'::jsonb),
        'page', page,
        'page_size', size,
        'total', coalesce(max(r.total), 0),
        'has_more', coalesce(max(r.total), 0) > page * size
    ) into result
    from ranked r;
    return result;
end
$$;

create or replace function public.sp_events(
    p_q text default null, p_category text default null, p_domain text default null,
    p_page integer default 1, p_page_size integer default 20)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    me     uuid := public.sp_uid();
    page   integer := greatest(coalesce(p_page, 1), 1);
    size   integer := least(greatest(coalesce(p_page_size, 20), 1), 50);
    q      text := nullif(trim(left(coalesce(p_q, ''), 120)), '');
    pat    text;
    result jsonb;
begin
    if q is not null then
        -- Escape LIKE wildcards: a search is text, not a pattern.
        pat := '%' || replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
    end if;
    with matching as (
        select e, coalesce(e.published_at, e.first_seen_at) as sort_time
        from public.sp_recent_events() e
        where (p_category is null or p_category = '' or e.category = p_category)
          and (p_domain is null or p_domain = '' or exists (
                select 1 from public.event_domains d where d.event_id = e.id and d.domain = p_domain))
          and (pat is null or e.title ilike pat or e.summary ilike pat or e.organizer ilike pat)
    ),
    numbered as (
        select m.*, row_number() over (order by m.sort_time desc, (m.e).id desc) as rn,
               count(*) over () as total
        from matching m
    )
    select jsonb_build_object(
        'items', coalesce(jsonb_agg(
            public.sp_event_json(n.e,
                exists (select 1 from public.sp_saved s where s.user_id = me and s.event_id = (n.e).id),
                null)
            order by n.rn) filter (where n.rn > (page - 1) * size and n.rn <= page * size), '[]'::jsonb),
        'page', page,
        'page_size', size,
        'total', coalesce(max(n.total), 0),
        'has_more', coalesce(max(n.total), 0) > page * size
    ) into result
    from numbered n;
    return result;
end
$$;

-- New RPC name intentionally preserves the installed APK contract. Date bounds are publication/detection time, [from, to).
create or replace function public.sp_events_filtered(
    p_q text default null, p_category text default null, p_domain text default null,
    p_page integer default 1, p_page_size integer default 20,
    p_mode text default null, p_from timestamptz default null, p_to timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    me     uuid := public.sp_uid();
    page   integer := greatest(coalesce(p_page, 1), 1);
    size   integer := least(greatest(coalesce(p_page_size, 20), 1), 50);
    q      text := nullif(trim(left(coalesce(p_q, ''), 120)), '');
    pat    text;
    result jsonb;
begin
    if q is not null then
        -- Escape LIKE wildcards: a search is text, not a pattern.
        pat := '%' || replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
    end if;
    with matching as (
        select e, coalesce(e.published_at, e.first_seen_at) as sort_time
        from public.sp_recent_events() e
        where (p_category is null or p_category = '' or e.category = p_category)
          and (p_domain is null or p_domain = '' or exists (
                select 1 from public.event_domains d where d.event_id = e.id and d.domain = p_domain))
          and (p_mode is null or p_mode = '' or lower(trim(e.mode)) = p_mode)
          and (p_from is null or coalesce(e.published_at, e.first_seen_at) >= p_from)
          and (p_to is null or coalesce(e.published_at, e.first_seen_at) < p_to)
          and (pat is null or e.title ilike pat or e.summary ilike pat or e.organizer ilike pat)
    ),
    numbered as (
        select m.*, row_number() over (order by m.sort_time desc, (m.e).id desc) as rn,
               count(*) over () as total
        from matching m
    )
    select jsonb_build_object(
        'items', coalesce(jsonb_agg(
            public.sp_event_json(n.e,
                exists (select 1 from public.sp_saved s where s.user_id = me and s.event_id = (n.e).id),
                null)
            order by n.rn) filter (where n.rn > (page - 1) * size and n.rn <= page * size), '[]'::jsonb),
        'page', page,
        'page_size', size,
        'total', coalesce(max(n.total), 0),
        'has_more', coalesce(max(n.total), 0) > page * size
    ) into result
    from numbered n;
    return result;
end
$$;

create or replace function public.sp_calendar(
    p_days integer default 60, p_page integer default 1, p_page_size integer default 50)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    me     uuid := public.sp_uid();
    days   integer := least(greatest(coalesce(p_days, 60), 1), 365);
    page   integer := greatest(coalesce(p_page, 1), 1);
    size   integer := least(greatest(coalesce(p_page_size, 50), 1), 100);
    result jsonb;
begin
    with soon as (
        select e, coalesce(e.deadline, e.starts_at) as soonest
        from public.events e
        where e.active
          and coalesce(e.deadline, e.starts_at) >= now()
          and coalesce(e.deadline, e.starts_at) <= now() + make_interval(days => days)
    ),
    numbered as (
        select s.*, row_number() over (order by s.soonest, (s.e).id) as rn, count(*) over () as total
        from soon s
    )
    select jsonb_build_object(
        'items', coalesce(jsonb_agg(
            public.sp_event_json(n.e,
                exists (select 1 from public.sp_saved v where v.user_id = me and v.event_id = (n.e).id),
                null)
            order by n.rn) filter (where n.rn > (page - 1) * size and n.rn <= page * size), '[]'::jsonb),
        'page', page,
        'page_size', size,
        'total', coalesce(max(n.total), 0),
        'has_more', coalesce(max(n.total), 0) > page * size
    ) into result
    from numbered n;
    return result;
end
$$;

create or replace function public.sp_event(p_id integer)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    me uuid := public.sp_uid();
    e  public.events;
begin
    select * into e from public.events where id = p_id;
    if not found then
        raise exception 'Event not found.' using errcode = 'P0001';
    end if;
    return public.sp_event_json(e,
        exists (select 1 from public.sp_saved s where s.user_id = me and s.event_id = p_id), null);
end
$$;

create or replace function public.sp_save(p_id integer)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    me uuid := public.sp_uid();
begin
    if not exists (select 1 from public.events where id = p_id) then
        raise exception 'Event not found.' using errcode = 'P0001';
    end if;
    insert into public.sp_saved (user_id, event_id) values (me, p_id)
    on conflict do nothing;
    return jsonb_build_object('message', 'Saved.');
end
$$;

create or replace function public.sp_unsave(p_id integer)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
    delete from public.sp_saved where user_id = public.sp_uid() and event_id = p_id;
    return jsonb_build_object('message', 'Removed.');
end
$$;

create or replace function public.sp_saved_list(p_page integer default 1, p_page_size integer default 20)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    me     uuid := public.sp_uid();
    page   integer := greatest(coalesce(p_page, 1), 1);
    size   integer := least(greatest(coalesce(p_page_size, 20), 1), 50);
    result jsonb;
begin
    with numbered as (
        select e, row_number() over (order by s.created_at desc, s.event_id desc) as rn,
               count(*) over () as total
        from public.sp_saved s join public.events e on e.id = s.event_id
        where s.user_id = me
    )
    select jsonb_build_object(
        'items', coalesce(jsonb_agg(public.sp_event_json(n.e, true, null) order by n.rn)
                          filter (where n.rn > (page - 1) * size and n.rn <= page * size), '[]'::jsonb),
        'page', page,
        'page_size', size,
        'total', coalesce(max(n.total), 0),
        'has_more', coalesce(max(n.total), 0) > page * size
    ) into result
    from numbered n;
    return result;
end
$$;

create or replace function public.sp_saved_filtered(p_page integer default 1, p_page_size integer default 20, p_category text default null)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    me     uuid := public.sp_uid();
    page   integer := greatest(coalesce(p_page, 1), 1);
    size   integer := least(greatest(coalesce(p_page_size, 20), 1), 50);
    result jsonb;
begin
    with numbered as (
        select e, row_number() over (order by s.created_at desc, s.event_id desc) as rn,
               count(*) over () as total
        from public.sp_saved s join public.events e on e.id = s.event_id
        where s.user_id = me and (p_category is null or p_category = e.category)
    )
    select jsonb_build_object(
        'items', coalesce(jsonb_agg(public.sp_event_json(n.e, true, null) order by n.rn)
                          filter (where n.rn > (page - 1) * size and n.rn <= page * size), '[]'::jsonb),
        'page', page,
        'page_size', size,
        'total', coalesce(max(n.total), 0),
        'has_more', coalesce(max(n.total), 0) > page * size
    ) into result
    from numbered n;
    return result;
end
$$;

create or replace function public.sp_mark_seen(p_id integer)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
    insert into public.sp_seen (user_id, event_id)
    select public.sp_uid(), p_id
    where exists (select 1 from public.events where id = p_id)
    on conflict do nothing;
    return jsonb_build_object('message', 'Marked as read.');
end
$$;

-- The phone's background check: new matching items since `p_after_id`.
-- Ids only increase, so nothing is missed or announced twice.
-- Subscription migration overrides this default while preserving standard alerts.
create or replace function public.sp_notification_match(p_user uuid,p_category text,p_verified boolean)
returns boolean language sql stable set search_path=public,pg_temp as $$ select true $$;

create or replace function public.sp_new_for_me(p_after_id integer default null, p_limit integer default 5)
returns jsonb language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
    me     public.sp_profiles := public.sp_profile_for_me();
    lim    integer := least(greatest(coalesce(p_limit, 5), 1), 20);
    latest integer := coalesce((select max(id) from public.events), 0);
    result jsonb;
begin
    -- First check on a new install starts from now: the whole database is
    -- not "new" to a student who just signed up.
    if p_after_id is null then
        return jsonb_build_object('cursor', latest, 'count', 0, 'items', '[]'::jsonb, 'reminder', null);
    end if;
    with recent as (
        select e, public.sp_event_domains(e.id) as doms
        from public.events e
        where e.active and e.id > greatest(p_after_id, 0) and e.id <= latest
        order by e.id desc
        limit 500
    ),
    matches as (
        select r.e, public.sp_score(r.doms, (r.e).category, me.domains, me.categories,
                                    coalesce((r.e).published_at, (r.e).first_seen_at)) as score
        from recent r
        where public.sp_is_match(r.doms, (r.e).category, me.domains, me.categories)
          and public.sp_notification_match(me.user_id,(r.e).category,(r.e).verified)
    ),
    numbered as (
        select m.*, row_number() over (order by m.score desc, (m.e).id desc) as rn, count(*) over () as total
        from matches m
    )
    select jsonb_build_object(
        'cursor', latest,
        'count', coalesce(max(n.total), 0),
        'items', coalesce(jsonb_agg(public.sp_event_json(n.e, false, n.score) order by n.rn)
                          filter (where n.rn <= lim), '[]'::jsonb),
        'reminder', null
    ) into result
    from numbered n;
    return result;
end
$$;

-- Delete the signed-in account and everything attached to it (profile,
-- saved and read items cascade from auth.users).
create or replace function public.sp_delete_me()
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
    delete from auth.users where id = public.sp_uid();
    return jsonb_build_object('message', 'Account deleted.');
end
$$;

-- ---------------------------------------------------------------------------
-- Lock everything down, then open exactly the API functions.
-- Runs last, so tables added later by Alembic are locked too.
-- ---------------------------------------------------------------------------

do $$
declare
    t record;
    f record;
begin
    for t in select tablename from pg_tables where schemaname = 'public' loop
        execute format('alter table public.%I enable row level security', t.tablename);
        execute format('revoke all on table public.%I from public', t.tablename);
        if exists (select 1 from pg_roles where rolname = 'anon') then
            execute format('revoke all on table public.%I from anon', t.tablename);
        end if;
        if exists (select 1 from pg_roles where rolname = 'authenticated') then
            execute format('revoke all on table public.%I from authenticated', t.tablename);
        end if;
    end loop;

    for t in select sequence_name from information_schema.sequences where sequence_schema = 'public' loop
        execute format('revoke all on sequence public.%I from public', t.sequence_name);
        if exists (select 1 from pg_roles where rolname = 'anon') then
            execute format('revoke all on sequence public.%I from anon', t.sequence_name);
        end if;
        if exists (select 1 from pg_roles where rolname = 'authenticated') then
            execute format('revoke all on sequence public.%I from authenticated', t.sequence_name);
        end if;
    end loop;

    for f in
        select p.oid::regprocedure as sig
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
        where n.nspname = 'public' and p.prokind = 'f'
          and not exists (select 1 from pg_depend d
                          where d.objid = p.oid and d.deptype = 'e')  -- skip extension functions
    loop
        execute format('revoke all on function %s from public', f.sig);
        if exists (select 1 from pg_roles where rolname = 'anon') then
            execute format('revoke all on function %s from anon', f.sig);
        end if;
        if exists (select 1 from pg_roles where rolname = 'authenticated') then
            execute format('revoke all on function %s from authenticated', f.sig);
        end if;
    end loop;
end
$$;

-- The interests screen is shown before the account exists.
grant execute on function public.sp_taxonomy() to anon, authenticated;

grant execute on function
    public.sp_me(),
    public.sp_update_profile(jsonb),
    public.sp_feed(text, integer, integer),
    public.sp_events(text, text, text, integer, integer),
    public.sp_events_filtered(text, text, text, integer, integer, text, timestamptz, timestamptz),
    public.sp_calendar(integer, integer, integer),
    public.sp_event(integer),
    public.sp_save(integer),
    public.sp_unsave(integer),
    public.sp_saved_list(integer, integer),
    public.sp_saved_filtered(integer, integer, text),
    public.sp_mark_seen(integer),
    public.sp_new_for_me(integer, integer),
    public.sp_delete_me()
to authenticated;

-- Make PostgREST pick up new or changed functions immediately.
notify pgrst, 'reload schema';
