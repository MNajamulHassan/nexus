-- Task zones are now placed automatically when the match starts, sized to
-- the play area and the number of players. Hosts no longer draw them.

-- Picks up to p_count random task-zone circles (12 m radius) inside the play
-- area, clear of restricted zones and at least 40 m apart. Returns fewer when
-- the area is too small to fit them.
create or replace function public.task_zone_spots(
  p_playable geography,
  p_blocked geometry,
  p_count integer
)
returns setof geography
language plpgsql
volatile
set search_path = public
as $$
declare
  v_radius constant double precision := 12;
  v_spacing constant double precision := 40;
  v_allowed geometry;
  v_point geometry;
  v_picked geography[] := '{}';
begin
  if p_playable is null or coalesce(p_count, 0) < 1 then
    return;
  end if;

  -- Shrink by the radius so whole circles fit inside the play area.
  v_allowed := st_buffer(p_playable, -v_radius)::geometry;
  if p_blocked is not null then
    v_allowed := st_difference(
      v_allowed,
      st_buffer(p_blocked::geography, v_radius)::geometry
    );
  end if;
  v_allowed := st_collectionextract(v_allowed, 3);

  if v_allowed is null or st_isempty(v_allowed) then
    return;
  end if;

  for v_point in
    select (st_dump(st_generatepoints(v_allowed, 200))).geom
  loop
    continue when exists (
      select 1 from unnest(v_picked) as p
      where st_dwithin(p, v_point::geography, v_spacing)
    );
    v_picked := v_picked || v_point::geography;
    return next st_buffer(v_point::geography, v_radius, 'quad_segs=4');
    exit when cardinality(v_picked) >= p_count;
  end loop;
end;
$$;

revoke all on function public.task_zone_spots(geography, geometry, integer)
  from public, anon, authenticated;

create or replace function public.start_game(p_game_id uuid)
returns public.games
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_game public.games;
  v_seeker_id uuid;
  v_player_count integer;
  v_playable geography;
  v_blocked geometry;
  v_task_count integer;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_game from public.games where id = p_game_id for update;
  if v_game.id is null then
    raise exception 'Game not found';
  end if;

  if v_game.host_id <> v_user_id then
    raise exception 'Only the host can start the match';
  end if;

  if v_game.status not in ('CREATED', 'LOBBY') then
    raise exception 'Game already started';
  end if;

  select count(*) into v_player_count
  from public.game_players
  where game_id = p_game_id;

  if v_player_count < 2 then
    raise exception 'Need at least 2 players to start the match';
  end if;

  if v_game.seeker_mode = 'MANUAL' then
    if v_game.seeker_player_id is null or not exists (
      select 1 from public.game_players
      where game_id = p_game_id and player_id = v_game.seeker_player_id
    ) then
      raise exception 'Choose a seeker before starting';
    end if;
    v_seeker_id := v_game.seeker_player_id;
  else
    select player_id into v_seeker_id
    from public.game_players
    where game_id = p_game_id
    order by random()
    limit 1;
  end if;

  update public.game_players
  set role = case when player_id = v_seeker_id then 'SEEKER' else 'HIDER' end,
      status = 'ACTIVE'
  where game_id = p_game_id;

  -- Task zones are placed by the server, never drawn by the host: one per
  -- hider plus one, at most one per 5000 m2 of play area, and never more
  -- than 10.
  delete from public.game_zones where game_id = p_game_id and type = 'TASK';

  select geometry into v_playable
  from public.game_zones
  where game_id = p_game_id and type = 'PLAYABLE'
  limit 1;

  if v_playable is not null then
    select st_union(geometry::geometry) into v_blocked
    from public.game_zones
    where game_id = p_game_id and type = 'RESTRICTED';

    v_task_count := least(
      10,
      v_player_count,
      greatest(1, floor(st_area(v_playable) / 5000)::integer)
    );

    insert into public.game_zones (game_id, type, name, geometry)
    select p_game_id, 'TASK', 'Task ' || n, spot
    from public.task_zone_spots(v_playable, v_blocked, v_task_count)
      with ordinality as t(spot, n);
  end if;

  update public.games
  set status = 'HIDING_PHASE', started_at = now()
  where id = p_game_id
  returning * into v_game;

  insert into public.game_events (game_id, player_id, event_type, payload)
  values (p_game_id, v_seeker_id, 'GAME_STARTED', jsonb_build_object('seeker_id', v_seeker_id));

  return v_game;
end;
$$;

