-- Trade+ Terminal. Все денежные значения ниже — исключительно виртуальные учебные единицы.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Трейдер' check (char_length(display_name) between 1 and 40),
  rank text not null default 'Новичок',
  prefix text not null default '',
  is_banned boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Backward compatibility: CREATE TABLE IF NOT EXISTS does not add columns
-- when profiles already exists from an older Trade+ installation.
alter table public.profiles
  add column if not exists display_name text not null default 'Трейдер',
  add column if not exists rank text not null default 'Новичок',
  add column if not exists prefix text not null default '',
  add column if not exists is_banned boolean not null default false,
  add column if not exists created_at timestamptz not null default now(),
  add column if not exists updated_at timestamptz not null default now();

update public.profiles p
set display_name = coalesce(
  nullif(u.raw_user_meta_data->>'display_name',''),
  nullif(split_part(u.email,'@',1),''),
  'Трейдер'
)
from auth.users u
where u.id = p.id and (p.display_name is null or p.display_name = '' or p.display_name = 'Трейдер');

create table if not exists public.user_roles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('admin','helper'))
);

create table if not exists public.demo_wallets (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  account_kind text not null check (account_kind in ('main','beta')),
  balance numeric(18,2) not null default 100000 check (balance >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(user_id, account_kind)
);

create table if not exists public.demo_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  wallet_id uuid not null references public.demo_wallets(id) on delete cascade,
  operation text not null check (operation in ('seed','open_position','close_position','promo','admin_credit','admin_debit')),
  amount numeric(18,2) not null,
  balance_after numeric(18,2) not null check (balance_after >= 0),
  description text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.demo_positions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  wallet_id uuid not null references public.demo_wallets(id) on delete cascade,
  symbol text not null,
  side text not null check (side in ('long','short')),
  quantity numeric(18,6) not null check (quantity > 0),
  entry_price numeric(18,6) not null check (entry_price > 0),
  status text not null default 'open' check (status in ('open','closed')),
  opened_at timestamptz not null default now(),
  closed_at timestamptz
);

create table if not exists public.demo_orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  wallet_id uuid not null references public.demo_wallets(id) on delete cascade,
  symbol text not null,
  side text not null check (side in ('buy','sell')),
  quantity numeric(18,6) not null check (quantity > 0),
  reference_price numeric(18,6) not null check (reference_price > 0),
  status text not null default 'filled' check (status in ('filled','cancelled')),
  created_at timestamptz not null default now()
);

create table if not exists public.chat_messages (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists chat_messages_created_idx on public.chat_messages(created_at desc);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  body text not null default '',
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.promo_codes (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  reward numeric(18,2) not null check (reward > 0),
  max_redemptions integer not null check (max_redemptions > 0),
  redeemed_count integer not null default 0 check (redeemed_count >= 0),
  expires_at timestamptz,
  active boolean not null default true,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.promo_redemptions (
  id uuid primary key default gen_random_uuid(),
  promo_id uuid not null references public.promo_codes(id),
  user_id uuid not null references auth.users(id) on delete cascade,
  wallet_id uuid not null references public.demo_wallets(id),
  reward numeric(18,2) not null,
  created_at timestamptz not null default now(),
  unique(promo_id,user_id)
);

create table if not exists public.admin_logs (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id),
  target_user_id uuid references auth.users(id),
  action text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- Signup provisioning: two independent wallets, profile, and seed ledger entries.
create or replace function public.provision_trade_user()
returns trigger language plpgsql security definer set search_path = public, auth as $$
declare wid uuid;
begin
  insert into public.profiles(id,display_name)
  values(new.id,coalesce(nullif(new.raw_user_meta_data->>'display_name',''),split_part(new.email,'@',1),'Трейдер'))
  on conflict(id) do nothing;

  insert into public.demo_wallets(user_id,account_kind,balance)
  values(new.id,'main',100000), (new.id,'beta',25000)
  on conflict(user_id,account_kind) do nothing;

  for wid in select id from public.demo_wallets where user_id=new.id loop
    insert into public.demo_ledger(user_id,wallet_id,operation,amount,balance_after,description)
    select new.id,wid,'seed',balance,balance,'Стартовый виртуальный баланс'
    from public.demo_wallets where id=wid
    on conflict do nothing;
  end loop;
  return new;
end $$;

drop trigger if exists on_trade_user_created on auth.users;
create trigger on_trade_user_created after insert on auth.users
for each row execute procedure public.provision_trade_user();

-- RLS (drop named policies first so this migration can be safely re-applied).
drop policy if exists "profile read self" on public.profiles;
drop policy if exists "role read self" on public.user_roles;
drop policy if exists "wallet read own" on public.demo_wallets;
drop policy if exists "ledger read own" on public.demo_ledger;
drop policy if exists "positions read own" on public.demo_positions;
drop policy if exists "orders read own" on public.demo_orders;
drop policy if exists "chat read authenticated" on public.chat_messages;
drop policy if exists "notifications read own" on public.notifications;
drop policy if exists "notifications update own" on public.notifications;
drop policy if exists "promo active read" on public.promo_codes;
drop policy if exists "redemptions read own" on public.promo_redemptions;
drop policy if exists "admin logs read admin" on public.admin_logs;

alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.demo_wallets enable row level security;
alter table public.demo_ledger enable row level security;
alter table public.demo_positions enable row level security;
alter table public.demo_orders enable row level security;
alter table public.chat_messages enable row level security;
alter table public.notifications enable row level security;
alter table public.promo_codes enable row level security;
alter table public.promo_redemptions enable row level security;
alter table public.admin_logs enable row level security;

create policy "profile read self" on public.profiles for select to authenticated using(id=auth.uid());
-- Profile writes are server-managed; clients cannot change rank, prefix, or ban state.
create policy "role read self" on public.user_roles for select to authenticated using(user_id=auth.uid());
create policy "wallet read own" on public.demo_wallets for select to authenticated using(user_id=auth.uid());
create policy "ledger read own" on public.demo_ledger for select to authenticated using(user_id=auth.uid());
create policy "positions read own" on public.demo_positions for select to authenticated using(user_id=auth.uid());
create policy "orders read own" on public.demo_orders for select to authenticated using(user_id=auth.uid());
create policy "chat read authenticated" on public.chat_messages for select to authenticated using(true);
create policy "notifications read own" on public.notifications for select to authenticated using(user_id=auth.uid());
create policy "notifications update own" on public.notifications for update to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
create policy "promo active read" on public.promo_codes for select to authenticated using(active=true and (expires_at is null or expires_at>now()));
create policy "redemptions read own" on public.promo_redemptions for select to authenticated using(user_id=auth.uid());
create policy "admin logs read admin" on public.admin_logs for select to authenticated
using(exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role='admin'));

-- Least-privilege table grants: authenticated users can read only what RLS allows.
revoke all on table public.profiles, public.user_roles, public.demo_wallets, public.demo_ledger,
 public.demo_positions, public.demo_orders, public.chat_messages, public.notifications,
 public.promo_codes, public.promo_redemptions, public.admin_logs from anon, authenticated;
grant select on table public.profiles, public.user_roles, public.demo_wallets, public.demo_ledger,
 public.demo_positions, public.demo_orders, public.chat_messages, public.notifications,
 public.promo_codes, public.promo_redemptions, public.admin_logs to authenticated;
-- Users may only mark their own notifications as read, not edit their contents.
grant update(read_at) on public.notifications to authenticated;

create or replace function public.is_trade_admin()
returns boolean language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.user_roles where user_id=auth.uid() and role='admin')
$$;

create or replace function public.place_demo_order(
 p_account_kind text, p_symbol text, p_side text, p_quantity numeric, p_price numeric
) returns jsonb language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); w public.demo_wallets%rowtype; cost numeric; newbal numeric; pos uuid; order_uuid uuid; expected_price numeric;
begin
 if uid is null then raise exception 'Требуется авторизация'; end if;
 if p_account_kind not in ('main','beta') or p_side not in ('buy','sell') then raise exception 'Некорректные параметры'; end if;
 if p_quantity is null or p_quantity<=0 or p_quantity>1000000 or p_price is null or p_price<=0 then raise exception 'Некорректное количество или цена'; end if;
 expected_price:=case p_symbol
   when 'TPX' then 128.42
   when 'BTC-SIM' then 6420000
   when 'ETH-SIM' then 218500
   when 'GOLD-SIM' then 6840
   when 'USD-SIM' then 92.4
   else null
 end;
 if expected_price is null or p_price<>expected_price then raise exception 'Инструмент или синтетическая цена не совпадают с учебным каталогом'; end if;
 if exists(select 1 from public.profiles where id=uid and is_banned) then raise exception 'Аккаунт заблокирован'; end if;
 select * into w from public.demo_wallets where user_id=uid and account_kind=p_account_kind for update;
 if not found then raise exception 'Счёт не найден'; end if;
 cost:=round(p_quantity*expected_price,2);
 if w.balance<cost then raise exception 'Недостаточно виртуальных средств'; end if;
 newbal:=w.balance-cost;
 update public.demo_wallets set balance=newbal,updated_at=now() where id=w.id;
 insert into public.demo_orders(user_id,wallet_id,symbol,side,quantity,reference_price)
 values(uid,w.id,p_symbol,p_side,p_quantity,p_price) returning id into order_uuid;
 insert into public.demo_ledger(user_id,wallet_id,operation,amount,balance_after,description)
 values(uid,w.id,'open_position',-cost,newbal,p_side||' '||p_symbol);
 if p_side='buy' then
   insert into public.demo_positions(user_id,wallet_id,symbol,side,quantity,entry_price)
   values(uid,w.id,p_symbol,'long',p_quantity,p_price) returning id into pos;
 else
   insert into public.demo_positions(user_id,wallet_id,symbol,side,quantity,entry_price)
   values(uid,w.id,p_symbol,'short',p_quantity,p_price) returning id into pos;
 end if;
 return jsonb_build_object('order_id',order_uuid,'position_id',pos,'balance',newbal);
end $$;

create or replace function public.redeem_demo_promo(p_code text,p_account_kind text default 'main')
returns jsonb language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); promo public.promo_codes%rowtype; w public.demo_wallets%rowtype; newbal numeric;
begin
 if uid is null then raise exception 'Требуется авторизация'; end if;
 if p_account_kind not in ('main','beta') then raise exception 'Некорректный счёт'; end if;
 if exists(select 1 from public.profiles where id=uid and is_banned) then raise exception 'Аккаунт заблокирован'; end if;
 if p_code is null or length(trim(p_code)) not between 3 and 32 then raise exception 'Некорректный промокод'; end if;
 select * into promo from public.promo_codes where code=upper(trim(p_code)) for update;
 if not found or not promo.active or (promo.expires_at is not null and promo.expires_at<=now()) then raise exception 'Промокод недействителен'; end if;
 if promo.redeemed_count>=promo.max_redemptions then raise exception 'Лимит активаций исчерпан'; end if;
 if exists(select 1 from public.promo_redemptions where promo_id=promo.id and user_id=uid) then raise exception 'Промокод уже использован'; end if;
 select * into w from public.demo_wallets where user_id=uid and account_kind=p_account_kind for update;
 if not found then raise exception 'Счёт не найден'; end if;
 newbal:=w.balance+promo.reward;
 update public.demo_wallets set balance=newbal,updated_at=now() where id=w.id;
 update public.promo_codes set redeemed_count=redeemed_count+1 where id=promo.id;
 insert into public.promo_redemptions(promo_id,user_id,wallet_id,reward) values(promo.id,uid,w.id,promo.reward);
 insert into public.demo_ledger(user_id,wallet_id,operation,amount,balance_after,description)
 values(uid,w.id,'promo',promo.reward,newbal,'Активация промокода '||promo.code);
 insert into public.notifications(user_id,title,body) values(uid,'Промокод активирован','Начислено '||promo.reward||' виртуальных ₽');
 return jsonb_build_object('reward',promo.reward,'balance',newbal);
end $$;

create or replace function public.send_chat_message(p_body text)
returns bigint language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); result_id bigint;
begin
 if uid is null then raise exception 'Требуется авторизация'; end if;
 if exists(select 1 from public.profiles where id=uid and is_banned) then raise exception 'Аккаунт заблокирован'; end if;
 if char_length(trim(p_body)) not between 1 and 500 then raise exception 'Сообщение должно содержать от 1 до 500 символов'; end if;
 if exists(select 1 from public.chat_messages where user_id=uid and created_at>now()-interval '2 seconds') then raise exception 'Слишком часто. Подожди немного.'; end if;
 insert into public.chat_messages(user_id,body) values(uid,trim(p_body)) returning id into result_id;
 return result_id;
end $$;

create or replace function public.admin_adjust_demo_balance(p_user_id uuid,p_account_kind text,p_amount numeric,p_reason text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare w public.demo_wallets%rowtype; newbal numeric; action_name text;
begin
 if not public.is_trade_admin() then raise exception 'Недостаточно прав'; end if;
 if p_account_kind not in ('main','beta') or p_amount is null or p_amount=0 or abs(p_amount)>100000000 then raise exception 'Некорректные параметры'; end if;
 if p_reason is null or length(trim(p_reason)) not between 3 and 180 then raise exception 'Укажи причину от 3 до 180 символов'; end if;
 select * into w from public.demo_wallets where user_id=p_user_id and account_kind=p_account_kind for update;
 if not found then raise exception 'Счёт не найден'; end if;
 newbal:=w.balance+p_amount;
 if newbal<0 then raise exception 'Баланс не может быть отрицательным'; end if;
 update public.demo_wallets set balance=newbal,updated_at=now() where id=w.id;
 action_name:=case when p_amount>0 then 'admin_credit' else 'admin_debit' end;
 insert into public.demo_ledger(user_id,wallet_id,operation,amount,balance_after,description)
 values(p_user_id,w.id,action_name,p_amount,newbal,trim(p_reason));
 insert into public.admin_logs(actor_id,target_user_id,action,details)
 values(auth.uid(),p_user_id,action_name,jsonb_build_object('amount',p_amount,'account',p_account_kind,'reason',p_reason));
 insert into public.notifications(user_id,title,body) values(p_user_id,'Изменение виртуального баланса',coalesce(p_reason,'Администратор изменил виртуальный баланс'));
 return jsonb_build_object('balance',newbal);
end $$;

create or replace function public.admin_set_profile(p_user_id uuid,p_rank text,p_prefix text,p_banned boolean)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_trade_admin() then raise exception 'Недостаточно прав'; end if;
 if p_rank not in ('Новичок','Прошаренный','Миллионер','VIP') then raise exception 'Неизвестный ранг'; end if;
 if p_prefix is null or char_length(p_prefix)>20 then raise exception 'Префикс должен быть не длиннее 20 символов'; end if;
 if p_banned and p_user_id=auth.uid() then raise exception 'Нельзя заблокировать собственный аккаунт'; end if;
 update public.profiles set rank=p_rank,prefix=coalesce(p_prefix,''),is_banned=p_banned,updated_at=now() where id=p_user_id;
 if not found then raise exception 'Пользователь не найден'; end if;
 insert into public.admin_logs(actor_id,target_user_id,action,details)
 values(auth.uid(),p_user_id,'profile_update',jsonb_build_object('rank',p_rank,'prefix',p_prefix,'banned',p_banned));
end $$;

create or replace function public.admin_list_users()
returns table(user_id uuid,display_name text,rank text,prefix text,is_banned boolean,main_balance numeric,beta_balance numeric,created_at timestamptz)
language plpgsql security definer set search_path=public as $$
begin
 if not public.is_trade_admin() then raise exception 'Недостаточно прав'; end if;
 return query select p.id,p.display_name,p.rank,p.prefix,p.is_banned,
 coalesce(max(w.balance) filter(where w.account_kind='main'),0),
 coalesce(max(w.balance) filter(where w.account_kind='beta'),0),p.created_at
 from public.profiles p left join public.demo_wallets w on w.user_id=p.id
 group by p.id order by p.created_at desc limit 500;
end $$;

-- Admin-created promo code RPC.
create or replace function public.admin_create_promo(p_code text,p_reward numeric,p_limit integer,p_expires timestamptz default null)
returns uuid language plpgsql security definer set search_path=public as $$
declare new_id uuid;
begin
 if not public.is_trade_admin() then raise exception 'Недостаточно прав'; end if;
 if p_code is null or length(trim(p_code)) not between 3 and 32 or p_reward is null or p_reward<=0 or p_reward>1000000 or p_limit<1 or p_limit>100000 then raise exception 'Некорректные параметры'; end if;
 insert into public.promo_codes(code,reward,max_redemptions,expires_at,created_by)
 values(upper(trim(p_code)),p_reward,p_limit,p_expires,auth.uid()) returning id into new_id;
 insert into public.admin_logs(actor_id,action,details) values(auth.uid(),'promo_create',jsonb_build_object('code',upper(trim(p_code)),'reward',p_reward));
 return new_id;
end $$;

revoke all on function public.provision_trade_user() from public, anon, authenticated;
revoke all on function public.is_trade_admin() from public, anon;
grant execute on function public.is_trade_admin() to authenticated;
grant execute on function public.place_demo_order(text,text,text,numeric,numeric) to authenticated;
grant execute on function public.redeem_demo_promo(text,text) to authenticated;
grant execute on function public.send_chat_message(text) to authenticated;
grant execute on function public.admin_adjust_demo_balance(uuid,text,numeric,text) to authenticated;
grant execute on function public.admin_set_profile(uuid,text,text,boolean) to authenticated;
grant execute on function public.admin_list_users() to authenticated;
grant execute on function public.admin_create_promo(text,numeric,integer,timestamptz) to authenticated;

-- После регистрации аккаунта администратора назначить вручную в SQL Editor:
-- insert into public.user_roles(user_id,role)
-- select id,'admin' from auth.users where lower(email)=lower('YOUR_ADMIN_EMAIL')
-- on conflict(user_id) do update set role='admin';


-- Close an existing simulated position and release virtual notional at its entry price.
create or replace function public.close_demo_position(p_position_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); p public.demo_positions%rowtype; w public.demo_wallets%rowtype; amount numeric; newbal numeric;
begin
 if uid is null then raise exception 'Требуется авторизация'; end if;
 if exists(select 1 from public.profiles where id=uid and is_banned) then raise exception 'Аккаунт заблокирован'; end if;
 select * into p from public.demo_positions where id=p_position_id and user_id=uid and status='open' for update;
 if not found then raise exception 'Открытая позиция не найдена'; end if;
 select * into w from public.demo_wallets where id=p.wallet_id and user_id=uid for update;
 amount:=round(p.quantity*p.entry_price,2);
 newbal:=w.balance+amount;
 update public.demo_wallets set balance=newbal,updated_at=now() where id=w.id;
 update public.demo_positions set status='closed',closed_at=now() where id=p.id;
 insert into public.demo_ledger(user_id,wallet_id,operation,amount,balance_after,description)
 values(uid,w.id,'close_position',amount,newbal,'Закрытие учебной позиции '||p.symbol);
 return jsonb_build_object('balance',newbal,'released_virtual_amount',amount);
end $$;
grant execute on function public.close_demo_position(uuid) to authenticated;


create or replace function public.get_chat_profiles(p_ids uuid[])
returns table(id uuid,display_name text,rank text,prefix text)
language sql stable security definer set search_path=public as $$
 select p.id,p.display_name,p.rank,p.prefix
 from public.profiles p
 where p.id=any(coalesce(p_ids,'{}'::uuid[])) and auth.uid() is not null
 and coalesce(array_length(p_ids,1),0)<=80
$$;
grant execute on function public.get_chat_profiles(uuid[]) to authenticated;

-- Restrict every SECURITY DEFINER entry point to authenticated callers.
revoke all on function public.place_demo_order(text,text,text,numeric,numeric) from public, anon;
revoke all on function public.redeem_demo_promo(text,text) from public, anon;
revoke all on function public.send_chat_message(text) from public, anon;
revoke all on function public.admin_adjust_demo_balance(uuid,text,numeric,text) from public, anon;
revoke all on function public.admin_set_profile(uuid,text,text,boolean) from public, anon;
revoke all on function public.admin_list_users() from public, anon;
revoke all on function public.admin_create_promo(text,numeric,integer,timestamptz) from public, anon;
revoke all on function public.close_demo_position(uuid) from public, anon;
revoke all on function public.get_chat_profiles(uuid[]) from public, anon;



-- Add chat table to Supabase Realtime publication if it is not already present.
do $$
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(
       select 1 from pg_publication_tables
       where pubname='supabase_realtime' and schemaname='public' and tablename='chat_messages'
     ) then
    alter publication supabase_realtime add table public.chat_messages;
  end if;
end $$;
