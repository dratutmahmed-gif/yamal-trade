-- Trade+ Final Hardening (additive, demo-only)
-- Run AFTER SUPABASE_SETUP.sql, SUPABASE_FEATURES.sql and TRADEPLUS_ADMIN_PRO_MIGRATION.sql.
-- This migration does not process real payments, does not disable RLS, and does not delete data.

-- Search all Auth accounts, including users who do not yet have player_data.
-- A minimal virtual profile is created for matched accounts so existing admin actions can operate.
create or replace function public.tradeplus_admin_search_users(p_query text default '')
returns table(user_id uuid,email text,balance numeric,rank text,prefix text,banned boolean,role text,updated_at timestamptz)
language plpgsql security definer set search_path=public,auth as $$
declare q text := lower(btrim(coalesce(p_query,'')));
begin
  if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
  if char_length(q)<2 then raise exception 'Введите минимум 2 символа для поиска'; end if;

  insert into public.player_data(user_id,email,data)
  select u.id,coalesce(u.email,''),'{}'::jsonb
  from auth.users u
  left join public.player_data p on p.user_id=u.id
  where p.user_id is null
    and (u.id::text ilike q||'%' or lower(coalesce(u.email,'')) like '%'||q||'%')
  on conflict(user_id) do nothing;

  return query
  select u.id,coalesce(u.email,p.email,''),
    case when coalesce(p.data->>'bal','') ~ '^-?[0-9]+(\.[0-9]+)?$' then (p.data->>'bal')::numeric else 0::numeric end,
    coalesce(p.data->>'rank','Новичок'),coalesce(p.data->>'prefix',''),
    exists(select 1 from public.player_bans b where b.user_id=u.id),
    coalesce(public.get_user_role(u.id),'user'),coalesce(p.updated_at,u.created_at)
  from auth.users u
  left join public.player_data p on p.user_id=u.id
  where u.id::text ilike q||'%'
     or lower(coalesce(u.email,'')) like '%'||q||'%'
     or lower(coalesce(p.data->>'nickname','')) like '%'||q||'%'
  order by coalesce(p.updated_at,u.created_at) desc
  limit 100;
end $$;
revoke all on function public.tradeplus_admin_search_users(text) from public,anon;
grant execute on function public.tradeplus_admin_search_users(text) to authenticated;

-- Count all registered accounts, not only users who already have a player profile.
create or replace function public.tradeplus_admin_overview()
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare result jsonb;
begin
  if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
  select jsonb_build_object(
    'users',(select count(*) from auth.users),
    'banned',(select count(*) from public.player_bans),
    'pending_funding',(select count(*) from public.tradeplus_demo_funding_requests where status='pending'),
    'pending_withdrawals',(select count(*) from public.tradeplus_demo_withdrawal_requests where status='pending'),
    'audit_events',(select count(*) from public.tradeplus_admin_audit where created_at>now()-interval '24 hours'),
    'updated_at',now()) into result;
  return result;
end $$;
revoke all on function public.tradeplus_admin_overview() from public,anon;
grant execute on function public.tradeplus_admin_overview() to authenticated;

-- Ensure every authenticated withdrawal request has a virtual profile row before locking its balance.
create or replace function public.tradeplus_demo_create_withdrawal_request(p_amount numeric)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare uid uuid:=auth.uid(); pdata jsonb; current_balance numeric; rid uuid; user_email text;
begin
  if uid is null then raise exception 'Войдите в аккаунт'; end if;
  if p_amount is null or p_amount<100 or p_amount>100000 then raise exception 'Сумма должна быть от 100 до 100 000 ₽'; end if;
  if exists(select 1 from public.player_bans where user_id=uid) then raise exception 'Аккаунт ограничен'; end if;
  select coalesce(email,'') into user_email from auth.users where id=uid;
  insert into public.player_data(user_id,email,data) values(uid,coalesce(user_email,''),'{}'::jsonb)
  on conflict(user_id) do nothing;
  select coalesce(data,'{}'::jsonb) into pdata from public.player_data where user_id=uid for update;
  current_balance:=case when coalesce(pdata->>'bal','') ~ '^-?[0-9]+(\.[0-9]+)?$' then (pdata->>'bal')::numeric else 0 end;
  if current_balance<p_amount then raise exception 'Недостаточно виртуального баланса'; end if;
  pdata:=jsonb_set(pdata,'{bal}',to_jsonb(current_balance-p_amount),true);
  update public.player_data set data=pdata,updated_at=now() where user_id=uid;
  insert into public.tradeplus_demo_withdrawal_requests(user_id,amount) values(uid,p_amount) returning id into rid;
  return jsonb_build_object('ok',true,'request_id',rid,'status','pending','demo_only',true);
end $$;
revoke all on function public.tradeplus_demo_create_withdrawal_request(numeric) from public,anon;
grant execute on function public.tradeplus_demo_create_withdrawal_request(numeric) to authenticated;

-- Ensure funding approvals work even if a legacy account had no player_data row.
create or replace function public.tradeplus_admin_decide_request(p_kind text,p_request_id uuid,p_decision text,p_reason text default '')
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare actor uuid:=auth.uid(); req record; pdata jsonb; bal numeric; user_email text;
begin
  if not public.tradeplus_is_admin() then raise exception 'Нет прав администратора'; end if;
  if p_decision not in ('approve','reject') then raise exception 'Некорректное решение'; end if;
  if p_kind='funding' then
    select * into req from public.tradeplus_demo_funding_requests where id=p_request_id for update;
    if not found then raise exception 'Заявка не найдена'; end if;
    if req.status<>'pending' then raise exception 'Заявка уже обработана'; end if;
    if p_decision='approve' then
      select coalesce(email,'') into user_email from auth.users where id=req.user_id;
      insert into public.player_data(user_id,email,data) values(req.user_id,coalesce(user_email,''),'{}'::jsonb)
      on conflict(user_id) do nothing;
      select coalesce(data,'{}'::jsonb) into pdata from public.player_data where user_id=req.user_id for update;
      bal:=case when coalesce(pdata->>'bal','') ~ '^-?[0-9]+(\.[0-9]+)?$' then (pdata->>'bal')::numeric else 0 end + req.amount;
      pdata:=jsonb_set(pdata,'{bal}',to_jsonb(bal),true);
      update public.player_data set data=pdata,updated_at=now() where user_id=req.user_id;
    end if;
    update public.tradeplus_demo_funding_requests set status=case when p_decision='approve' then 'approved' else 'rejected' end,
      reviewed_by=actor,reviewed_at=now(),review_reason=left(coalesce(p_reason,''),500) where id=p_request_id;
  elsif p_kind='withdrawal' then
    select * into req from public.tradeplus_demo_withdrawal_requests where id=p_request_id for update;
    if not found then raise exception 'Заявка не найдена'; end if;
    if req.status<>'pending' then raise exception 'Заявка уже обработана'; end if;
    if p_decision='reject' then
      select coalesce(email,'') into user_email from auth.users where id=req.user_id;
      insert into public.player_data(user_id,email,data) values(req.user_id,coalesce(user_email,''),'{}'::jsonb)
      on conflict(user_id) do nothing;
      select coalesce(data,'{}'::jsonb) into pdata from public.player_data where user_id=req.user_id for update;
      bal:=case when coalesce(pdata->>'bal','') ~ '^-?[0-9]+(\.[0-9]+)?$' then (pdata->>'bal')::numeric else 0 end + req.amount;
      pdata:=jsonb_set(pdata,'{bal}',to_jsonb(bal),true);
      update public.player_data set data=pdata,updated_at=now() where user_id=req.user_id;
    end if;
    update public.tradeplus_demo_withdrawal_requests set status=case when p_decision='approve' then 'approved' else 'rejected' end,
      reviewed_by=actor,reviewed_at=now(),review_reason=left(coalesce(p_reason,''),500) where id=p_request_id;
  else raise exception 'Неизвестный тип заявки'; end if;
  insert into public.tradeplus_admin_audit(actor_id,action,target_user_id,details)
  values(actor,'request_'||p_kind||'_'||p_decision,req.user_id,
    jsonb_build_object('request_id',p_request_id,'amount',req.amount,'reason',left(coalesce(p_reason,''),500),'demo_only',true));
  return jsonb_build_object('ok',true,'status',case when p_decision='approve' then 'approved' else 'rejected' end,'demo_only',true);
end $$;
revoke all on function public.tradeplus_admin_decide_request(text,uuid,text,text) from public,anon;
grant execute on function public.tradeplus_admin_decide_request(text,uuid,text,text) to authenticated;
