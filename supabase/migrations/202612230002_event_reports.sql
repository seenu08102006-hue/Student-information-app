-- Students report a broken official link or incorrect information.
-- Private: only the reporting function writes here; administrators review in
-- the Supabase dashboard. One open report per student, item and kind.

create table if not exists public.sp_event_reports (
    id          bigserial primary key,
    user_id     uuid not null references auth.users (id) on delete cascade,
    event_id    integer not null references public.events (id) on delete cascade,
    kind        text not null check (kind in ('broken_link', 'incorrect_info')),
    note        text not null default '' check (char_length(note) <= 500),
    created_at  timestamptz not null default now(),
    resolved_at timestamptz,
    unique (user_id, event_id, kind)
);
create index if not exists sp_event_reports_open on public.sp_event_reports (event_id) where resolved_at is null;

alter table public.sp_event_reports enable row level security;
revoke all on public.sp_event_reports from public, anon, authenticated;

create or replace function public.sp_report_event(p_id integer, p_kind text, p_note text default '')
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    me uuid := public.sp_uid();
begin
    if p_kind not in ('broken_link', 'incorrect_info') then
        raise exception 'Unknown report type.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.events where id = p_id) then
        raise exception 'That item no longer exists.' using errcode = 'P0002';
    end if;
    -- Abuse limit: 20 reports a day per student.
    if (select count(*) from public.sp_event_reports
        where user_id = me and created_at > now() - interval '1 day') >= 20 then
        raise exception 'Too many reports today. Try again tomorrow.' using errcode = '54000';
    end if;
    insert into public.sp_event_reports (user_id, event_id, kind, note)
    values (me, p_id, p_kind, left(coalesce(btrim(p_note), ''), 500))
    on conflict (user_id, event_id, kind)
    do update set note = excluded.note, created_at = now(), resolved_at = null;
    return jsonb_build_object('ok', true);
end $$;

revoke all on function public.sp_report_event(integer, text, text) from public, anon;
grant execute on function public.sp_report_event(integer, text, text) to authenticated;
