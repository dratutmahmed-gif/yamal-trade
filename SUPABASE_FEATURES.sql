-- Trade+ community, daily case, ranks and admin tools. Run after SUPABASE_SETUP.sql.
create table if not exists public.player_bans(user_id uuid primary key references auth.users(id) on delete cascade, reason text not null default '', banned_at timestamptz not null default now());
create table if not exists public.global_chat(id bigint generated always as identity primary key, user_id uuid not null references auth.users(id) on delete cascade, message text not null check (char_length(message) between 1 and 500), created_at timestamptz not null default now());
create index if not exists global_chat_created_idx on public.global_chat(created_at desc);
create table if not exists public.daily_case_claims(user_id uuid primary key references auth.users(id) on delete cascade, claimed_at timestamptz not null default now(), case_id text not null);
alter table public.global_chat enable row level security;
drop policy if exists "chat read signed in" on public.global_chat;
create policy "chat read signed in" on public.global_chat for select to authenticated using (true);
drop policy if exists "chat insert self" on public.global_chat;
alter table public.player_bans enable row level security;
alter table public.daily_case_claims enable row level security;
-- No direct client access to ban/cooldown tables; only security-definer functions manage them.

create or replace function public.claim_daily_case(p_case_id text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); last_claim timestamptz; reward jsonb; pdata jsonb; item jsonb;
begin
 if uid is null then raise exception 'Войди в аккаунт'; end if;
 perform pg_advisory_xact_lock(hashtext(uid::text));
 if exists(select 1 from player_bans where user_id=uid) then raise exception 'Аккаунт заблокирован'; end if;
 if p_case_id not in ('boost125','boost150','shield','boost200') then raise exception 'Неизвестный кейс'; end if;
 select claimed_at into last_claim from daily_case_claims where user_id=uid for update;
 if last_claim is not null and last_claim > now()-interval '24 hours' then raise exception 'Следующий кейс можно открыть через 24 часа'; end if;
 item:=case p_case_id
  when 'boost125' then jsonb_build_object('id','boost125','name','Ускоритель 1.25×','desc','+25% к учебной прибыли на 1 час','icon','⚡','mult',1.25,'mins',60,'created',extract(epoch from now())*1000)
  when 'boost150' then jsonb_build_object('id','boost150','name','Импульс 1.5×','desc','+50% к учебной прибыли на 30 минут','icon','🚀','mult',1.5,'mins',30,'created',extract(epoch from now())*1000)
  when 'shield' then jsonb_build_object('id','shield','name','Защитный талисман','desc','Коллекционный предмет','icon','🛡️','mult',1,'mins',0,'created',extract(epoch from now())*1000)
  else jsonb_build_object('id','boost200','name','Турбо 2×','desc','×2 к учебной прибыли на 15 минут','icon','💎','mult',2,'mins',15,'created',extract(epoch from now())*1000) end;
 insert into daily_case_claims(user_id,claimed_at,case_id) values(uid,now(),p_case_id) on conflict(user_id) do update set claimed_at=now(),case_id=p_case_id;
 select coalesce(data,'{}'::jsonb) into pdata from player_data where user_id=uid for update;
 pdata:=jsonb_set(pdata,'{inventory}',coalesce(pdata->'inventory','[]'::jsonb)||jsonb_build_array(item),true);
 update player_data set data=pdata,updated_at=now() where user_id=uid;
 return jsonb_build_object('item',item,'claimed_at',now(),'next_at',now()+interval '24 hours');
end $$;

create or replace function public.get_my_player_status() returns jsonb language sql security definer set search_path=public as $$
 select jsonb_build_object('banned',exists(select 1 from player_bans where user_id=auth.uid()),'reason',(select reason from player_bans where user_id=auth.uid()),'rank',coalesce((select data->>'rank' from player_data where user_id=auth.uid()),'Новичок'),'prefix',coalesce((select data->>'prefix' from player_data where user_id=auth.uid()),''));
$$;

create or replace function public.admin_list_players() returns table(user_id uuid,email text,balance numeric,rank text,prefix text,banned boolean,updated_at timestamptz)
language plpgsql security definer set search_path=public as $$
begin
 if not exists(select 1 from user_roles where user_id=auth.uid() and role='admin') then raise exception 'Нет прав администратора'; end if;
 return query select p.user_id,p.email,coalesce((p.data->>'bal')::numeric,0),coalesce(p.data->>'rank','Новичок'),coalesce(p.data->>'prefix',''),exists(select 1 from player_bans b where b.user_id=p.user_id),p.updated_at from player_data p order by p.updated_at desc limit 300;
end $$;

create or replace function public.admin_manage_player(p_user_id uuid,p_action text,p_value text default '') returns jsonb
language plpgsql security definer set search_path=public as $$
declare pdata jsonb; amount numeric;
begin
 if not exists(select 1 from user_roles where user_id=auth.uid() and role='admin') then raise exception 'Нет прав администратора'; end if;
 select coalesce(data,'{}'::jsonb) into pdata from player_data where user_id=p_user_id for update;
 if not found then raise exception 'Профиль игрока не найден'; end if;
 if p_action='add_balance' then amount:=p_value::numeric; if amount<=0 or amount>100000000 then raise exception 'Некорректная сумма'; end if; pdata:=jsonb_set(pdata,'{bal}',to_jsonb(coalesce((pdata->>'bal')::numeric,0)+amount),true); update player_data set data=pdata,updated_at=now() where user_id=p_user_id;
 elsif p_action='set_rank' then if p_value not in ('Новичок','Прошаренный','Миллионер','VIP') then raise exception 'Неизвестный ранг'; end if; update player_data set data=jsonb_set(pdata,'{rank}',to_jsonb(p_value),true),updated_at=now() where user_id=p_user_id;
 elsif p_action='set_prefix' then if char_length(p_value)>20 then raise exception 'Префикс максимум 20 символов'; end if; update player_data set data=jsonb_set(pdata,'{prefix}',to_jsonb(p_value),true),updated_at=now() where user_id=p_user_id;
 elsif p_action='ban' then insert into player_bans(user_id,reason) values(p_user_id,left(p_value,200)) on conflict(user_id) do update set reason=excluded.reason,banned_at=now();
 elsif p_action='unban' then delete from player_bans where user_id=p_user_id;
 else raise exception 'Неизвестное действие'; end if;
 return jsonb_build_object('ok',true,'action',p_action);
end $$;

create or replace function public.list_public_players() returns table(user_id uuid,display_name text,virtual_balance numeric,rank text,prefix text,earned numeric,trades integer)
language sql security definer set search_path=public as $$
 select p.user_id,coalesce(nullif(split_part(p.email,'@',1),''),'Игрок'),coalesce((p.data->>'bal')::numeric,0),coalesce(p.data->>'rank','Новичок'),coalesce(p.data->>'prefix',''),coalesce((select sum((x->>'r')::numeric) from jsonb_array_elements(coalesce(p.data->'hist','[]'::jsonb)) x where (x->>'r') is not null),0),jsonb_array_length(coalesce(p.data->'hist','[]'::jsonb))::integer
 from player_data p where not exists(select 1 from player_bans b where b.user_id=p.user_id) order by coalesce((p.data->>'bal')::numeric,0) desc limit 100;
$$;

create or replace function public.read_global_chat() returns table(id bigint,user_id uuid,message text,created_at timestamptz,display_name text,rank text,prefix text)
language sql security definer set search_path=public as $$
 select c.id,c.user_id,c.message,c.created_at,coalesce(split_part(p.email,'@',1),'Игрок'),coalesce(p.data->>'rank','Новичок'),coalesce(p.data->>'prefix','') from global_chat c left join player_data p on p.user_id=c.user_id order by c.created_at desc limit 100;
$$;
revoke all on function public.admin_list_players() from public, anon;
revoke all on function public.admin_manage_player(uuid,text,text) from public, anon;
revoke all on function public.claim_daily_case(text) from public, anon;
grant execute on function public.admin_list_players() to authenticated;
grant execute on function public.admin_manage_player(uuid,text,text) to authenticated;
grant execute on function public.claim_daily_case(text) to authenticated;
grant execute on function public.get_my_player_status() to authenticated;
grant execute on function public.list_public_players() to authenticated;
grant execute on function public.read_global_chat() to authenticated;

create or replace function public.send_global_chat(p_message text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); clean text;
begin
 if uid is null then raise exception 'Войди в аккаунт'; end if;
 if exists(select 1 from player_bans where user_id=uid) then raise exception 'Аккаунт заблокирован'; end if;
 clean:=btrim(p_message);
 if clean='' or char_length(clean)>500 then raise exception 'Сообщение должно содержать от 1 до 500 символов'; end if;
 insert into global_chat(user_id,message) values(uid,clean);
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.send_global_chat(text) from public, anon;
grant execute on function public.send_global_chat(text) to authenticated;

-- Prevent ordinary users from assigning themselves privileged profile labels.
create or replace function public.protect_player_badges() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is not null and not exists(select 1 from user_roles where user_id=auth.uid() and role='admin') then
  if tg_op='INSERT' then
   new.data:=new.data-'rank'-'prefix';
  else
   new.data:=jsonb_set(new.data,'{rank}',coalesce(old.data->'rank','"Новичок"'::jsonb),true);
   new.data:=jsonb_set(new.data,'{prefix}',coalesce(old.data->'prefix','""'::jsonb),true);
  end if;
 end if;
 return new;
end $$;
drop trigger if exists protect_player_badges_trigger on public.player_data;
create trigger protect_player_badges_trigger before insert or update on public.player_data for each row execute function public.protect_player_badges();

drop policy if exists "player updates own data" on public.player_data;
create policy "player updates own data" on public.player_data for update to authenticated
using (auth.uid()=user_id and not exists(select 1 from public.player_bans b where b.user_id=auth.uid()))
with check (auth.uid()=user_id and not exists(select 1 from public.player_bans b where b.user_id=auth.uid()));

create or replace function public.is_player_banned(p_user_id uuid) returns boolean
language sql stable security definer set search_path=public as $$
 select exists(select 1 from player_bans where user_id=p_user_id);
$$;
revoke all on function public.is_player_banned(uuid) from public, anon;
grant execute on function public.is_player_banned(uuid) to authenticated;
drop policy if exists "player updates own data" on public.player_data;
create policy "player updates own data" on public.player_data for update to authenticated
using (auth.uid()=user_id and not public.is_player_banned(auth.uid()))
with check (auth.uid()=user_id and not public.is_player_banned(auth.uid()));
