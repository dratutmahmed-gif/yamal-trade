-- Trade+ compatibility patch for existing Supabase projects.
-- Run this file in Supabase SQL Editor if get_chat_profiles reports
-- that public.profiles.display_name does not exist.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Трейдер',
  rank text not null default 'Новичок',
  prefix text not null default '',
  is_banned boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.profiles
  add column if not exists display_name text not null default 'Трейдер',
  add column if not exists rank text not null default 'Новичок',
  add column if not exists prefix text not null default '',
  add column if not exists is_banned boolean not null default false,
  add column if not exists created_at timestamptz not null default now(),
  add column if not exists updated_at timestamptz not null default now();

update public.profiles p
set display_name = coalesce(
  nullif(p.display_name, ''),
  nullif(u.raw_user_meta_data->>'display_name', ''),
  nullif(split_part(coalesce(u.email, ''), '@', 1), ''),
  'Трейдер'
)
from auth.users u
where u.id = p.id;

create or replace function public.get_chat_profiles(p_ids uuid[])
returns table(id uuid, display_name text, rank text, prefix text)
language sql
stable
security definer
set search_path = public, auth
as $$
  select p.id, p.display_name, p.rank, p.prefix
  from public.profiles p
  where p.id = any(coalesce(p_ids, '{}'::uuid[]))
    and auth.uid() is not null
    and coalesce(array_length(p_ids, 1), 0) <= 80;
$$;

revoke all on function public.get_chat_profiles(uuid[]) from public, anon;
grant execute on function public.get_chat_profiles(uuid[]) to authenticated;
