-- Trade+ community public identity: nicknames and uploaded avatars.
-- Safe to run more than once. Does not delete or rewrite balances/chat history.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('community-avatars', 'community-avatars', true, 2097152, array['image/png','image/jpeg','image/webp'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

-- Public read is limited to this dedicated avatar bucket.
drop policy if exists "Community avatars are publicly readable" on storage.objects;
create policy "Community avatars are publicly readable"
on storage.objects for select to public
using (bucket_id = 'community-avatars');

drop policy if exists "Users upload their own community avatar" on storage.objects;
create policy "Users upload their own community avatar"
on storage.objects for insert to authenticated
with check (bucket_id = 'community-avatars' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "Users update their own community avatar" on storage.objects;
create policy "Users update their own community avatar"
on storage.objects for update to authenticated
using (bucket_id = 'community-avatars' and (storage.foldername(name))[1] = auth.uid()::text)
with check (bucket_id = 'community-avatars' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "Users delete their own community avatar" on storage.objects;
create policy "Users delete their own community avatar"
on storage.objects for delete to authenticated
using (bucket_id = 'community-avatars' and (storage.foldername(name))[1] = auth.uid()::text);

create or replace function public.get_my_community_profile()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $function$
declare v_uid uuid := auth.uid(); v_data jsonb;
begin
  if v_uid is null then raise exception 'Требуется авторизация'; end if;
  select coalesce(pd.data, '{}'::jsonb) into v_data
  from public.player_data pd where pd.user_id = v_uid;
  return jsonb_build_object(
    'nickname', coalesce(nullif(v_data->>'nickname',''), nullif(v_data->>'username',''), 'Игрок'),
    'avatar_path', nullif(v_data->>'avatar_path','')
  );
end;
$function$;

create or replace function public.save_my_community_profile(p_nickname text, p_avatar_path text default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $function$
declare
  v_uid uuid := auth.uid();
  v_nickname text := btrim(coalesce(p_nickname,''));
  v_email text;
  v_path text := nullif(btrim(coalesce(p_avatar_path,'')), '');
begin
  if v_uid is null then raise exception 'Требуется авторизация'; end if;
  if char_length(v_nickname) < 3 or char_length(v_nickname) > 24
     or v_nickname !~ '^[[:alnum:]_ .-]+$' then
    raise exception 'Никнейм должен содержать 3–24 допустимых символа';
  end if;
  if v_path is not null and (v_path !~ ('^' || v_uid::text || '/avatar\.(png|jpg|webp)$')) then
    raise exception 'Недопустимый путь аватара';
  end if;
  if exists (
    select 1 from public.player_data pd
    where pd.user_id <> v_uid
      and lower(coalesce(nullif(pd.data->>'nickname',''), nullif(pd.data->>'username',''), '')) = lower(v_nickname)
  ) then raise exception 'Этот никнейм уже занят'; end if;

  select u.email into v_email from auth.users u where u.id = v_uid;
  insert into public.player_data as existing(user_id, email, data, updated_at)
  values (v_uid, coalesce(v_email,''), jsonb_build_object('nickname',v_nickname,'avatar_path',v_path), now())
  on conflict (user_id) do update
  set data = existing.data || jsonb_build_object('nickname',v_nickname,'avatar_path',v_path),
      email = coalesce(excluded.email, existing.email),
      updated_at = now();

  return jsonb_build_object('nickname',v_nickname,'avatar_path',v_path);
end;
$function$;

create or replace function public.read_global_chat_with_profiles()
returns table(id bigint,user_id uuid,message text,created_at timestamptz,display_name text,rank text,prefix text,avatar_path text)
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $function$
begin
  if auth.uid() is null then raise exception 'Требуется авторизация'; end if;
  return query
  select c.id,c.user_id,c.message,c.created_at,
    coalesce(nullif(p.data->>'nickname',''),nullif(p.data->>'username',''),'Игрок'),
    coalesce(p.data->>'rank','Новичок'),coalesce(p.data->>'prefix',''),nullif(p.data->>'avatar_path','')
  from public.global_chat c
  left join public.player_data p on p.user_id=c.user_id
  order by c.created_at desc,c.id desc limit 100;
end;
$function$;

create or replace function public.list_public_players_with_profiles()
returns table(user_id uuid,display_name text,virtual_balance numeric,rank text,prefix text,earned numeric,trades integer,avatar_path text)
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $function$
begin
  if auth.uid() is null then raise exception 'Требуется авторизация'; end if;
  return query
  select p.user_id,
    coalesce(nullif(p.data->>'nickname',''),nullif(p.data->>'username',''),'Игрок'),
    coalesce((p.data->>'bal')::numeric,0),coalesce(p.data->>'rank','Новичок'),
    coalesce(p.data->>'prefix',''),
    coalesce((select sum((x->>'r')::numeric) from jsonb_array_elements(coalesce(p.data->'hist','[]'::jsonb)) x where (x->>'r') is not null),0),
    jsonb_array_length(coalesce(p.data->'hist','[]'::jsonb))::integer,
    nullif(p.data->>'avatar_path','')
  from public.player_data p
  where not exists(select 1 from public.player_bans b where b.user_id=p.user_id)
  order by coalesce((p.data->>'bal')::numeric,0) desc limit 100;
end;
$function$;

revoke all on function public.get_my_community_profile() from public, anon;
revoke all on function public.save_my_community_profile(text,text) from public, anon;
revoke all on function public.read_global_chat_with_profiles() from public, anon;
revoke all on function public.list_public_players_with_profiles() from public, anon;
grant execute on function public.get_my_community_profile() to authenticated;
grant execute on function public.save_my_community_profile(text,text) to authenticated;
grant execute on function public.read_global_chat_with_profiles() to authenticated;
grant execute on function public.list_public_players_with_profiles() to authenticated;

-- Use nicknames (never email local-parts) in support community views as well.
create or replace function public.list_support_tickets()
returns table(ticket_id bigint,owner_id uuid,owner_name text,subject text,status text,created_at timestamptz,updated_at timestamptz,last_message text)
language plpgsql security definer set search_path=pg_catalog,public,auth as $function$
declare uid uuid := auth.uid(); actor_role text;
begin
  if uid is null then raise exception 'Войди в аккаунт'; end if;
  actor_role := public.get_user_role(uid);
  return query
  select t.id,t.user_id,
    coalesce(nullif(pd.data->>'nickname',''),nullif(pd.data->>'username',''),'Игрок'),
    t.subject,t.status,t.created_at,t.updated_at,
    coalesce((select r.message from public.support_replies r where r.ticket_id=t.id order by r.created_at desc limit 1),'')
  from public.support_tickets t
  left join public.player_data pd on pd.user_id=t.user_id
  where t.user_id=uid or actor_role in ('dev','admin','helper')
  order by case when t.status='open' then 0 else 1 end,t.updated_at desc limit 100;
end;
$function$;

create or replace function public.read_support_replies(p_ticket_id bigint)
returns table(reply_id bigint,user_id uuid,display_name text,message text,staff_reply boolean,created_at timestamptz)
language plpgsql security definer set search_path=pg_catalog,public,auth as $function$
declare uid uuid := auth.uid(); actor_role text;
begin
  if uid is null then raise exception 'Войди в аккаунт'; end if;
  actor_role := public.get_user_role(uid);
  if not exists(select 1 from public.support_tickets t where t.id=p_ticket_id and (t.user_id=uid or actor_role in ('dev','admin','helper'))) then
    raise exception 'Обращение не найдено или нет доступа';
  end if;
  return query
  select r.id,r.user_id,coalesce(nullif(pd.data->>'nickname',''),nullif(pd.data->>'username',''),'Игрок'),r.message,r.staff_reply,r.created_at
  from public.support_replies r left join public.player_data pd on pd.user_id=r.user_id
  where r.ticket_id=p_ticket_id order by r.created_at;
end;
$function$;


-- Ensure PostgREST can expose the RPC functions to authenticated clients.
grant usage on schema public to authenticated;
notify pgrst, 'reload schema';
