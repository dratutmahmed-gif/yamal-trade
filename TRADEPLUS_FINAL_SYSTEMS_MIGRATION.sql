-- Trade+ Final Systems Migration
-- DEMO ONLY: all units are virtual. Apply AFTER SUPABASE_SETUP.sql,
-- SUPABASE_FEATURES.sql, TRADEPLUS_ADMIN_PRO_MIGRATION.sql and hardening fixes.
-- Take a database backup first. Never use for real payments or trading.
begin;

create table if not exists public.tradeplus_demo_ledger (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  delta numeric(18,2) not null check (delta <> 0),
  balance_after numeric(18,2) not null check (balance_after >= 0),
  kind text not null check (kind in ('admin_credit','promo','referral','daily_case','demo_trade','adjustment')),
  reference text,
  created_at timestamptz not null default now()
);
create index if not exists tradeplus_demo_ledger_user_time on public.tradeplus_demo_ledger(user_id,created_at desc);
alter table public.tradeplus_demo_ledger enable row level security;
drop policy if exists tradeplus_demo_ledger_read_own on public.tradeplus_demo_ledger;
create policy tradeplus_demo_ledger_read_own on public.tradeplus_demo_ledger for select to authenticated using (user_id=auth.uid());
revoke insert,update,delete on public.tradeplus_demo_ledger from anon,authenticated;

-- Block direct browser-side edits to the virtual balance. SECURITY DEFINER RPCs
-- execute as the function owner and remain able to update it.
create or replace function public.tradeplus_guard_virtual_balance()
returns trigger language plpgsql set search_path=public as $$
begin
  if current_user='authenticated' then
    if tg_op='INSERT' then
      new.data := coalesce(new.data,'{}'::jsonb) - 'bal' - 'betaBalance' - 'realDemoBalance';
    else
      -- Profile/gameplay fields may be saved by the client, but balance fields
      -- are always copied from the stored row. Only SECURITY DEFINER RPCs can change them.
      new.data := jsonb_set(coalesce(new.data,'{}'::jsonb),'{bal}',coalesce(old.data->'bal','0'::jsonb),true);
      new.data := jsonb_set(new.data,'{betaBalance}',coalesce(old.data->'betaBalance',old.data->'bal','0'::jsonb),true);
      new.data := jsonb_set(new.data,'{realDemoBalance}',coalesce(old.data->'realDemoBalance','0'::jsonb),true);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists tradeplus_guard_virtual_balance_trigger on public.player_data;
create trigger tradeplus_guard_virtual_balance_trigger before insert or update of data on public.player_data
for each row execute function public.tradeplus_guard_virtual_balance();

create or replace function public.tradeplus_demo_credit(p_user_id uuid,p_amount numeric,p_kind text,p_reference text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_data jsonb; v_balance numeric;
begin
  if auth.uid() is null or public.get_user_role(auth.uid()) not in ('dev','admin') then raise exception 'Нет прав'; end if;
  if p_amount<=0 or p_amount>1000000 or p_kind not in ('admin_credit','adjustment') then raise exception 'Некорректное начисление'; end if;
  select coalesce(data,'{}'::jsonb) into v_data from public.player_data where user_id=p_user_id for update;
  if not found then raise exception 'Профиль не найден'; end if;
  v_balance:=coalesce((v_data->>'bal')::numeric,coalesce((v_data->>'betaBalance')::numeric,0))+p_amount;
  v_data:=jsonb_set(v_data,'{bal}',to_jsonb(v_balance),true);
  if coalesce(v_data->>'accountMode','beta')='real' then v_data:=jsonb_set(v_data,'{realDemoBalance}',to_jsonb(v_balance),true); else v_data:=jsonb_set(v_data,'{betaBalance}',to_jsonb(v_balance),true); end if;
  update public.player_data set data=v_data,updated_at=now() where user_id=p_user_id;
  insert into public.tradeplus_demo_ledger(user_id,delta,balance_after,kind,reference) values(p_user_id,p_amount,v_balance,p_kind,left(p_reference,120));
  return jsonb_build_object('ok',true,'balance',v_balance);
end $$;

create table if not exists public.tradeplus_demo_promos(
  code text primary key check(code=upper(code) and char_length(code) between 3 and 32),
  reward numeric(18,2) not null check(reward>0 and reward<=100000),
  max_uses integer not null default 1000 check(max_uses>0),
  uses integer not null default 0 check(uses>=0),
  active boolean not null default true,
  expires_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.tradeplus_demo_promo_redemptions(
  code text not null references public.tradeplus_demo_promos(code),
  user_id uuid not null references auth.users(id) on delete cascade,
  redeemed_at timestamptz not null default now(),
  primary key(code,user_id)
);
alter table public.tradeplus_demo_promos enable row level security;
alter table public.tradeplus_demo_promo_redemptions enable row level security;
revoke all on public.tradeplus_demo_promos,public.tradeplus_demo_promo_redemptions from anon,authenticated;

insert into public.tradeplus_demo_promos(code,reward,max_uses,active)
values('TEST',500,100000,true) on conflict(code) do nothing;

create or replace function public.tradeplus_demo_redeem_promo(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_code text:=upper(regexp_replace(btrim(coalesce(p_code,'')),'[^A-Z0-9_-]','','g')); v_reward numeric; v_data jsonb; v_balance numeric;
begin
  if auth.uid() is null then raise exception 'Войди в аккаунт'; end if;
  if v_code='' then raise exception 'Введи промокод'; end if;
  perform 1 from public.tradeplus_demo_promos where code=v_code and active and (expires_at is null or expires_at>now()) and uses<max_uses for update;
  if not found then raise exception 'Промокод недействителен или закончился'; end if;
  select reward into v_reward from public.tradeplus_demo_promos where code=v_code;
  insert into public.tradeplus_demo_promo_redemptions(code,user_id) values(v_code,auth.uid()) on conflict do nothing;
  if not found then raise exception 'Этот промокод уже использован'; end if;
  update public.tradeplus_demo_promos set uses=uses+1 where code=v_code;
  select coalesce(data,'{}'::jsonb) into v_data from public.player_data where user_id=auth.uid() for update;
  if not found then raise exception 'Профиль не найден'; end if;
  v_balance:=coalesce((v_data->>'bal')::numeric,coalesce((v_data->>'betaBalance')::numeric,0))+v_reward;
  v_data:=jsonb_set(v_data,'{bal}',to_jsonb(v_balance),true);
  if coalesce(v_data->>'accountMode','beta')='real' then v_data:=jsonb_set(v_data,'{realDemoBalance}',to_jsonb(v_balance),true); else v_data:=jsonb_set(v_data,'{betaBalance}',to_jsonb(v_balance),true); end if;
  update public.player_data set data=v_data,updated_at=now() where user_id=auth.uid();
  insert into public.tradeplus_demo_ledger(user_id,delta,balance_after,kind,reference) values(auth.uid(),v_reward,v_balance,'promo',v_code);
  return jsonb_build_object('ok',true,'reward',v_reward,'balance',v_balance);
end $$;

create table if not exists public.tradeplus_demo_referral_codes(
  user_id uuid primary key references auth.users(id) on delete cascade,
  code text unique not null,
  created_at timestamptz not null default now()
);
create table if not exists public.tradeplus_demo_referrals(
  referred_user_id uuid primary key references auth.users(id) on delete cascade,
  referrer_user_id uuid not null references auth.users(id) on delete cascade,
  reward numeric(18,2) not null default 67,
  created_at timestamptz not null default now(),
  check(referred_user_id<>referrer_user_id)
);
alter table public.tradeplus_demo_referral_codes enable row level security;
alter table public.tradeplus_demo_referrals enable row level security;
revoke all on public.tradeplus_demo_referral_codes,public.tradeplus_demo_referrals from anon,authenticated;

create or replace function public.tradeplus_demo_my_referral_code()
returns text language plpgsql security definer set search_path=public as $$
declare v_code text;
begin
 if auth.uid() is null then raise exception 'Войди в аккаунт'; end if;
 insert into public.tradeplus_demo_referral_codes(user_id,code)
 values(auth.uid(),'TP'||upper(substr(replace(auth.uid()::text,'-',''),1,10))) on conflict(user_id) do nothing;
 select code into v_code from public.tradeplus_demo_referral_codes where user_id=auth.uid();
 return v_code;
end $$;

create or replace function public.tradeplus_demo_apply_referral(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_referrer uuid; v_data jsonb; v_balance numeric;
begin
 if auth.uid() is null then raise exception 'Войди в аккаунт'; end if;
 select user_id into v_referrer from public.tradeplus_demo_referral_codes where code=upper(btrim(coalesce(p_code,'')));
 if v_referrer is null then raise exception 'Реферальный код не найден'; end if;
 if v_referrer=auth.uid() then raise exception 'Нельзя использовать собственный код'; end if;
 insert into public.tradeplus_demo_referrals(referred_user_id,referrer_user_id) values(auth.uid(),v_referrer);
 select coalesce(data,'{}'::jsonb) into v_data from public.player_data where user_id=v_referrer for update;
 if not found then raise exception 'Профиль пригласившего не найден'; end if;
 v_balance:=coalesce((v_data->>'bal')::numeric,coalesce((v_data->>'betaBalance')::numeric,0))+67;
 v_data:=jsonb_set(v_data,'{bal}',to_jsonb(v_balance),true);
 if coalesce(v_data->>'accountMode','beta')='real' then v_data:=jsonb_set(v_data,'{realDemoBalance}',to_jsonb(v_balance),true); else v_data:=jsonb_set(v_data,'{betaBalance}',to_jsonb(v_balance),true); end if;
 update public.player_data set data=v_data,updated_at=now() where user_id=v_referrer;
 insert into public.tradeplus_demo_ledger(user_id,delta,balance_after,kind,reference) values(v_referrer,67,v_balance,'referral',auth.uid()::text);
 return jsonb_build_object('ok',true,'reward',67);
end $$;

create or replace function public.tradeplus_demo_my_referral_stats()
returns jsonb language sql security definer set search_path=public as $$
 select jsonb_build_object('count',count(*),'earned',coalesce(sum(reward),0)) from public.tradeplus_demo_referrals where referrer_user_id=auth.uid();
$$;

-- Admin promo management RPCs (DEV/ADMIN only).
create or replace function public.tradeplus_admin_list_demo_promos()
returns table(code text,reward numeric,max_uses integer,uses integer,active boolean,expires_at timestamptz)
language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null or public.get_user_role(auth.uid()) not in ('dev','admin') then raise exception 'Нет прав'; end if;
 return query select p.code,p.reward,p.max_uses,p.uses,p.active,p.expires_at from public.tradeplus_demo_promos p order by p.created_at desc;
end $$;
create or replace function public.tradeplus_admin_upsert_demo_promo(p_code text,p_reward numeric,p_max_uses integer,p_active boolean default true)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_code text:=upper(regexp_replace(btrim(coalesce(p_code,'')),'[^A-Z0-9_-]','','g'));
begin
 if auth.uid() is null or public.get_user_role(auth.uid()) not in ('dev','admin') then raise exception 'Нет прав'; end if;
 if char_length(v_code)<3 or char_length(v_code)>32 or p_reward<=0 or p_reward>100000 or p_max_uses<1 or p_max_uses>1000000 then raise exception 'Некорректные параметры промокода'; end if;
 insert into public.tradeplus_demo_promos(code,reward,max_uses,active) values(v_code,p_reward,p_max_uses,p_active)
 on conflict(code) do update set reward=excluded.reward,max_uses=excluded.max_uses,active=excluded.active;
 return jsonb_build_object('ok',true,'code',v_code);
end $$;

revoke all on function public.tradeplus_admin_list_demo_promos() from public,anon;
revoke all on function public.tradeplus_admin_upsert_demo_promo(text,numeric,integer,boolean) from public,anon;
grant execute on function public.tradeplus_admin_list_demo_promos() to authenticated;
grant execute on function public.tradeplus_admin_upsert_demo_promo(text,numeric,integer,boolean) to authenticated;
revoke all on function public.tradeplus_demo_credit(uuid,numeric,text,text) from public,anon;
revoke all on function public.tradeplus_demo_redeem_promo(text) from public,anon;
revoke all on function public.tradeplus_demo_my_referral_code() from public,anon;
revoke all on function public.tradeplus_demo_apply_referral(text) from public,anon;
revoke all on function public.tradeplus_demo_my_referral_stats() from public,anon;
grant execute on function public.tradeplus_demo_credit(uuid,numeric,text,text) to authenticated;
grant execute on function public.tradeplus_demo_redeem_promo(text) to authenticated;
grant execute on function public.tradeplus_demo_my_referral_code() to authenticated;
grant execute on function public.tradeplus_demo_apply_referral(text) to authenticated;
grant execute on function public.tradeplus_demo_my_referral_stats() to authenticated;

commit;
