create table if not exists public.sp_notification_preferences (
 user_id uuid primary key references auth.users(id) on delete cascade,
 categories text[] not null default '{}', verified_only boolean not null default false
);
update public.sp_feature_config set implemented=true,enabled=true,description='Choose which opportunity categories and whether only verified sources trigger alerts.' where feature='advanced_notifications' and not implemented;
insert into public.sp_feature_config(feature,name,description,free_enabled,pro_enabled,enabled,implemented)
values('calendar_export','Calendar export','Send a saved deadline to your external calendar with your confirmation.',false,true,true,true) on conflict do nothing;
-- No automatic third-party calendar access or broad Android calendar permission.
create or replace function public.sp_calendar_export(p_event integer)
returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare me uuid:=public.sp_uid(); e events;
begin
 perform public.sp_require_feature('calendar_export');
 select ev.* into e from events ev join sp_saved s on s.event_id=ev.id where s.user_id=me and ev.id=p_event;
 if not found or coalesce(e.deadline,e.starts_at) is null then raise exception 'Save an opportunity with a date first'; end if;
 return jsonb_build_object('title',left(e.title,200),'when',sp_iso(coalesce(e.deadline,e.starts_at)),'is_deadline',e.deadline is not null);
end $$;

create or replace function public.sp_notification_match(p_user uuid,p_category text,p_verified boolean)
returns boolean language sql stable set search_path=public,pg_temp as $$
 select not public.sp_can_access(p_user,'advanced_notifications') or coalesce((
 select (cardinality(categories)=0 or p_category=any(categories)) and (not verified_only or p_verified)
 from sp_notification_preferences where user_id=p_user),true)
$$;
create or replace function public.sp_notification_preferences_get()
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare me uuid:=public.sp_uid(); p sp_notification_preferences;
begin
 select * into p from sp_notification_preferences where user_id=me;
 return jsonb_build_object('categories',coalesce(p.categories,'{}'),'verified_only',coalesce(p.verified_only,false),'can_edit',public.sp_can_access(me,'advanced_notifications'));
end $$;
create or replace function public.sp_notification_preferences_set(p_categories text[],p_verified boolean)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare me uuid:=public.sp_uid();
begin
 perform public.sp_require_feature('advanced_notifications');
 if p_categories is null or cardinality(p_categories)>64 or p_verified is null then raise exception 'Invalid preferences'; end if;
 insert into sp_notification_preferences(user_id,categories,verified_only) values(me,public.sp_clean_keys('category',p_categories),p_verified)
 on conflict(user_id) do update set categories=excluded.categories,verified_only=excluded.verified_only;
 return public.sp_notification_preferences_get();
end $$;
alter table public.sp_notification_preferences enable row level security;
revoke all on public.sp_notification_preferences from public,anon,authenticated;
revoke all on function public.sp_notification_match(uuid,text,boolean),public.sp_calendar_export(integer),public.sp_notification_preferences_get(),public.sp_notification_preferences_set(text[],boolean) from public,anon,authenticated;
grant execute on function public.sp_calendar_export(integer),public.sp_notification_preferences_get(),public.sp_notification_preferences_set(text[],boolean) to authenticated;
notify pgrst,'reload schema';
