-- Trade+ Community Chat hardening. Safe to re-run; does not delete chat history.
-- Run in Supabase SQL Editor after the existing base/features migrations.

create table if not exists public.global_chat (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  message text not null check (char_length(message) between 1 and 500),
  created_at timestamptz not null default now()
);

create index if not exists global_chat_created_idx
  on public.global_chat (created_at desc, id desc);

alter table public.global_chat enable row level security;

-- Keep reading available only to signed-in users; inserts are performed through RPC.
drop policy if exists "chat read signed in" on public.global_chat;
create policy "chat read signed in"
  on public.global_chat for select to authenticated using (true);
drop policy if exists "chat insert self" on public.global_chat;

create or replace function public.read_global_chat()
returns table (
  id bigint,
  user_id uuid,
  message text,
  created_at timestamptz,
  display_name text,
  rank text,
  prefix text
)
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $function$
begin
  if auth.uid() is null then
    raise exception 'Требуется авторизация';
  end if;

  return query
  select
    c.id,
    c.user_id,
    c.message,
    c.created_at,
    coalesce(nullif(split_part(p.email, '@', 1), ''), 'Игрок') as display_name,
    coalesce(p.data->>'rank', 'Новичок') as rank,
    coalesce(p.data->>'prefix', '') as prefix
  from public.global_chat as c
  left join public.player_data as p on p.user_id = c.user_id
  order by c.created_at desc, c.id desc
  limit 100;
end;
$function$;

create or replace function public.send_global_chat(p_message text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $function$
declare
  v_uid uuid := auth.uid();
  v_message text;
begin
  if v_uid is null then
    raise exception 'Войди в аккаунт';
  end if;

  if exists (
    select 1 from public.player_bans as b where b.user_id = v_uid
  ) then
    raise exception 'Аккаунт заблокирован';
  end if;

  v_message := btrim(coalesce(p_message, ''));
  if char_length(v_message) < 1 or char_length(v_message) > 500 then
    raise exception 'Сообщение должно содержать от 1 до 500 символов';
  end if;

  insert into public.global_chat (user_id, message)
  values (v_uid, v_message);

  return jsonb_build_object('ok', true);
end;
$function$;

revoke all on function public.read_global_chat() from public, anon;
revoke all on function public.send_global_chat(text) from public, anon;
grant execute on function public.read_global_chat() to authenticated;
grant execute on function public.send_global_chat(text) to authenticated;

-- No direct client inserts. RPC performs the authenticated-user check.
revoke insert, update, delete on public.global_chat from anon, authenticated;
grant select on public.global_chat to authenticated;


-- Enable INSERT notifications for Supabase Realtime when the standard publication exists.
-- Safe to re-run; does not alter or remove existing publication members.
do $realtime$
begin
  if exists (
    select 1 from pg_publication where pubname = 'supabase_realtime'
  ) and not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'global_chat'
  ) then
    execute 'alter publication supabase_realtime add table public.global_chat';
  end if;
end;
$realtime$;
