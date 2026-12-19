-- Trade+ cloud player data + admin access
create table if not exists public.player_data (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
create table if not exists public.user_roles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('admin','dev','helper'))
);
alter table public.player_data enable row level security;
alter table public.user_roles enable row level security;

drop policy if exists "player reads own data" on public.player_data;
create policy "player reads own data" on public.player_data for select to authenticated
using (auth.uid() = user_id);
drop policy if exists "player creates own data" on public.player_data;
create policy "player creates own data" on public.player_data for insert to authenticated
with check (auth.uid() = user_id);
drop policy if exists "player updates own data" on public.player_data;
create policy "player updates own data" on public.player_data for update to authenticated
using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "admins read all player data" on public.player_data;
create policy "admins read all player data" on public.player_data for select to authenticated
using (exists(select 1 from public.user_roles r where r.user_id = auth.uid() and r.role = 'admin'));
drop policy if exists "admins update all player data" on public.player_data;
create policy "admins update all player data" on public.player_data for update to authenticated
using (exists(select 1 from public.user_roles r where r.user_id = auth.uid() and r.role = 'admin'))
with check (exists(select 1 from public.user_roles r where r.user_id = auth.uid() and r.role = 'admin'));

drop policy if exists "users can read own role" on public.user_roles;
create policy "users can read own role" on public.user_roles for select to authenticated
using (auth.uid() = user_id);

-- Run this AFTER lncvsergej@gmail.com has registered and confirmed their account:
insert into public.user_roles(user_id, role)
select id, 'admin' from auth.users
where lower(email) = lower('lncvsergej@gmail.com')
on conflict (user_id) do update set role = 'admin';

-- Important: this is a virtual demo profile. Do not use it for real-money balances.
-- The client can update its own JSON profile. For a competitive/public game economy,
-- move all balance-changing operations to trusted Edge Functions with server validation.

-- daily gifts and inventory are stored inside player_data.data JSONB.
-- Keep player_data RLS enabled; never expose service_role keys in browser code.
