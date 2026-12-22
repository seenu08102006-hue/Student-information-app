-- Live updates: when an opportunity is added or its facts change, broadcast
-- its id and category on the private Realtime topic "opportunities".
--
-- Only public catalogue data is sent (ids, categories), never anything about
-- a student. Routine "still listed" checks (last_verified_at) do not
-- broadcast: only a new row, changed facts (version_hash), a close/reopen,
-- a lifecycle override or hiding/unhiding does.
-- Supabase provides realtime.send(); on a database without it (local tests,
-- self-hosting) the triggers do nothing.

create or replace function public.sp_broadcast_events()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
    ids  integer[];
    cats text[];
begin
    if to_regprocedure('realtime.send(jsonb, text, text, boolean)') is null then
        return null;
    end if;
    if tg_op = 'INSERT' then
        select array_agg(n.id order by n.id), array_agg(distinct n.category)
          into ids, cats
          from (select id, category from new_rows where active limit 200) n;
    else
        select array_agg(n.id order by n.id), array_agg(distinct n.category)
          into ids, cats
          from (
              select n.id, n.category
              from new_rows n join old_rows o on o.id = n.id
              where n.version_hash is distinct from o.version_hash
                 or n.closed_at is distinct from o.closed_at
                 or n.lifecycle_override is distinct from o.lifecycle_override
                 or n.active is distinct from o.active
              limit 200
          ) n;
    end if;
    if ids is null then
        return null;
    end if;
    -- Best effort: a Realtime problem must never fail the ingestion write.
    begin
        perform realtime.send(
            jsonb_build_object(
                'kind', case when tg_op = 'INSERT' then 'insert' else 'update' end,
                'ids', to_jsonb(ids),
                'categories', to_jsonb(cats),
                'at', public.sp_iso(now())
            ),
            'opportunities_changed',
            'opportunities',
            true
        );
    exception when others then
        raise warning 'opportunity broadcast skipped: %', sqlstate;
    end;
    return null;
end $$;

revoke all on function public.sp_broadcast_events() from public, anon, authenticated;

drop trigger if exists sp_events_broadcast_insert on public.events;
create trigger sp_events_broadcast_insert
    after insert on public.events
    referencing new table as new_rows
    for each statement execute function public.sp_broadcast_events();

drop trigger if exists sp_events_broadcast_update on public.events;
create trigger sp_events_broadcast_update
    after update on public.events
    referencing old table as old_rows new table as new_rows
    for each statement execute function public.sp_broadcast_events();

-- Private channel: only signed-in students may receive the topic.
do $$
begin
    if to_regclass('realtime.messages') is not null
       and to_regprocedure('realtime.topic()') is not null then
        execute 'drop policy if exists sp_opportunities_receive on realtime.messages';
        execute $p$
            create policy sp_opportunities_receive on realtime.messages
            for select to authenticated
            using (realtime.topic() = 'opportunities' and extension = 'broadcast')
        $p$;
    end if;
end $$;
