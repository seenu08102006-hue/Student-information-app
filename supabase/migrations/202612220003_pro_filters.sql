-- New advanced filters piggyback on the existing opportunity feed instead of
-- removing basic search/filtering. Feature is separately controlled by owner.
update public.sp_feature_config set implemented=true,enabled=true where feature='advanced_filtering' and not implemented;
create or replace function public.sp_pro_opportunities(p_days integer default 30,p_match boolean default true,p_verified boolean default false,p_page integer default 1)
returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare me sp_profiles; page integer:=least(greatest(coalesce(p_page,1),1),1000); result jsonb;
begin
 perform public.sp_require_feature('advanced_filtering');
 select * into me from sp_profiles where user_id=public.sp_uid();
 if p_days is null or p_days not in (7,14,30,90) then raise exception 'Invalid date window'; end if;
 with matches as (
 select e, public.sp_event_domains(e.id) doms from sp_recent_events() e
 where e.deadline between now() and now()+make_interval(days=>p_days)
 and (not coalesce(p_verified,false) or e.verified)
 ), scored as (
 select m.e,public.sp_score(m.doms,(m.e).category,me.domains,me.categories,coalesce((m.e).published_at,(m.e).first_seen_at)) score
 from matches m where not coalesce(p_match,true) or public.sp_is_match(m.doms,(m.e).category,me.domains,me.categories)
 ), numbered as (
 select s.*,row_number() over(order by s.score desc,(s.e).deadline,(s.e).id) rn,count(*) over() total from scored s
 )
 select jsonb_build_object('items',coalesce(jsonb_agg(public.sp_event_json(n.e,exists(select 1 from sp_saved where user_id=me.user_id and event_id=(n.e).id),n.score) order by n.rn) filter(where n.rn>(page-1)*20 and n.rn<=page*20),'[]'::jsonb),'page',page,'page_size',20,'total',coalesce(max(n.total),0),'has_more',coalesce(max(n.total),0)>page*20) into result from numbered n;
 return result;
end $$;
revoke all on function public.sp_pro_opportunities(integer,boolean,boolean,integer) from public,anon,authenticated;
grant execute on function public.sp_pro_opportunities(integer,boolean,boolean,integer) to authenticated;

-- Explicit retention policy: event audit history 365 days; terminal
-- ciphertexts retained for at most 90 days after expiry for recovery. A
-- deleted account's token hash remains a minimum replay-prevention tombstone,
-- with no user association, and is purged after 400 days if terminal.
create or replace function public.sp_billing_prune()
returns void language sql security definer set search_path=public,pg_temp as $$
 delete from sp_billing_events where created_at<now()-interval '365 days';
 update sp_billing_purchases set encrypted_token=null where state in ('expired','revoked','replaced') and coalesce(expires_at,checked_at)<now()-interval '90 days';
 delete from sp_billing_events where token_hash in (select token_hash from sp_billing_purchases where user_id is null and state in ('expired','revoked','replaced') and checked_at<now()-interval '400 days');
 delete from sp_billing_replacements where created_at<now()-interval '400 days' and old_hash not in (select token_hash from sp_billing_purchases);
 delete from sp_billing_purchases where user_id is null and state in ('expired','revoked','replaced') and checked_at<now()-interval '400 days';
$$;
revoke all on function public.sp_billing_prune() from public,anon,authenticated;
grant execute on function public.sp_billing_prune() to service_role;
notify pgrst,'reload schema';
