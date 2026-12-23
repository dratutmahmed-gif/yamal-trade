-- Trade+ player_data repair. Apply once in Supabase SQL Editor after a database backup.
-- Demo profile persistence only. This does not process payments or real trading.
create table if not exists public.player_data (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text not null default '',
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.player_data
  add column if not exists email text not null default '',
  add column if not exists data jsonb not null default '{}'::jsonb,
  add column if not exists updated_at timestamptz not null default now();

alter table public.player_data enable row level security;
grant select, insert, update on public.player_data to authenticated;

drop policy if exists "player reads own data" on public.player_data;
create policy "player reads own data" on public.player_data
  for select to authenticated using (auth.uid() = user_id);

drop policy if exists "player creates own data" on public.player_data;
create policy "player creates own data" on public.player_data
  for insert to authenticated with check (auth.uid() = user_id);

drop policy if exists "player updates own data" on public.player_data;
create policy "player updates own data" on public.player_data
  for update to authenticated using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create index if not exists player_data_updated_at_idx on public.player_data(updated_at desc);
notify pgrst, 'reload schema';
