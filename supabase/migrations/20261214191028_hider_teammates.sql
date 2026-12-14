-- Hiders see the other hiders still in the game as dots on their map.
-- Only a hider who is still in play gets these positions; seekers and
-- caught players get nothing, so this can't be used to find hiders.
create or replace function public.fetch_hider_teammates(p_game_id uuid)
returns table (
  player_id uuid,
  latitude double precision,
  longitude double precision
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  if not exists (
    select 1
    from public.game_players gp
    join public.games g on g.id = gp.game_id
    where gp.game_id = p_game_id
      and gp.player_id = v_user_id
      and gp.role = 'HIDER'
      and gp.status <> 'ELIMINATED'
      and g.status in ('HIDING_PHASE', 'ACTIVE')
  ) then
    return;
  end if;

  return query
  select gp.player_id, pl.latitude, pl.longitude
  from public.game_players gp
  join public.player_locations pl
    on pl.game_id = gp.game_id and pl.player_id = gp.player_id
  where gp.game_id = p_game_id
    and gp.player_id <> v_user_id
    and gp.role = 'HIDER'
    and gp.status <> 'ELIMINATED'
    and pl.server_received_at >= now() - interval '30 seconds';
end;
$$;

revoke execute on function public.fetch_hider_teammates(uuid) from public, anon;
grant execute on function public.fetch_hider_teammates(uuid) to authenticated;
