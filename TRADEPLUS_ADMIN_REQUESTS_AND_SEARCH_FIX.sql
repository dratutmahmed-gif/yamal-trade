-- Trade+ Admin request queue + search repair
-- DEMO ONLY: virtual credits; no bank payments or payouts. Backup first.
-- Apply after SUPABASE_SETUP.sql, SUPABASE_FEATURES.sql and Admin PRO migrations.

drop function if exists public.tradeplus_admin_search_users_v2(text, integer, integer);
create function public.tradeplus_admin_search_users_v2(p_query text default '',p_limit integer default 25,p_offset integer default 0)
returns table(user_id uuid,email text,username text,balance numeric,rank text,prefix text,banned boolean,role text,registered_at timestamptz,updated_at timestamptz,total_count bigint)
language plpgsql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
declare q text:=lower(btrim(coalesce(p_query,''))); lim integer:=greatest(1,least(coalesce(p_limit,25),100)); offst integer:=greatest(0,coalesce(p_offset,0));
begin
 if auth.uid() is null then raise exception 'Требуется авторизация'; end if;
 if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
 if char_length(q)<2 then raise exception 'Введите минимум 2 символа для поиска'; end if;
 return query with matched as (
  select u.id::uuid uid,coalesce(u.email,p.email,'')::text mail,
   coalesce(nullif(p.data->>'nickname',''),nullif(p.data->>'username',''),nullif(p.data->>'display_name',''),split_part(coalesce(u.email,p.email,''),'@',1),'Игрок')::text uname,
   case when coalesce(p.data->>'bal','') ~ '^-?[0-9]+([.][0-9]+)?$' then (p.data->>'bal')::numeric else 0::numeric end bal,
   coalesce(p.data->>'rank','Новичок')::text player_rank,coalesce(p.data->>'prefix','')::text player_prefix,
   exists(select 1 from public.player_bans b where b.user_id=u.id)::boolean is_banned,
   coalesce(public.get_user_role(u.id)::text,'user')::text user_role,u.created_at::timestamptz registered,p.updated_at::timestamptz changed
  from auth.users u left join public.player_data p on p.user_id=u.id
  where u.id::text ilike q||'%' or position(q in lower(coalesce(u.email,p.email,'')))>0
   or position(q in lower(coalesce(p.data->>'nickname','')))>0 or position(q in lower(coalesce(p.data->>'username','')))>0
   or position(q in lower(coalesce(p.data->>'display_name','')))>0
 ), counted as (select m.*,count(*) over()::bigint n from matched m)
 select c.uid::uuid,c.mail::text,c.uname::text,c.bal::numeric,c.player_rank::text,c.player_prefix::text,c.is_banned::boolean,c.user_role::text,c.registered::timestamptz,c.changed::timestamptz,c.n::bigint
 from counted c order by c.registered desc nulls last,c.uid limit lim offset offst;
end $$;
revoke all on function public.tradeplus_admin_search_users_v2(text,integer,integer) from public,anon;
grant execute on function public.tradeplus_admin_search_users_v2(text,integer,integer) to authenticated;

create or replace function public.tradeplus_admin_list_requests(p_kind text default 'funding')
returns table(request_id uuid,user_id uuid,email text,amount numeric,status text,created_at timestamptz,review_reason text)
language plpgsql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
begin
 if auth.uid() is null then raise exception 'Требуется авторизация'; end if;
 if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
 if p_kind='funding' then
  return query select r.id::uuid,r.user_id::uuid,coalesce(u.email,p.email,'')::text,r.amount::numeric,r.status::text,r.created_at::timestamptz,r.review_reason::text
  from public.tradeplus_demo_funding_requests r left join auth.users u on u.id=r.user_id left join public.player_data p on p.user_id=r.user_id order by (r.status='pending') desc,r.created_at desc limit 200;
 elsif p_kind='withdrawal' then
  return query select r.id::uuid,r.user_id::uuid,coalesce(u.email,p.email,'')::text,r.amount::numeric,r.status::text,r.created_at::timestamptz,r.review_reason::text
  from public.tradeplus_demo_withdrawal_requests r left join auth.users u on u.id=r.user_id left join public.player_data p on p.user_id=r.user_id order by (r.status='pending') desc,r.created_at desc limit 200;
 else raise exception 'Неизвестный тип заявки'; end if;
end $$;
revoke all on function public.tradeplus_admin_list_requests(text) from public,anon;
grant execute on function public.tradeplus_admin_list_requests(text) to authenticated;

select p.proname,pg_get_function_result(p.oid) result_type from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('tradeplus_admin_search_users_v2','tradeplus_admin_list_requests') order by p.proname;
