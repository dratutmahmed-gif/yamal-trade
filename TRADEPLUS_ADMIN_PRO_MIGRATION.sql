-- Trade+ Admin PRO / demo-only management migration.
-- Run after SUPABASE_SETUP.sql and SUPABASE_FEATURES.sql.
-- All wallet amounts are virtual demo credits. This migration does NOT process real payments or payouts.

create table if not exists public.tradeplus_admin_audit (
  id bigint generated always as identity primary key,
  actor_id uuid not null,
  action text not null,
  target_user_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists tradeplus_admin_audit_created_idx on public.tradeplus_admin_audit(created_at desc);
create table if not exists public.tradeplus_demo_funding_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  amount numeric(14,2) not null check (amount between 100 and 100000),
  method text not null default 'SBP_TEST' check (method='SBP_TEST'),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  note text not null default 'Тестовая заявка. Денежный перевод не выполнялся.',
  reviewed_by uuid,
  reviewed_at timestamptz,
  review_reason text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists tradeplus_funding_status_idx on public.tradeplus_demo_funding_requests(status,created_at desc);
create table if not exists public.tradeplus_demo_withdrawal_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  amount numeric(14,2) not null check (amount between 100 and 100000),
  method text not null default 'SBP_TEST' check (method='SBP_TEST'),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  reviewed_by uuid,
  reviewed_at timestamptz,
  review_reason text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists tradeplus_withdraw_status_idx on public.tradeplus_demo_withdrawal_requests(status,created_at desc);

alter table public.tradeplus_admin_audit enable row level security;
alter table public.tradeplus_demo_funding_requests enable row level security;
alter table public.tradeplus_demo_withdrawal_requests enable row level security;
-- No direct table policies: access is mediated through SECURITY DEFINER RPCs.

create or replace function public.tradeplus_is_admin()
returns boolean language sql stable security definer set search_path=public,auth as $$
 select coalesce(public.get_user_role(auth.uid()) in ('dev','admin'),false);
$$;
revoke all on function public.tradeplus_is_admin() from public,anon;
grant execute on function public.tradeplus_is_admin() to authenticated;

create or replace function public.tradeplus_admin_search_users(p_query text default '')
returns table(user_id uuid,email text,balance numeric,rank text,prefix text,banned boolean,role text,updated_at timestamptz)
language plpgsql security definer set search_path=public,auth as $$
declare q text:=lower(btrim(coalesce(p_query,'')));
begin
 if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
 if char_length(q)<2 then raise exception 'Введите минимум 2 символа для поиска'; end if;
 return query
 select p.user_id,coalesce(u.email,p.email,''),coalesce(nullif(p.data->>'bal','')::numeric,0),
        coalesce(p.data->>'rank','Новичок'),coalesce(p.data->>'prefix',''),
        exists(select 1 from public.player_bans b where b.user_id=p.user_id),
        coalesce(public.get_user_role(p.user_id),'user'),p.updated_at
 from public.player_data p left join auth.users u on u.id=p.user_id
 where p.user_id::text ilike q||'%' or lower(coalesce(u.email,p.email,'')) like '%'||q||'%'
    or lower(coalesce(p.data->>'nickname','')) like '%'||q||'%'
 order by p.updated_at desc limit 100;
end $$;
revoke all on function public.tradeplus_admin_search_users(text) from public,anon;
grant execute on function public.tradeplus_admin_search_users(text) to authenticated;

create or replace function public.tradeplus_admin_overview()
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare result jsonb;
begin
 if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
 select jsonb_build_object(
  'users',(select count(*) from public.player_data),
  'banned',(select count(*) from public.player_bans),
  'pending_funding',(select count(*) from public.tradeplus_demo_funding_requests where status='pending'),
  'pending_withdrawals',(select count(*) from public.tradeplus_demo_withdrawal_requests where status='pending'),
  'audit_events',(select count(*) from public.tradeplus_admin_audit where created_at>now()-interval '24 hours'),
  'updated_at',now()) into result;
 return result;
end $$;
revoke all on function public.tradeplus_admin_overview() from public,anon;
grant execute on function public.tradeplus_admin_overview() to authenticated;

create or replace function public.tradeplus_demo_create_funding_request(p_amount numeric)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare uid uuid:=auth.uid(); rid uuid;
begin
 if uid is null then raise exception 'Войдите в аккаунт'; end if;
 if p_amount is null or p_amount<100 or p_amount>100000 then raise exception 'Сумма должна быть от 100 до 100 000 ₽'; end if;
 if exists(select 1 from public.player_bans where user_id=uid) then raise exception 'Аккаунт ограничен'; end if;
 insert into public.tradeplus_demo_funding_requests(user_id,amount) values(uid,p_amount) returning id into rid;
 return jsonb_build_object('ok',true,'request_id',rid,'status','pending','demo_only',true);
end $$;
revoke all on function public.tradeplus_demo_create_funding_request(numeric) from public,anon;
grant execute on function public.tradeplus_demo_create_funding_request(numeric) to authenticated;

create or replace function public.tradeplus_demo_create_withdrawal_request(p_amount numeric)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare uid uuid:=auth.uid(); pdata jsonb; current_balance numeric; rid uuid;
begin
 if uid is null then raise exception 'Войдите в аккаунт'; end if;
 if p_amount is null or p_amount<100 or p_amount>100000 then raise exception 'Сумма должна быть от 100 до 100 000 ₽'; end if;
 if exists(select 1 from public.player_bans where user_id=uid) then raise exception 'Аккаунт ограничен'; end if;
 select coalesce(data,'{}'::jsonb) into pdata from public.player_data where user_id=uid for update;
 if not found then raise exception 'Профиль не найден'; end if;
 current_balance:=coalesce(nullif(pdata->>'bal','')::numeric,0);
 if current_balance<p_amount then raise exception 'Недостаточно виртуального баланса'; end if;
 pdata:=jsonb_set(pdata,'{bal}',to_jsonb(current_balance-p_amount),true);
 update public.player_data set data=pdata,updated_at=now() where user_id=uid;
 insert into public.tradeplus_demo_withdrawal_requests(user_id,amount) values(uid,p_amount) returning id into rid;
 return jsonb_build_object('ok',true,'request_id',rid,'status','pending','demo_only',true);
end $$;
revoke all on function public.tradeplus_demo_create_withdrawal_request(numeric) from public,anon;
grant execute on function public.tradeplus_demo_create_withdrawal_request(numeric) to authenticated;

create or replace function public.tradeplus_admin_list_requests(p_kind text default 'funding')
returns table(request_id uuid,user_id uuid,email text,amount numeric,status text,created_at timestamptz,review_reason text)
language plpgsql security definer set search_path=public,auth as $$
begin
 if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
 if p_kind='funding' then
  return query select r.id,r.user_id,coalesce(u.email,p.email,''),r.amount,r.status,r.created_at,r.review_reason
  from public.tradeplus_demo_funding_requests r left join auth.users u on u.id=r.user_id left join public.player_data p on p.user_id=r.user_id
  order by (r.status='pending') desc,r.created_at desc limit 200;
 elsif p_kind='withdrawal' then
  return query select r.id,r.user_id,coalesce(u.email,p.email,''),r.amount,r.status,r.created_at,r.review_reason
  from public.tradeplus_demo_withdrawal_requests r left join auth.users u on u.id=r.user_id left join public.player_data p on p.user_id=r.user_id
  order by (r.status='pending') desc,r.created_at desc limit 200;
 else raise exception 'Неизвестный тип заявки'; end if;
end $$;
revoke all on function public.tradeplus_admin_list_requests(text) from public,anon;
grant execute on function public.tradeplus_admin_list_requests(text) to authenticated;

create or replace function public.tradeplus_admin_decide_request(p_kind text,p_request_id uuid,p_decision text,p_reason text default '')
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare actor uuid:=auth.uid(); req record; pdata jsonb; bal numeric;
begin
 if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
 if p_decision not in ('approve','reject') then raise exception 'Некорректное решение'; end if;
 if p_kind='funding' then
  select * into req from public.tradeplus_demo_funding_requests where id=p_request_id for update;
  if not found then raise exception 'Заявка не найдена'; end if;
  if req.status<>'pending' then raise exception 'Заявка уже обработана'; end if;
  if p_decision='approve' then
   select coalesce(data,'{}'::jsonb) into pdata from public.player_data where user_id=req.user_id for update;
   if not found then raise exception 'Профиль пользователя не найден'; end if;
   bal:=coalesce(nullif(pdata->>'bal','')::numeric,0)+req.amount;
   pdata:=jsonb_set(pdata,'{bal}',to_jsonb(bal),true);
   update public.player_data set data=pdata,updated_at=now() where user_id=req.user_id;
   update public.tradeplus_demo_funding_requests set status='approved',reviewed_by=actor,reviewed_at=now(),review_reason=left(coalesce(p_reason,''),500) where id=p_request_id;
  else
   update public.tradeplus_demo_funding_requests set status='rejected',reviewed_by=actor,reviewed_at=now(),review_reason=left(coalesce(p_reason,''),500) where id=p_request_id;
  end if;
 elsif p_kind='withdrawal' then
  select * into req from public.tradeplus_demo_withdrawal_requests where id=p_request_id for update;
  if not found then raise exception 'Заявка не найдена'; end if;
  if req.status<>'pending' then raise exception 'Заявка уже обработана'; end if;
  if p_decision='approve' then
   update public.tradeplus_demo_withdrawal_requests set status='approved',reviewed_by=actor,reviewed_at=now(),review_reason=left(coalesce(p_reason,''),500) where id=p_request_id;
  else
   select coalesce(data,'{}'::jsonb) into pdata from public.player_data where user_id=req.user_id for update;
   if not found then raise exception 'Профиль пользователя не найден'; end if;
   bal:=coalesce(nullif(pdata->>'bal','')::numeric,0)+req.amount;
   pdata:=jsonb_set(pdata,'{bal}',to_jsonb(bal),true);
   update public.player_data set data=pdata,updated_at=now() where user_id=req.user_id;
   update public.tradeplus_demo_withdrawal_requests set status='rejected',reviewed_by=actor,reviewed_at=now(),review_reason=left(coalesce(p_reason,''),500) where id=p_request_id;
  end if;
 else raise exception 'Неизвестный тип заявки'; end if;
 insert into public.tradeplus_admin_audit(actor_id,action,target_user_id,details)
 values(actor, 'request_'||p_kind||'_'||p_decision, req.user_id, jsonb_build_object('request_id',p_request_id,'amount',req.amount,'reason',left(coalesce(p_reason,''),500),'demo_only',true));
 return jsonb_build_object('ok',true,'status',case when p_decision='approve' then 'approved' else 'rejected' end,'demo_only',true);
end $$;
revoke all on function public.tradeplus_admin_decide_request(text,uuid,text,text) from public,anon;
grant execute on function public.tradeplus_admin_decide_request(text,uuid,text,text) to authenticated;

create or replace function public.tradeplus_admin_audit_list()
returns table(id bigint,actor_id uuid,action text,target_user_id uuid,details jsonb,created_at timestamptz)
language plpgsql security definer set search_path=public,auth as $$
begin
 if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
 return query select a.id,a.actor_id,a.action,a.target_user_id,a.details,a.created_at from public.tradeplus_admin_audit a order by a.created_at desc limit 200;
end $$;
revoke all on function public.tradeplus_admin_audit_list() from public,anon;
grant execute on function public.tradeplus_admin_audit_list() to authenticated;

-- Existing player-management RPC is retained. Its role checks remain server-side.

create or replace function public.tradeplus_get_my_demo_wallet()
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare uid uuid:=auth.uid(); pdata jsonb; bal numeric;
begin
 if uid is null then raise exception 'Войдите в аккаунт'; end if;
 select coalesce(data,'{}'::jsonb) into pdata from public.player_data where user_id=uid;
 bal:=coalesce(nullif(pdata->>'bal','')::numeric,0);
 return jsonb_build_object('balance',bal,'spot',bal,'futures',0,'currency','RUB','demo_only',true);
end $$;
revoke all on function public.tradeplus_get_my_demo_wallet() from public,anon;
grant execute on function public.tradeplus_get_my_demo_wallet() to authenticated;

create or replace function public.tradeplus_demo_my_requests()
returns table(request_id uuid,kind text,amount numeric,status text,created_at timestamptz,review_reason text)
language plpgsql security definer set search_path=public,auth as $$
begin
 if auth.uid() is null then raise exception 'Войдите в аккаунт'; end if;
 return query
 select x.request_id,x.kind,x.amount,x.status,x.created_at,x.review_reason from (
  select f.id as request_id,'funding'::text as kind,f.amount,f.status,f.created_at,f.review_reason from public.tradeplus_demo_funding_requests f where f.user_id=auth.uid()
  union all
  select w.id,'withdrawal'::text,w.amount,w.status,w.created_at,w.review_reason from public.tradeplus_demo_withdrawal_requests w where w.user_id=auth.uid()
 ) x order by x.created_at desc limit 100;
end $$;
revoke all on function public.tradeplus_demo_my_requests() from public,anon;
grant execute on function public.tradeplus_demo_my_requests() to authenticated;

-- Replace player-management RPC with an audited version.
create or replace function public.admin_manage_player(p_user_id uuid,p_action text,p_value text default '') returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare pdata jsonb; amount numeric; actor_role text; target_role text; clean_value text; result jsonb;
begin
 actor_role:=public.get_user_role(auth.uid());
 if actor_role not in ('dev','admin') then raise exception 'Нет прав администратора'; end if;
 if p_user_id is null or (p_user_id=auth.uid() and p_action in ('ban','set_role')) then raise exception 'Нельзя выполнить это действие для собственного аккаунта'; end if;
 if p_action='set_role' then
  target_role:=lower(btrim(coalesce(p_value,'')));
  if target_role not in ('user','helper','admin','dev') then raise exception 'Неизвестная роль'; end if;
  if actor_role='admin' and public.get_user_role(p_user_id) in ('dev','admin') then raise exception 'ADMIN не может менять права DEV или другого ADMIN'; end if;
  if actor_role='admin' and target_role not in ('user','helper') then raise exception 'ADMIN может назначать только HELPER или USER'; end if;
  if actor_role<>'dev' and target_role in ('dev','admin') then raise exception 'Только DEV может назначать DEV и ADMIN'; end if;
  if target_role='user' then delete from public.user_roles where user_id=p_user_id;
  else insert into public.user_roles(user_id,role) values(p_user_id,target_role) on conflict(user_id) do update set role=excluded.role; end if;
  result:=jsonb_build_object('ok',true,'action',p_action,'role',target_role);
 else
  select coalesce(pd.data,'{}'::jsonb) into pdata from public.player_data pd where pd.user_id=p_user_id for update;
  if not found and p_action not in ('ban','unban') then raise exception 'Профиль игрока не найден'; end if;
  if p_action='add_balance' then
   amount:=p_value::numeric; if amount<=0 or amount>100000000 then raise exception 'Некорректная сумма'; end if;
   pdata:=jsonb_set(pdata,'{bal}',to_jsonb(coalesce(nullif(pdata->>'bal','')::numeric,0)+amount),true);
   update public.player_data pd set data=pdata,updated_at=now() where pd.user_id=p_user_id;
  elsif p_action='set_rank' then
   if p_value not in ('Новичок','Прошаренный','Миллионер','VIP') then raise exception 'Неизвестный ранг'; end if;
   update public.player_data pd set data=jsonb_set(pdata,'{rank}',to_jsonb(p_value),true),updated_at=now() where pd.user_id=p_user_id;
  elsif p_action='set_prefix' then
   clean_value:=btrim(coalesce(p_value,'')); if char_length(clean_value)>20 then raise exception 'Префикс максимум 20 символов'; end if;
   update public.player_data pd set data=jsonb_set(pdata,'{prefix}',to_jsonb(clean_value),true),updated_at=now() where pd.user_id=p_user_id;
  elsif p_action='ban' then
   insert into public.player_bans(user_id,reason) values(p_user_id,left(coalesce(p_value,''),200)) on conflict(user_id) do update set reason=excluded.reason,banned_at=now();
  elsif p_action='unban' then delete from public.player_bans where user_id=p_user_id;
  else raise exception 'Неизвестное действие'; end if;
  result:=jsonb_build_object('ok',true,'action',p_action);
 end if;
 insert into public.tradeplus_admin_audit(actor_id,action,target_user_id,details)
 values(auth.uid(),'player_'||p_action,p_user_id,jsonb_build_object('value',left(coalesce(p_value,''),200),'role',actor_role));
 return result;
end $$;
revoke all on function public.admin_manage_player(uuid,text,text) from public,anon;
grant execute on function public.admin_manage_player(uuid,text,text) to authenticated;

create or replace function public.tradeplus_is_staff()
returns boolean language sql stable security definer set search_path=public,auth as $$
 select coalesce(public.get_user_role(auth.uid()) in ('dev','admin','helper'),false);
$$;
revoke all on function public.tradeplus_is_staff() from public,anon;
grant execute on function public.tradeplus_is_staff() to authenticated;
