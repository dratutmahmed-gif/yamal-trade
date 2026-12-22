-- Trade+ Admin PRO: repair search RPC result typing.
-- Safe additive repair: no user rows are deleted or modified. Run after the existing
-- Trade+ setup/features/admin migrations and after taking a Supabase backup.

-- PostgreSQL cannot change a RETURNS TABLE row type with CREATE OR REPLACE.
-- Drop only this RPC signature, then recreate it with explicit output casts.
drop function if exists public.tradeplus_admin_search_users_v2(text, integer, integer);

create function public.tradeplus_admin_search_users_v2(
  p_query text default '',
  p_limit integer default 25,
  p_offset integer default 0
)
returns table(
  user_id uuid,
  email text,
  username text,
  balance numeric,
  rank text,
  prefix text,
  banned boolean,
  role text,
  registered_at timestamptz,
  updated_at timestamptz,
  total_count bigint
)
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_query text := lower(regexp_replace(btrim(coalesce(p_query, '')), '\s+', ' ', 'g'));
  v_limit integer := greatest(1, least(coalesce(p_limit, 25), 100));
  v_offset integer := greatest(0, coalesce(p_offset, 0));
begin
  if auth.uid() is null then
    raise exception 'Требуется авторизация';
  end if;
  if not public.tradeplus_is_admin() then
    raise exception 'Нет прав администратора';
  end if;
  if char_length(v_query) < 2 then
    raise exception 'Введите минимум 2 символа для поиска';
  end if;

  return query
  with matched as (
    select
      u.id as uid,
      coalesce(u.email, p.email, '')::text as mail,
      coalesce(
        nullif(p.data->>'nickname', ''),
        nullif(p.data->>'username', ''),
        nullif(p.data->>'display_name', ''),
        split_part(coalesce(u.email, p.email, ''), '@', 1),
        'Игрок'
      )::text as uname,
      case
        when coalesce(p.data->>'bal', '') ~ '^-?[0-9]+([.][0-9]+)?$'
          then (p.data->>'bal')::numeric
        else 0::numeric
      end as bal,
      coalesce(p.data->>'rank', 'Новичок')::text as player_rank,
      coalesce(p.data->>'prefix', '')::text as player_prefix,
      exists (
        select 1 from public.player_bans b where b.user_id = u.id
      ) as is_banned,
      coalesce(public.get_user_role(u.id)::text, 'user')::text as user_role,
      u.created_at as registered,
      p.updated_at as changed
    from auth.users u
    left join public.player_data p on p.user_id = u.id
    where
      u.id::text ilike v_query || '%'
      or position(v_query in lower(coalesce(u.email, p.email, ''))) > 0
      or position(v_query in lower(coalesce(p.data->>'nickname', ''))) > 0
      or position(v_query in lower(coalesce(p.data->>'username', ''))) > 0
      or position(v_query in lower(coalesce(p.data->>'display_name', ''))) > 0
  ),
  counted as (
    select m.*, count(*) over()::bigint as n from matched m
  )
  select
    c.uid::uuid,
    c.mail::text,
    c.uname::text,
    c.bal::numeric,
    c.player_rank::text,
    c.player_prefix::text,
    c.is_banned::boolean,
    c.user_role::text,
    c.registered::timestamptz,
    c.changed::timestamptz,
    c.n::bigint
  from counted c
  order by c.registered desc nulls last, c.uid
  limit v_limit offset v_offset;
end;
$function$;

revoke all on function public.tradeplus_admin_search_users_v2(text, integer, integer) from public, anon;
grant execute on function public.tradeplus_admin_search_users_v2(text, integer, integer) to authenticated;

-- Confirm the function's declared return columns without exposing user data.
select
  p.proname,
  pg_get_function_result(p.oid) as result_type
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'tradeplus_admin_search_users_v2';
