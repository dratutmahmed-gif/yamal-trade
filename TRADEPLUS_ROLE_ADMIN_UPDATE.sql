-- Trade+ role administration update. Apply AFTER SUPABASE_FEATURES.sql,
-- TRADEPLUS_ADMIN_PRO_MIGRATION.sql and TRADEPLUS_ADMIN_PRO_HARDENING.sql.
-- No player balances, auth users or chat history are deleted.

alter table public.user_roles drop constraint if exists user_roles_role_check;
alter table public.user_roles add constraint user_roles_role_check
  check (role in ('dev','admin','helper'));

-- Bootstrap both approved developer accounts. Both accounts must already exist in Supabase Auth.
-- The exact email addresses are intentionally listed here; no client-side role override is used.
insert into public.user_roles(user_id, role)
select id, 'dev'
from auth.users
where lower(email) in (
  lower('lncvsergej@gmail.com'),
  lower('comp345401@gmail.com')
)
on conflict (user_id) do update set role = 'dev';

-- Remove the earlier mistyped bootstrap addresses, if they were assigned by a previous draft.
delete from public.user_roles ur
using auth.users au
where ur.user_id = au.id
  and lower(au.email) in (
    lower('lncvsrrgej@gmail.com'),
    lower('lncvsergej@gmail.com')
  )
  and lower(au.email) not in (
    lower('lncvsergej@gmail.com'),
    lower('comp345401@gmail.com')
  );

-- Show whether both accounts were found and promoted. A missing account must be created
-- in Supabase Authentication first, then this migration can be run again.
select
  requested.email,
  case when au.id is null then 'NOT_FOUND_IN_AUTH' else coalesce(ur.role, 'NO_ROLE') end as assigned_role
from (values
  ('lncvsergej@gmail.com'),
  ('comp345401@gmail.com')
) as requested(email)
left join auth.users au on lower(au.email) = lower(requested.email)
left join public.user_roles ur on ur.user_id = au.id;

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
  if actor_role='admin' and public.get_user_role(p_user_id) in ('dev','admin') then raise exception 'ADMIN не может менять DEV или существующего ADMIN'; end if;
  if actor_role='admin' and target_role='dev' then raise exception 'Только DEV может назначать DEV'; end if;
  if target_role='dev' and actor_role<>'dev' then raise exception 'Только DEV может назначать DEV'; end if;
  if target_role='user' then delete from public.user_roles where user_id=p_user_id;
  else insert into public.user_roles(user_id,role) values(p_user_id,target_role) on conflict(user_id) do update set role=excluded.role; end if;
  result:=jsonb_build_object('ok',true,'action',p_action,'role',target_role);
 else
  select coalesce(pd.data,'{}'::jsonb) into pdata from public.player_data pd where pd.user_id=p_user_id for update;
  if not found and p_action not in ('ban','unban') then raise exception 'Профиль игрока не найден'; end if;
  if p_action='add_balance' then
   raise exception 'Для начисления используйте tradeplus_admin_credit_user с ключом идемпотентности';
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

