-- Administrator monitoring and actions. Every function requires an admin
-- (sp_profiles.role owner/admin). Only catalogue data and counts are
-- returned: never students' profiles, saved items, goals or chats.

alter table public.sp_sources add column if not exists retry_requested_at timestamptz;

create or replace function public.sp_admin_overview()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
    today  timestamptz := date_trunc('day', now());
    result jsonb;
begin
    perform public.sp_require_admin();
    select jsonb_build_object(
        'generated_at', public.sp_iso(now()),
        'sources', (select jsonb_build_object(
            'total', count(*),
            'active', count(*) filter (where enabled and permission_status = 'permitted'),
            'disabled', count(*) filter (where not enabled and permission_status = 'permitted'),
            'failing', count(*) filter (where enabled and health = 'failing'),
            'degraded', count(*) filter (where enabled and health = 'degraded'),
            'awaiting', count(*) filter (where permission_status <> 'permitted'),
            'last_success_at', public.sp_iso(max(last_success_at)))
            from public.sp_sources),
        'items', (select jsonb_build_object(
            'discovered_today', count(*) filter (where first_seen_at >= today),
            'updated_today', count(*) filter (where updated_at >= today),
            'closed', count(*) filter (where closed_at is not null),
            'cancelled', count(*) filter (where lifecycle_override = 'cancelled'),
            'expired', count(*) filter (where deadline < now() and closed_at is null),
            'hidden', count(*) filter (where not active),
            'total', count(*))
            from public.events),
        'known_items_seen_24h', (select coalesce(sum(cr.found - cr.inserted), 0)
            from public.collector_runs cr where cr.finished_at > now() - interval '1 day'),
        'detection_delay_minutes_24h', (select round(avg(extract(epoch from first_seen_at - published_at)) / 60)
            from public.events
            where first_seen_at > now() - interval '1 day'
              and published_at is not null and first_seen_at >= published_at),
        'publisher_latency_ms_24h', (select round(avg(extract(epoch from committed_at - received_at)) * 1000)
            from public.sp_publisher_deliveries where committed_at > now() - interval '1 day'),
        'broken_link_reports', (select count(distinct event_id) from public.sp_event_reports
            where resolved_at is null and kind = 'broken_link'),
        'incorrect_info_reports', (select count(distinct event_id) from public.sp_event_reports
            where resolved_at is null and kind = 'incorrect_info'),
        'pending_submissions', (select count(*) from public.sp_submissions where status = 'pending'),
        'pending_publisher_requests', (select count(*) from public.sp_publisher_requests where status = 'pending'),
        'category_checks', (select count(*) from public.events
            where review_reason <> '' and active and closed_at is null),
        'notifications', (select jsonb_build_object(
            'waiting', count(*) filter (where sent_at is null and due_at <= now()),
            'scheduled', count(*) filter (where sent_at is null and due_at > now()),
            'sent_24h', count(*) filter (where sent_at > now() - interval '1 day'))
            from public.sp_notification_outbox),
        'inbound_backlog', (select count(*) from public.sp_inbound where processed_at is null),
        'coverage', (select coalesce(jsonb_agg(c order by c ->> 'category'), '[]'::jsonb)
            from (select jsonb_build_object(
                    'category', l.key,
                    'sources', (select count(*) from public.sp_sources s
                                where l.key = any(s.categories) and s.enabled and s.permission_status = 'permitted'),
                    'items', (select count(*) from public.sp_recent_events() e where e.category = l.key)) c
                  from public.sp_labels l where l.kind = 'category') x),
        'domains', (select coalesce(jsonb_object_agg(d.domain, d.n), '{}'::jsonb)
            from (select ed.domain, count(*) as n
                  from public.event_domains ed join public.sp_recent_events() e on e.id = ed.event_id
                  group by ed.domain) d),
        'source_list', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', s.id, 'name', s.name, 'categories', to_jsonb(s.categories),
                'enabled', s.enabled, 'permission_status', s.permission_status,
                'permission_note', s.permission_note, 'health', s.health,
                'consecutive_failures', s.consecutive_failures,
                'last_success_at', public.sp_iso(s.last_success_at),
                'items_seen_last', s.items_seen_last,
                'availability_7d', (select round(100.0 * count(*) filter (where r.error is null) / nullif(count(*), 0))
                                    from public.collector_runs r
                                    where r.source = s.id and r.finished_at > now() - interval '7 days'))
              order by s.permission_status <> 'permitted', s.health = 'healthy', s.name), '[]'::jsonb)
            from public.sp_sources s),
        'alerts', (select coalesce(jsonb_agg(a), '[]'::jsonb) from (
            select 'Source failing: ' || s.name as a from public.sp_sources s
             where s.enabled and s.permission_status = 'permitted' and s.consecutive_failures >= 3
            union all
            select 'No collection succeeded in 2.5 hours'
             where coalesce((select max(last_success_at) from public.sp_sources), '-infinity') < now() - interval '150 minutes'
               and exists (select 1 from public.sp_sources where enabled and permission_status = 'permitted')
            union all
            select 'Category empty although sources are connected: ' || l.label
              from public.sp_labels l
             where l.kind = 'category'
               and exists (select 1 from public.sp_sources s where l.key = any(s.categories)
                           and s.enabled and s.permission_status = 'permitted')
               and not exists (select 1 from public.sp_recent_events() e where e.category = l.key)
            union all
            select 'Pushed content waiting more than 5 minutes'
             where exists (select 1 from public.sp_inbound where processed_at is null
                           and received_at < now() - interval '5 minutes')
        ) alerts)
    ) into result;
    return result;
end $$;
revoke all on function public.sp_admin_overview() from public, anon;
grant execute on function public.sp_admin_overview() to authenticated;

create or replace function public.sp_admin_source_set(p_id text, p_enabled boolean, p_retry boolean default false)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
    perform public.sp_require_admin();
    update public.sp_sources set
        enabled = coalesce(p_enabled, enabled),
        retry_requested_at = case when p_retry then now() else retry_requested_at end,
        updated_at = now()
    where id = p_id;
    if not found then
        raise exception 'No such source.' using errcode = 'P0002';
    end if;
    return jsonb_build_object('ok', true);
end $$;
revoke all on function public.sp_admin_source_set(text, boolean, boolean) from public, anon;
grant execute on function public.sp_admin_source_set(text, boolean, boolean) to authenticated;

-- Open reports, newest first, grouped per item (no reporter identities).
create or replace function public.sp_admin_reports()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
    perform public.sp_require_admin();
    return (select coalesce(jsonb_agg(r order by r ->> 'latest' desc), '[]'::jsonb) from (
        select jsonb_build_object(
            'event_id', e.id, 'title', e.title, 'url', e.url, 'source', e.source,
            'broken_link', count(*) filter (where x.kind = 'broken_link'),
            'incorrect_info', count(*) filter (where x.kind = 'incorrect_info'),
            'notes', coalesce(jsonb_agg(x.note) filter (where x.note <> ''), '[]'::jsonb),
            'latest', public.sp_iso(max(x.created_at))) r
        from public.sp_event_reports x join public.events e on e.id = x.event_id
        where x.resolved_at is null
        group by e.id) t);
end $$;
revoke all on function public.sp_admin_reports() from public, anon;
grant execute on function public.sp_admin_reports() to authenticated;

create or replace function public.sp_admin_resolve_reports(p_event integer, p_hide boolean)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
    perform public.sp_require_admin();
    update public.sp_event_reports set resolved_at = now() where event_id = p_event and resolved_at is null;
    if p_hide then
        update public.events set active = false where id = p_event;
    end if;
    return jsonb_build_object('ok', true);
end $$;
revoke all on function public.sp_admin_resolve_reports(integer, boolean) from public, anon;
grant execute on function public.sp_admin_resolve_reports(integer, boolean) to authenticated;

-- Correct an item: category, lifecycle override, or visibility.
create or replace function public.sp_admin_correct_event(p_event integer, p jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
    perform public.sp_require_admin();
    if p ? 'category' and not exists (select 1 from public.sp_labels where kind = 'category' and key = p ->> 'category') then
        raise exception 'Unknown category.' using errcode = '22023';
    end if;
    if p ? 'lifecycle_override' and (p ->> 'lifecycle_override') not in ('', 'postponed', 'cancelled', 'under_review') then
        raise exception 'Unknown status.' using errcode = '22023';
    end if;
    update public.events set
        category = coalesce(p ->> 'category', category),
        -- A person chose the category: it no longer needs a check.
        review_reason = case when p ? 'category' then '' else review_reason end,
        lifecycle_override = coalesce(p ->> 'lifecycle_override', lifecycle_override),
        active = coalesce((p ->> 'active')::boolean, active),
        updated_at = now()
    where id = p_event;
    if not found then
        raise exception 'No such item.' using errcode = 'P0002';
    end if;
    return jsonb_build_object('ok', true);
end $$;
revoke all on function public.sp_admin_correct_event(integer, jsonb) from public, anon;
grant execute on function public.sp_admin_correct_event(integer, jsonb) to authenticated;

create or replace function public.sp_admin_queue()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
    perform public.sp_require_admin();
    return jsonb_build_object(
        'submissions', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', s.id, 'title', s.title, 'url', s.url, 'category', s.category,
                'organizer', s.organizer, 'deadline', public.sp_iso(s.deadline), 'note', s.note,
                'created_at', public.sp_iso(s.created_at)) order by s.created_at), '[]'::jsonb)
            from public.sp_submissions s where s.status = 'pending'),
        'publisher_requests', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', r.id, 'organization', r.organization, 'website_url', r.website_url,
                'domain', r.domain, 'email_domain_match', r.email_domain_match,
                'created_at', public.sp_iso(r.created_at)) order by r.created_at), '[]'::jsonb)
            from public.sp_publisher_requests r where r.status = 'pending'),
        -- Items whose category collection could not settle (newest first).
        'category_checks', (select coalesce(jsonb_agg(x.item order by x.first_seen_at desc), '[]'::jsonb)
            from (select e.first_seen_at, jsonb_build_object(
                    'id', e.id, 'title', e.title, 'url', e.url, 'category', e.category,
                    'category_label', coalesce(l.label, e.category), 'source', e.source,
                    'reason', e.review_reason, 'first_seen_at', public.sp_iso(e.first_seen_at)) as item
                  from public.events e
                  left join public.sp_labels l on l.kind = 'category' and l.key = e.category
                  where e.review_reason <> '' and e.active and e.closed_at is null
                  order by e.first_seen_at desc limit 50) x));
end $$;
revoke all on function public.sp_admin_queue() from public, anon;
grant execute on function public.sp_admin_queue() to authenticated;

-- Category check: confirm the category (no category given) or file the item
-- under another one. Either way it leaves the queue for good.
create or replace function public.sp_admin_review_category(p_event integer, p_category text default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
    perform public.sp_require_admin();
    if p_category is not null
       and not exists (select 1 from public.sp_labels where kind = 'category' and key = p_category) then
        raise exception 'Unknown category.' using errcode = '22023';
    end if;
    update public.events set
        category = coalesce(p_category, category),
        review_reason = '',
        updated_at = case when p_category is not null and p_category <> category then now() else updated_at end
    where id = p_event and review_reason <> '';
    if not found then
        raise exception 'That item is not waiting for a category check.' using errcode = 'P0002';
    end if;
    return jsonb_build_object('ok', true);
end $$;
revoke all on function public.sp_admin_review_category(integer, text) from public, anon;
grant execute on function public.sp_admin_review_category(integer, text) to authenticated;

-- Approve: the suggestion becomes a listing marked as a reviewed community
-- suggestion (not "verified": the link was not reported by its own source).
create or replace function public.sp_admin_review_submission(p_id bigint, p_approve boolean)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    s     public.sp_submissions;
    v_eid integer;
begin
    perform public.sp_require_admin();
    select * into s from public.sp_submissions where id = p_id and status = 'pending' for update;
    if not found then
        raise exception 'No pending suggestion with that id.' using errcode = 'P0002';
    end if;
    if p_approve then
        insert into public.events (
            content_hash, source, external_id, title, summary, short_summary, url, application_url,
            category, organizer, location, mode, prize, eligibility, deadline, published_at,
            first_seen_at, verified, verification_note, active, version_hash, last_verified_at,
            lifecycle_override, details)
        values (md5('submission:' || s.id), 'submission', 'submission:' || s.id, s.title, s.note,
                left(s.note, 300), s.url, '', s.category, s.organizer, '', '', '', '', s.deadline,
                null, now(), false, 'Community suggestion, reviewed by StudentSphere', true,
                md5(s.title || s.url), now(), '', '{}'::json)
        on conflict (content_hash) do nothing
        returning id into v_eid;
        if v_eid is not null then
            insert into public.event_domains (event_id, domain, rank) values (v_eid, 'general', 0);
            if to_regprocedure('public.sp_plan_new(integer[])') is not null then
                perform public.sp_plan_new(array[v_eid]);
                perform public.sp_plan_category_watches(array[v_eid]);
            end if;
        end if;
    end if;
    update public.sp_submissions set status = case when p_approve then 'approved' else 'rejected' end,
        reviewed_at = now(), event_id = v_eid
    where id = p_id;
    return jsonb_build_object('ok', true, 'event_id', v_eid);
end $$;
revoke all on function public.sp_admin_review_submission(bigint, boolean) from public, anon;
grant execute on function public.sp_admin_review_submission(bigint, boolean) to authenticated;

-- Approve an organizer: creates the publisher and returns its secret once.
create or replace function public.sp_admin_review_publisher(p_id bigint, p_approve boolean)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
    r      public.sp_publisher_requests;
    result jsonb := jsonb_build_object('ok', true);
begin
    perform public.sp_require_admin();
    select * into r from public.sp_publisher_requests where id = p_id and status = 'pending' for update;
    if not found then
        raise exception 'No pending request with that id.' using errcode = 'P0002';
    end if;
    if p_approve then
        result := public.sp_admin_publisher_create(r.organization, r.website_url, array[r.domain]);
    end if;
    update public.sp_publisher_requests set status = case when p_approve then 'approved' else 'rejected' end,
        reviewed_at = now()
    where id = p_id;
    return result;
end $$;
revoke all on function public.sp_admin_review_publisher(bigint, boolean) from public, anon;
grant execute on function public.sp_admin_review_publisher(bigint, boolean) to authenticated;
