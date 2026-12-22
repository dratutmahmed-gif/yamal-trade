-- Trade+ Admin PRO hardening migration (additive; no user data is deleted).
-- Run only after backing up the Supabase project and applying the existing setup/features/admin migrations.
-- This module manages virtual/demo balances only; it is not a payment or payout processor.

create table if not exists public.tradeplus_admin_credit_keys (
  request_key uuid primary key,
  actor_id uuid not null references auth.users(id),
  target_user_id uuid not null references auth.users(id),
  amount numeric(14,2) not null check (amount > 0 and amount <= 100000000),
  created_at timestamptz not null default now()
);
alter table public.tradeplus_admin_credit_keys enable row level security;
revoke all on public.tradeplus_admin_credit_keys from anon, authenticated;

create or replace function public.tradeplus_admin_search_users_v2(
  p_query text default '', p_limit integer default 25, p_offset integer default 0
) returns table(
  user_id uuid, email text, username text, balance numeric, rank text, prefix text,
  banned boolean, role text, registered_at timestamptz, updated_at timestamptz, total_count bigint
) language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare q text := lower(btrim(coalesce(p_query,''))); lim integer := greatest(1,least(coalesce(p_limit,25),100)); offst integer := greatest(0,coalesce(p_offset,0));
begin
  if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
  if char_length(q) < 2 then raise exception 'Введите минимум 2 символа для поиска'; end if;
  return query
  with matched as (
    select u.id as uid, coalesce(u.email,p.email,'') as mail,
      coalesce(nullif(p.data->>'nickname',''),nullif(p.data->>'username',''),nullif(p.data->>'display_name',''),split_part(coalesce(u.email,p.email,''),'@',1),'Игрок') as uname,
      coalesce(nullif(p.data->>'bal','')::numeric,0) as bal,
      coalesce(p.data->>'rank','Новичок') as player_rank,
      coalesce(p.data->>'prefix','') as player_prefix,
      exists(select 1 from public.player_bans b where b.user_id=u.id) as is_banned,
      coalesce(public.get_user_role(u.id),'user') as user_role,
      u.created_at as registered, p.updated_at as changed
    from auth.users u
    left join public.player_data p on p.user_id=u.id
    where u.id::text like q || '%'
       or position(q in lower(coalesce(u.email,p.email,''))) > 0
       or position(q in lower(coalesce(p.data->>'nickname',''))) > 0
       or position(q in lower(coalesce(p.data->>'username',''))) > 0
       or position(q in lower(coalesce(p.data->>'display_name',''))) > 0
  ), counted as (select matched.*, count(*) over() as n from matched)
  select c.uid,c.mail,c.uname,c.bal,c.player_rank,c.player_prefix,c.is_banned,c.user_role,c.registered,c.changed,c.n
  from counted c order by c.registered desc nulls last, c.uid limit lim offset offst;
end $$;
revoke all on function public.tradeplus_admin_search_users_v2(text,integer,integer) from public,anon;
grant execute on function public.tradeplus_admin_search_users_v2(text,integer,integer) to authenticated;

create or replace function public.tradeplus_admin_user_details(p_user_id uuid)
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare p public.player_data%rowtype; u auth.users%rowtype; result jsonb; is_banned boolean;
begin
  if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
  if p_user_id is null then raise exception 'Не указан пользователь'; end if;
  select * into u from auth.users where id=p_user_id;
  if not found then raise exception 'Пользователь не найден'; end if;
  select * into p from public.player_data where user_id=p_user_id;
  select exists(select 1 from public.player_bans b where b.user_id=p_user_id) into is_banned;
  select jsonb_build_object(
    'user_id',u.id,'email',coalesce(u.email,p.email,''),
    'username',coalesce(nullif(p.data->>'nickname',''),nullif(p.data->>'username',''),nullif(p.data->>'display_name',''),split_part(coalesce(u.email,p.email,''),'@',1),'Игрок'),
    'registered_at',u.created_at,'updated_at',p.updated_at,
    'role',coalesce(public.get_user_role(u.id),'user'),
    'rank',coalesce(p.data->>'rank','Новичок'),'prefix',coalesce(p.data->>'prefix',''),
    'banned',is_banned,'ban_reason',(select b.reason from public.player_bans b where b.user_id=u.id),
    'balance',coalesce(nullif(p.data->>'bal','')::numeric,0),
    'operation_history',coalesce(p.data->'hist','[]'::jsonb),
    'admin_history',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'actor_id',a.actor_id,'action',a.action,'details',a.details,'created_at',a.created_at) order by a.created_at desc)
      from public.tradeplus_admin_audit a where a.target_user_id=u.id),'[]'::jsonb)
  ) into result;
  return result;
end $$;
revoke all on function public.tradeplus_admin_user_details(uuid) from public,anon;
grant execute on function public.tradeplus_admin_user_details(uuid) to authenticated;

create or replace function public.tradeplus_admin_credit_user(
  p_user_id uuid, p_amount numeric, p_request_key uuid
) returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare actor uuid := auth.uid(); pdata jsonb; existing public.tradeplus_admin_credit_keys%rowtype; new_balance numeric;
begin
  if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
  if p_user_id is null or p_request_key is null or p_amount is null or p_amount <= 0 or p_amount > 100000000 then
    raise exception 'Некорректные параметры начисления';
  end if;
  select * into existing from public.tradeplus_admin_credit_keys where request_key=p_request_key;
  if found then
    if existing.actor_id<>actor or existing.target_user_id<>p_user_id or existing.amount<>p_amount then raise exception 'Ключ операции уже использован с другими параметрами'; end if;
    select coalesce(nullif(data->>'bal','')::numeric,0) into new_balance from public.player_data where user_id=p_user_id;
    return jsonb_build_object('ok',true,'replayed',true,'balance',coalesce(new_balance,0));
  end if;
  select coalesce(pd.data,'{}'::jsonb) into pdata from public.player_data pd where pd.user_id=p_user_id for update;
  if not found then raise exception 'Профиль игрока не найден'; end if;
  new_balance := coalesce(nullif(pdata->>'bal','')::numeric,0)+p_amount;
  insert into public.tradeplus_admin_credit_keys(request_key,actor_id,target_user_id,amount) values(p_request_key,actor,p_user_id,p_amount);
  pdata := jsonb_set(pdata,'{bal}',to_jsonb(new_balance),true);
  update public.player_data pd set data=pdata,updated_at=now() where pd.user_id=p_user_id;
  insert into public.tradeplus_admin_audit(actor_id,action,target_user_id,details)
    values(actor,'player_add_balance',p_user_id,jsonb_build_object('amount',p_amount,'balance_after',new_balance,'request_key',p_request_key,'virtual_only',true));
  return jsonb_build_object('ok',true,'replayed',false,'balance',new_balance);
end $$;
revoke all on function public.tradeplus_admin_credit_user(uuid,numeric,uuid) from public,anon;
grant execute on function public.tradeplus_admin_credit_user(uuid,numeric,uuid) to authenticated;
