-- Verified organizer publishing (the fastest path) and reviewed submissions.
--
-- * sp_publishers: organizations an administrator verified. Each gets a
--   signing secret, shown once, used to sign webhook deliveries (HMAC-SHA256,
--   checked by the publisher-webhook Edge Function).
-- * sp_publisher_publish(): service-only. Validates a delivery and creates or
--   updates the opportunity. Links must be HTTPS on the organization's
--   verified domains. Idempotent per delivery id (replays change nothing).
-- * sp_request_publisher(): a signed-in organizer asks to be verified; the
--   request records whether their account email is on the claimed domain.
-- * sp_submit_opportunity(): anyone signed in may suggest an opportunity; it
--   is never published until an administrator approves it.
-- Administrators are profiles with role 'owner' or 'admin', set only with
-- SQL by the project owner (never through the app).

create or replace function public.sp_is_admin()
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
    select exists (
        select 1 from public.sp_profiles p
        where p.user_id = auth.uid() and p.role in ('owner', 'admin')
    )
$$;
revoke all on function public.sp_is_admin() from public, anon;
grant execute on function public.sp_is_admin() to authenticated;

create or replace function public.sp_require_admin()
returns void language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
    perform public.sp_uid();
    if not public.sp_is_admin() then
        raise exception 'Only an administrator can do this.' using errcode = '42501';
    end if;
end $$;
revoke all on function public.sp_require_admin() from public, anon, authenticated;

-- Is the URL HTTPS on one of the domains (or a subdomain of one)?
create or replace function public.sp_url_on_domains(p_url text, p_domains text[])
returns boolean language plpgsql immutable set search_path = public, pg_temp as $$
declare
    host text;
begin
    if p_url is null or p_url !~ '^https://[^/?#@\s]+' then
        return false;
    end if;
    host := lower(substring(p_url from '^https://([^/?#:@\s]+)'));
    return exists (
        select 1 from unnest(p_domains) d
        where host = lower(d) or host like '%.' || lower(d)
    );
end $$;

-- Category-specific facts an organizer may send, by allow-list. Strings are
-- trimmed and capped, lists hold at most 20 short strings; anything else is
-- dropped.
create or replace function public.sp_clean_details(p jsonb)
returns jsonb language plpgsql immutable set search_path = public, pg_temp as $$
declare
    allowed constant text[] := array[
        'skills', 'team_size', 'registration_fee', 'stipend', 'duration', 'certificate',
        'eligible_years', 'eligible_degrees', 'themes', 'rewards', 'topics', 'instructor',
        'tracks', 'submission_deadline', 'documents', 'benefits', 'work_mode', 'prize_pool'];
    k text;
    v jsonb;
    out jsonb := '{}'::jsonb;
begin
    if p is null or jsonb_typeof(p) <> 'object' then
        return out;
    end if;
    for k, v in select * from jsonb_each(p) loop
        continue when not (k = any(allowed));
        if jsonb_typeof(v) in ('number', 'boolean') then
            out := out || jsonb_build_object(k, v);
        elsif jsonb_typeof(v) = 'string' and btrim(v #>> '{}') <> '' then
            out := out || jsonb_build_object(k, left(btrim(v #>> '{}'), 300));
        elsif jsonb_typeof(v) = 'array' then
            out := out || jsonb_build_object(k, coalesce((
                select jsonb_agg(left(btrim(x), 120))
                from (select x from jsonb_array_elements_text(v) as t(x)
                      where btrim(x) <> '' limit 20) s), '[]'::jsonb));
        end if;
    end loop;
    return out;
end $$;

create table if not exists public.sp_publishers (
    id               uuid primary key default gen_random_uuid(),
    name             text not null check (char_length(name) between 2 and 120),
    website_url      text not null check (website_url ~ '^https://'),
    verified_domains text[] not null check (cardinality(verified_domains) between 1 and 10),
    status           text not null default 'verified'
        check (status in ('pending', 'verified', 'suspended')),
    signing_secret   text not null,
    created_at       timestamptz not null default now(),
    verified_at      timestamptz
);
-- Staging latency tests publish as a test-only organizer: its items are
-- broadcast and listed like any other, but nobody is notified about them
-- (and nobody's "notify me" request is used up). Set only directly in SQL.
alter table public.sp_publishers add column if not exists test_only boolean not null default false;
alter table public.sp_publishers enable row level security;
revoke all on public.sp_publishers from public, anon, authenticated;

create table if not exists public.sp_publisher_deliveries (
    id           bigserial primary key,
    publisher_id uuid not null references public.sp_publishers (id) on delete cascade,
    delivery_id  text not null check (char_length(delivery_id) between 8 and 128),
    action       text not null,
    received_at  timestamptz not null,
    committed_at timestamptz not null default clock_timestamp(),
    event_id     integer references public.events (id) on delete set null,
    result       jsonb not null default '{}'::jsonb,
    unique (publisher_id, delivery_id)
);
alter table public.sp_publisher_deliveries enable row level security;
revoke all on public.sp_publisher_deliveries from public, anon, authenticated;

create table if not exists public.sp_publisher_requests (
    id                  bigserial primary key,
    user_id             uuid not null references auth.users (id) on delete cascade,
    organization        text not null check (char_length(organization) between 2 and 120),
    website_url         text not null check (website_url ~ '^https://'),
    domain              text not null check (domain ~ '^[a-z0-9.-]+\.[a-z]{2,}$'),
    email_domain_match  boolean not null,
    status              text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
    created_at          timestamptz not null default now(),
    reviewed_at         timestamptz,
    unique (user_id, domain)
);
alter table public.sp_publisher_requests enable row level security;
revoke all on public.sp_publisher_requests from public, anon, authenticated;

create table if not exists public.sp_submissions (
    id          bigserial primary key,
    user_id     uuid not null references auth.users (id) on delete cascade,
    title       text not null check (char_length(title) between 5 and 300),
    url         text not null check (url ~ '^https://'),
    category    text not null,
    organizer   text not null default '' check (char_length(organizer) <= 200),
    deadline    timestamptz,
    note        text not null default '' check (char_length(note) <= 1000),
    status      text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
    created_at  timestamptz not null default now(),
    reviewed_at timestamptz,
    event_id    integer references public.events (id) on delete set null
);
create index if not exists sp_submissions_pending on public.sp_submissions (created_at) where status = 'pending';
alter table public.sp_submissions enable row level security;
revoke all on public.sp_submissions from public, anon, authenticated;

-- A new organization and its signing secret. The secret is returned once.
create or replace function public.sp_admin_publisher_create(p_name text, p_website text, p_domains text[])
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    secret text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    new_id uuid;
begin
    perform public.sp_require_admin();
    if not public.sp_url_on_domains(p_website, p_domains) then
        raise exception 'The website must be HTTPS on one of the verified domains.' using errcode = '22023';
    end if;
    insert into public.sp_publishers (name, website_url, verified_domains, signing_secret, verified_at)
    values (btrim(p_name), p_website, (select array_agg(lower(btrim(d))) from unnest(p_domains) d), secret, now())
    returning id into new_id;
    return jsonb_build_object('id', new_id, 'signing_secret', secret,
                              'note', 'Store this secret now; it is not shown again.');
end $$;
revoke all on function public.sp_admin_publisher_create(text, text, text[]) from public, anon;
grant execute on function public.sp_admin_publisher_create(text, text, text[]) to authenticated;

-- Service-only: the secret for a verified organization, for signature checks.
create or replace function public.sp_publisher_secret(p_publisher uuid)
returns text language sql stable security definer set search_path = public, pg_temp as $$
    select signing_secret from public.sp_publishers where id = p_publisher and status = 'verified'
$$;
revoke all on function public.sp_publisher_secret(uuid) from public, anon, authenticated;

-- Service-only: apply one signed delivery.
create or replace function public.sp_publisher_publish(
    p_publisher uuid, p_delivery text, p_payload jsonb, p_received_at timestamptz)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_pub       public.sp_publishers;
    v_prior     public.sp_publisher_deliveries;
    v_action    text := coalesce(p_payload ->> 'action', 'publish');
    v_ext       text := btrim(coalesce(p_payload ->> 'external_id', ''));
    v_src       text;
    v_hash      text;
    v_eid       integer;
    v_cat       text := coalesce(p_payload ->> 'category', '');
    v_link      text := btrim(coalesce(p_payload ->> 'url', ''));
    v_apply_url text := btrim(coalesce(p_payload ->> 'application_url', ''));
    v_title     text := btrim(coalesce(p_payload ->> 'title', ''));
    v_doms      text[];
    v_result    jsonb;
    v_new       boolean := false;
begin
    select * into v_pub from public.sp_publishers where id = p_publisher and status = 'verified';
    if not found then
        raise exception 'Unknown or unverified publisher.' using errcode = '42501';
    end if;
    select * into v_prior from public.sp_publisher_deliveries
     where publisher_id = p_publisher and delivery_id = p_delivery;
    if found then
        return v_prior.result || jsonb_build_object('replayed', true);
    end if;
    if v_action not in ('publish', 'update', 'close', 'reopen', 'cancel', 'postpone', 'resume') then
        raise exception 'Unknown action.' using errcode = '22023';
    end if;
    if v_ext !~ '^[A-Za-z0-9._:-]{1,120}$' then
        raise exception 'external_id must be 1-120 letters, digits or . _ : -' using errcode = '22023';
    end if;
    v_src := 'publisher_' || left(replace(p_publisher::text, '-', ''), 12);
    v_hash := md5(v_src || ':' || v_ext);
    select id into v_eid from public.events where source = v_src and external_id = v_ext;

    if v_action in ('publish', 'update') then
        if char_length(v_title) not between 5 and 300 then
            raise exception 'title must be 5-300 characters.' using errcode = '22023';
        end if;
        if not exists (select 1 from public.sp_labels where kind = 'category' and key = v_cat) then
            raise exception 'Unknown category.' using errcode = '22023';
        end if;
        if not public.sp_url_on_domains(v_link, v_pub.verified_domains) then
            raise exception 'url must be HTTPS on the organization''s verified domains.' using errcode = '22023';
        end if;
        if v_apply_url <> '' and not public.sp_url_on_domains(v_apply_url, v_pub.verified_domains) then
            raise exception 'application_url must be HTTPS on the organization''s verified domains.' using errcode = '22023';
        end if;
        select coalesce(array_agg(d.key order by d.position), array['general'])
          into v_doms
          from public.sp_labels d
         where d.kind = 'domain'
           and d.key in (select jsonb_array_elements_text(coalesce(p_payload -> 'domains', '[]'::jsonb)));
        if v_eid is null then
            insert into public.events (
                content_hash, source, external_id, title, summary, short_summary, url, application_url,
                category, organizer, location, mode, prize, eligibility, deadline, starts_at,
                published_at, first_seen_at, verified, verification_note, active, version_hash,
                last_verified_at, lifecycle_override, details)
            values (
                v_hash, v_src, v_ext, v_title,
                left(coalesce(p_payload ->> 'summary', ''), 4000),
                left(coalesce(p_payload ->> 'summary', ''), 300),
                v_link, v_apply_url, v_cat,
                left(coalesce(nullif(btrim(p_payload ->> 'organizer'), ''), v_pub.name), 300),
                left(coalesce(p_payload ->> 'location', ''), 300),
                case when p_payload ->> 'mode' in ('online', 'offline', 'hybrid') then p_payload ->> 'mode' else '' end,
                left(coalesce(p_payload ->> 'prize', ''), 120),
                left(coalesce(p_payload ->> 'eligibility', ''), 500),
                (p_payload ->> 'deadline')::timestamptz,
                (p_payload ->> 'starts_at')::timestamptz,
                coalesce((p_payload ->> 'published_at')::timestamptz, now()),
                now(), true, 'Published by a verified organizer', true,
                md5(p_payload::text), now(), '', public.sp_clean_details(p_payload -> 'details')::json)
            returning id into v_eid;
            v_new := true;
        else
            update public.events set
                title = v_title, summary = left(coalesce(p_payload ->> 'summary', summary), 4000),
                short_summary = left(coalesce(p_payload ->> 'summary', short_summary), 300),
                url = v_link, application_url = v_apply_url, category = v_cat,
                location = left(coalesce(p_payload ->> 'location', location), 300),
                prize = left(coalesce(p_payload ->> 'prize', prize), 120),
                eligibility = left(coalesce(p_payload ->> 'eligibility', eligibility), 500),
                deadline = coalesce((p_payload ->> 'deadline')::timestamptz, deadline),
                starts_at = coalesce((p_payload ->> 'starts_at')::timestamptz, starts_at),
                details = case when p_payload ? 'details' then public.sp_clean_details(p_payload -> 'details')::json
                               else details end,
                version_hash = md5(p_payload::text), updated_at = now(), last_verified_at = now()
            where id = v_eid;
        end if;
        delete from public.event_domains where event_id = v_eid;
        insert into public.event_domains (event_id, domain, rank)
        select v_eid, d, ordinality - 1 from unnest(v_doms) with ordinality as t(d, ordinality);
        -- Matching students hear about a new listing (when notifications exist).
        if v_new and not v_pub.test_only and to_regprocedure('public.sp_plan_new(integer[])') is not null then
            perform public.sp_plan_new(array[v_eid]);
            perform public.sp_plan_category_watches(array[v_eid]);
        end if;
    else
        if v_eid is null then
            raise exception 'No such opportunity from this organization.' using errcode = 'P0002';
        end if;
        update public.events set
            closed_at = case v_action when 'close' then now() when 'reopen' then null else closed_at end,
            lifecycle_override = case v_action
                when 'cancel' then 'cancelled' when 'postpone' then 'postponed'
                when 'resume' then '' else lifecycle_override end,
            updated_at = now(), last_verified_at = now()
        where id = v_eid;
    end if;

    v_result := jsonb_build_object('event_id', v_eid, 'action', v_action,
                                 'status', (select public.sp_event_status(e) from public.events e where e.id = v_eid));
    insert into public.sp_publisher_deliveries (publisher_id, delivery_id, action, received_at, event_id, result)
    values (p_publisher, p_delivery, v_action, p_received_at, v_eid, v_result);
    return v_result;
end $$;
revoke all on function public.sp_publisher_publish(uuid, text, jsonb, timestamptz) from public, anon, authenticated;

-- An organizer asks to publish directly.
create or replace function public.sp_request_publisher(p_organization text, p_website text, p_domain text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_me     uuid := public.sp_uid();
    v_email  text;
    v_domain text := lower(btrim(p_domain));
    v_match  boolean;
begin
    if not public.sp_url_on_domains(p_website, array[v_domain]) then
        raise exception 'The website must be HTTPS on that domain.' using errcode = '22023';
    end if;
    select lower(u.email) into v_email from auth.users u where u.id = v_me;
    v_match := coalesce(v_email like '%@' || v_domain or v_email like '%.' || v_domain, false);
    insert into public.sp_publisher_requests as r (user_id, organization, website_url, domain, email_domain_match)
    values (v_me, btrim(p_organization), p_website, v_domain, v_match)
    on conflict (user_id, domain) do update
        set organization = excluded.organization, website_url = excluded.website_url,
            email_domain_match = excluded.email_domain_match, status = 'pending', created_at = now();
    return jsonb_build_object('ok', true, 'email_domain_match', v_match);
end $$;
revoke all on function public.sp_request_publisher(text, text, text) from public, anon;
grant execute on function public.sp_request_publisher(text, text, text) to authenticated;

-- Anyone signed in may suggest an opportunity; it waits for review.
create or replace function public.sp_submit_opportunity(p jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_me  uuid := public.sp_uid();
    v_url text := btrim(coalesce(p ->> 'url', ''));
    v_cat text := coalesce(p ->> 'category', '');
    v_id  bigint;
begin
    if v_url !~ '^https://[^/?#@\s]+\.[^/?#@\s]+' then
        raise exception 'Use the official HTTPS link.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.sp_labels where kind = 'category' and key = v_cat) then
        raise exception 'Choose a category.' using errcode = '22023';
    end if;
    if (select count(*) from public.sp_submissions s where s.user_id = v_me and s.created_at > now() - interval '1 day') >= 5 then
        raise exception 'You can suggest 5 opportunities a day.' using errcode = '54000';
    end if;
    insert into public.sp_submissions (user_id, title, url, category, organizer, deadline, note)
    values (v_me, btrim(coalesce(p ->> 'title', '')), v_url, v_cat,
            left(btrim(coalesce(p ->> 'organizer', '')), 200),
            (p ->> 'deadline')::timestamptz, left(btrim(coalesce(p ->> 'note', '')), 1000))
    returning id into v_id;
    return jsonb_build_object('ok', true, 'id', v_id, 'status', 'pending');
end $$;
revoke all on function public.sp_submit_opportunity(jsonb) from public, anon;
grant execute on function public.sp_submit_opportunity(jsonb) to authenticated;

-- Edge Functions call these with the service role, explicitly.
grant execute on function public.sp_publisher_secret(uuid) to service_role;
grant execute on function public.sp_publisher_publish(uuid, text, jsonb, timestamptz) to service_role;
