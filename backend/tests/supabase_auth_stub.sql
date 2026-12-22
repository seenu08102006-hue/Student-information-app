-- A minimal stand-in for what a real Supabase project already has, so
-- supabase/schema.sql can be tested against a plain PostgreSQL:
-- the API roles, auth.users, auth.uid(), and Supabase's habit of granting
-- the API roles access to every new table and function in public.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create table auth.users (
    id                 uuid primary key default gen_random_uuid(),
    email              text,
    raw_user_meta_data jsonb,
    email_confirmed_at timestamptz,
    created_at         timestamptz not null default now()
);

-- Supabase's own definition: the legacy per-claim setting, or the claims
-- JSON that current PostgREST versions set.
create function auth.uid() returns uuid language sql stable as $$
    select coalesce(
        nullif(current_setting('request.jwt.claim.sub', true), ''),
        (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
    )::uuid
$$;

grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;
grant usage on schema public to anon, authenticated;

-- Supabase's defaults: everything new in public is open to the API roles
-- unless the schema locks it down. The tests prove schema.sql does.
alter default privileges in schema public grant all on tables to anon, authenticated;
alter default privileges in schema public grant all on sequences to anon, authenticated;
alter default privileges in schema public grant all on functions to anon, authenticated;


-- Supabase Realtime's realtime.send(), recording what would be broadcast.
create schema if not exists realtime;
create table realtime.sent (
    id       bigserial primary key,
    payload  jsonb,
    event    text,
    topic    text,
    private  boolean,
    sent_at  timestamptz not null default now()
);
create function realtime.send(payload jsonb, event text, topic text, private boolean default true)
returns void language sql as $$
    insert into realtime.sent (payload, event, topic, private) values (payload, event, topic, private)
$$;
