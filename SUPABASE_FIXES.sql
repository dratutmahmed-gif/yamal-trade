-- Trade+ compatibility / admin balance correction
-- Run after SUPABASE_SETUP.sql and SUPABASE_FEATURES.sql.
-- All balances below are virtual demo balances only.
create or replace function public.admin_manage_player(p_user_id uuid,p_action text,p_value text default '') returns jsonb
language plpgsql security definer set search_path=public as $$
declare
 pdata jsonb;
 amount numeric;
 actor_role text;
 target_role text;
 clean_value text;
 active_mode text;
 balance_key text;
begin
 actor_role:=public.get_user_role(auth.uid());
 if actor_role not in ('dev','admin') then raise exception 'Нет прав администратора'; end if;
 if p_user_id is null or (p_user_id=auth.uid() and p_action in ('ban','set_role')) then
  raise exception 'Нельзя выполнить это действие для собственного аккаунта';
 end if;
 if p_action='set_role' then
  target_role:=lower(btrim(coalesce(p_value,'')));
  if target_role not in ('user','helper','admin','dev') then raise exception 'Неизвестная роль'; end if;
  if actor_role='admin' and public.get_user_role(p_user_id) in ('dev','admin') then raise exception 'ADMIN не может менять права DEV или другого ADMIN'; end if;
  if actor_role='admin' and target_role not in ('user','helper') then raise exception 'ADMIN может назначать только HELPER или USER'; end if;
  if actor_role<>'dev' and target_role in ('dev','admin') then raise exception 'Только DEV может назначать DEV и ADMIN'; end if;
  if target_role='user' then delete from public.user_roles where user_id=p_user_id;
  else insert into public.user_roles(user_id,role) values(p_user_id,target_role) on conflict(user_id) do update set role=excluded.role; end if;
  return jsonb_build_object('ok',true,'action',p_action,'role',target_role);
 end if;
 select coalesce(pd.data,'{}'::jsonb) into pdata from public.player_data pd where pd.user_id=p_user_id for update;
 if not found and p_action not in ('ban','unban') then raise exception 'Профиль игрока не найден'; end if;
 if p_action='add_balance' then
  begin amount:=p_value::numeric; exception when others then raise exception 'Сумма должна быть числом'; end;
  if amount<=0 or amount>100000000 then raise exception 'Некорректная сумма'; end if;
  active_mode:=case when pdata->>'accountMode'='real' then 'real' else 'beta' end;
  balance_key:=case when active_mode='real' then 'realDemoBalance' else 'betaBalance' end;
  pdata:=jsonb_set(pdata,array[balance_key],to_jsonb(coalesce(nullif(pdata->>balance_key,'')::numeric,nullif(pdata->>'bal','')::numeric,0)+amount),true);
  pdata:=jsonb_set(pdata,'{bal}',to_jsonb(coalesce(nullif(pdata->>'bal','')::numeric,0)+amount),true);
  update public.player_data pd set data=pdata,updated_at=now() where pd.user_id=p_user_id;
 elsif p_action='set_rank' then
  if p_value not in ('Новичок','Прошаренный','Миллионер','VIP') then raise exception 'Неизвестный ранг'; end if;
  update public.player_data pd set data=jsonb_set(pdata,'{rank}',to_jsonb(p_value),true),updated_at=now() where pd.user_id=p_user_id;
 elsif p_action='set_prefix' then
  clean_value:=btrim(coalesce(p_value,''));
  if char_length(clean_value)>20 then raise exception 'Префикс максимум 20 символов'; end if;
  update public.player_data pd set data=jsonb_set(pdata,'{prefix}',to_jsonb(clean_value),true),updated_at=now() where pd.user_id=p_user_id;
 elsif p_action='ban' then
  insert into public.player_bans(user_id,reason) values(p_user_id,left(coalesce(p_value,''),200))
  on conflict(user_id) do update set reason=excluded.reason,banned_at=now();
 elsif p_action='unban' then
  delete from public.player_bans where user_id=p_user_id;
 else raise exception 'Неизвестное действие'; end if;
 return jsonb_build_object('ok',true,'action',p_action);
end $$;
revoke all on function public.admin_manage_player(uuid,text,text) from public,anon;
grant execute on function public.admin_manage_player(uuid,text,text) to authenticated;
