-- Trade+ wallet RPC repair (demo-only). Run AFTER TRADEPLUS_ADMIN_PRO_MIGRATION.sql.
-- This function only creates a virtual test request. It does not accept or move money.
create or replace function public.tradeplus_demo_create_funding_request(p_amount numeric)
returns jsonb
language plpgsql
security definer
set search_path=public,auth
as $$
declare
  uid uuid := auth.uid();
  rid uuid;
begin
  if uid is null then raise exception 'Войдите в аккаунт'; end if;
  if p_amount is null or p_amount < 100 or p_amount > 100000 or mod(p_amount,100) <> 0 then
    raise exception 'Сумма должна быть от 100 до 100 000 ₽ с шагом 100 ₽';
  end if;
  if exists(select 1 from public.player_bans where user_id=uid) then
    raise exception 'Аккаунт ограничен';
  end if;
  insert into public.tradeplus_demo_funding_requests(user_id,amount)
  values(uid,p_amount) returning id into rid;
  return jsonb_build_object('ok',true,'request_id',rid,'status','pending','demo_only',true);
end;
$$;
revoke all on function public.tradeplus_demo_create_funding_request(numeric) from public, anon;
grant execute on function public.tradeplus_demo_create_funding_request(numeric) to authenticated;
