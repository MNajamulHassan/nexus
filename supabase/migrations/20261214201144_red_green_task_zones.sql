-- Red and green task zones, and a task win for hiders.
--
-- * Red zones are seen by everyone; green zones only by hiders. A match has
--   one more red zone than seekers, so one seeker can't guard them all.
-- * A finished zone is done for the whole team and disappears from the map.
-- * Hiders win when the team has finished games.tasks_required zones,
--   including at least one red one.
-- * Zones are kept reachable: at least 40% of a zone must be outside the
--   building outlines the host's map supplied, so a zone on a building
--   always reaches open ground.

alter table public.games
  add column if not exists tasks_required integer,
  add column if not exists building_footprints geography;

alter table public.game_zones
  add column if not exists completed_at timestamptz,
  add column if not exists completed_by uuid references public.profiles(id) on delete set null;

-- Seekers must not read green zones straight from the table either.
drop policy if exists game_zones_select_same_game on public.game_zones;
create policy game_zones_select_same_game on public.game_zones
  for select using (
    (public.is_game_member(game_id) or public.is_game_host(game_id))
    and (
      type <> 'TASK'
      or rules ->> 'color' = 'red'
      or exists (
        select 1 from public.game_players gp
        where gp.game_id = game_zones.game_id
          and gp.player_id = auth.uid()
          and gp.role = 'HIDER'
      )
    )
  );

-- BUILDING entries are not zones: they are merged into
-- games.building_footprints and only used to place task zones.
create or replace function public.replace_game_zones(p_game_id uuid, p_zones jsonb)
returns setof public.game_zones
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_status text;
  v_host_id uuid;
  v_zone jsonb;
  v_type text;
  v_playable geography;
  v_geom geography;
  v_building geometry;
  v_buildings geometry[] := '{}';
  v_playable_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  select status, host_id into v_status, v_host_id
  from public.games where id = p_game_id;

  if v_host_id is null then
    raise exception 'Game not found';
  end if;
  if v_host_id <> v_user_id then
    raise exception 'Only the host can set zones';
  end if;
  if v_status not in ('CREATED', 'LOBBY') then
    raise exception 'Zones can only be changed before the match starts';
  end if;
  if p_zones is null or jsonb_typeof(p_zones) <> 'array' then
    raise exception 'zones must be a JSON array';
  end if;

  delete from public.game_zones where game_id = p_game_id;

  for v_zone in select value from jsonb_array_elements(p_zones)
  loop
    v_type := v_zone ->> 'type';

    if v_type is null then
      raise exception 'Each zone needs a type';
    end if;

    if coalesce(v_zone -> 'geometry' ->> 'type', '') <> 'Polygon' then
      raise exception 'Zone geometry must be a GeoJSON Polygon';
    end if;

    if v_type = 'BUILDING' then
      -- Map data can be messy; repair it or skip it, never fail the save.
      begin
        v_building := st_collectionextract(st_makevalid(
          st_setsrid(st_geomfromgeojson((v_zone -> 'geometry')::text), 4326)), 3);
        if v_building is not null and not st_isempty(v_building) then
          v_buildings := v_buildings || v_building;
        end if;
      exception when others then
        null;
      end;
      continue;
    end if;

    begin
      v_geom := st_setsrid(st_geomfromgeojson((v_zone -> 'geometry')::text), 4326)::geography;
    exception when others then
      raise exception 'Invalid zone geometry';
    end;

    if not st_isvalid(v_geom::geometry) then
      raise exception 'Zone geometry is not a valid polygon';
    end if;

    if v_type = 'PLAYABLE' then
      v_playable_count := v_playable_count + 1;
      v_playable := v_geom;
    end if;

    insert into public.game_zones (game_id, type, name, geometry, rules)
    values (p_game_id, v_type, v_zone ->> 'name', v_geom,
      coalesce(v_zone -> 'rules', '{}'::jsonb));
  end loop;

  if v_playable_count <> 1 then
    raise exception 'Exactly one PLAYABLE zone is required';
  end if;

  if exists (
    select 1 from public.game_zones z
    where z.game_id = p_game_id and z.type in ('RESTRICTED', 'TASK')
      and not st_covers(v_playable, z.geometry)
  ) then
    raise exception 'Restricted and task zones must sit inside the playable area';
  end if;

  if (select count(*) from public.game_zones z
      where z.game_id = p_game_id and z.type = 'TASK') > 10 then
    raise exception 'A match can have at most 10 task zones';
  end if;

  update public.games
  set building_footprints = case when cardinality(v_buildings) = 0 then null
    else st_intersection(st_union(v_buildings), v_playable::geometry)::geography end
  where id = p_game_id;

  return query select * from public.game_zones where game_id = p_game_id;
end;
$$;

drop function if exists public.task_zone_spots(geography, geometry, integer);

-- Up to p_count 12 m circles inside the play area, clear of restricted
-- zones, 40 m apart, each with at least 40% of its area off buildings.
-- shortcut: a zone half on open ground inside a closed courtyard still
-- passes; add a check against the street network if that shows up.
create or replace function public.task_zone_spots(
  p_playable geography,
  p_blocked geometry,
  p_buildings geography,
  p_count integer
)
returns setof geography
language plpgsql
set search_path = public
as $$
declare
  v_radius constant double precision := 12;
  v_spacing constant double precision := 40;
  v_open_share constant double precision := 0.4;
  v_allowed geometry;
  v_point geometry;
  v_circle geography;
  v_picked geography[] := '{}';
begin
  if p_playable is null or coalesce(p_count, 0) < 1 then
    return;
  end if;

  v_allowed := st_buffer(p_playable, -v_radius)::geometry;
  if p_blocked is not null then
    v_allowed := st_difference(v_allowed, st_buffer(p_blocked::geography, v_radius)::geometry);
  end if;
  v_allowed := st_collectionextract(v_allowed, 3);

  if v_allowed is null or st_isempty(v_allowed) then
    return;
  end if;

  for v_point in
    select (st_dump(st_generatepoints(v_allowed, 400))).geom
  loop
    continue when exists (
      select 1 from unnest(v_picked) as p
      where st_dwithin(p, v_point::geography, v_spacing)
    );
    v_circle := st_buffer(v_point::geography, v_radius, 'quad_segs=4');
    continue when p_buildings is not null
      and st_intersects(v_circle, p_buildings)
      and st_area(st_difference(v_circle::geometry, p_buildings::geometry)::geography)
        < v_open_share * st_area(v_circle);
    v_picked := v_picked || v_point::geography;
    return next v_circle;
    exit when cardinality(v_picked) >= p_count;
  end loop;
end;
$$;

revoke execute on function public.task_zone_spots(geography, geometry, geography, integer)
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
  v_red integer;
  v_required integer;
  v_placed integer := 0;
  v_greens integer;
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

  select count(*) into v_player_count from public.game_players where game_id = p_game_id;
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
    select player_id into v_seeker_id from public.game_players
    where game_id = p_game_id order by random() limit 1;
  end if;

  update public.game_players
  set role = case when player_id = v_seeker_id then 'SEEKER' else 'HIDER' end,
      status = 'ACTIVE'
  where game_id = p_game_id;

  -- One seeker at the start, so 2 red zones. Hiders need one task more than
  -- there are hiders (at most 8), one of them red; there is one green zone
  -- per required task, so they can always skip a red the seeker guards.
  -- Small areas get fewer zones (one per 3000 m2), reds placed first.
  delete from public.game_zones where game_id = p_game_id and type = 'TASK';

  select geometry into v_playable from public.game_zones
  where game_id = p_game_id and type = 'PLAYABLE' limit 1;

  v_red := 2;
  v_required := least(8, v_player_count);  -- hiders + 1

  if v_playable is not null then
    select st_union(geometry::geometry) into v_blocked
    from public.game_zones where game_id = p_game_id and type = 'RESTRICTED';

    insert into public.game_zones (game_id, type, name, geometry, rules)
    select p_game_id, 'TASK',
      case when n <= v_red then 'Red ' || n else 'Green ' || (n - v_red) end,
      spot,
      jsonb_build_object('color', case when n <= v_red then 'red' else 'green' end)
    from public.task_zone_spots(
      v_playable, v_blocked, v_game.building_footprints,
      least(v_red + v_required, greatest(1, floor(st_area(v_playable) / 3000)::integer))
    ) with ordinality as t(spot, n);
    get diagnostics v_placed = row_count;
  end if;

  v_greens := greatest(0, v_placed - v_red);
  -- Never ask for more than one red plus every green that fit.
  v_required := case when v_placed = 0 then null
    else least(v_required, v_greens + 1) end;

  update public.games
  set status = 'HIDING_PHASE', started_at = now(), tasks_required = v_required
  where id = p_game_id
  returning * into v_game;

  insert into public.game_events (game_id, player_id, event_type, payload)
  values (p_game_id, v_seeker_id, 'GAME_STARTED', jsonb_build_object('seeker_id', v_seeker_id));

  return v_game;
end;
$$;

drop function if exists public.fetch_game_zones(uuid);

-- Finished task zones are gone; green ones only go to hiders.
create function public.fetch_game_zones(p_game_id uuid)
returns table (id uuid, type text, name text, geojson text, color text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_is_hider boolean;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;
  if not (public.is_game_member(p_game_id) or public.is_game_host(p_game_id)) then
    raise exception 'Not a member of this game';
  end if;

  select exists (
    select 1 from public.game_players
    where game_id = p_game_id and player_id = v_user_id and role = 'HIDER'
  ) into v_is_hider;

  return query
  select z.id, z.type, z.name, st_asgeojson(z.geometry), z.rules ->> 'color'
  from public.game_zones z
  where z.game_id = p_game_id
    and (z.type <> 'TASK' or (
      z.completed_at is null
      and (v_is_hider or z.rules ->> 'color' = 'red')
    ));
end;
$$;

revoke execute on function public.fetch_game_zones(uuid) from public, anon;
grant execute on function public.fetch_game_zones(uuid) to authenticated;

create or replace function public.task_zone_check(p_game_id uuid, p_zone_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_status text;
  v_zone public.game_zones;
  v_loc public.player_locations;
begin
  if v_user_id is null then
    return 'Not authenticated';
  end if;

  select status into v_status from public.games where id = p_game_id;
  if v_status is distinct from 'ACTIVE' then
    return 'Tasks open once the hunt starts';
  end if;

  if not exists (
    select 1 from public.game_players
    where game_id = p_game_id and player_id = v_user_id
      and role = 'HIDER' and status = 'ACTIVE'
  ) then
    return 'Only active hiders can do tasks';
  end if;

  select * into v_zone from public.game_zones
  where id = p_zone_id and game_id = p_game_id and type = 'TASK';
  if v_zone.id is null then
    return 'That task zone does not exist';
  end if;
  if v_zone.completed_at is not null then
    return 'Someone already finished this task';
  end if;

  select * into v_loc from public.player_locations
  where game_id = p_game_id and player_id = v_user_id;
  if v_loc.player_id is null or v_loc.server_received_at < now() - interval '30 seconds' then
    return 'Your location is too old. Wait for a GPS fix and try again';
  end if;

  if not st_dwithin(v_zone.geometry, v_loc.location, least(v_loc.accuracy_meters, 20)) then
    return 'You need to be inside the task zone';
  end if;

  return null;
end;
$$;

create or replace function public.start_task(p_game_id uuid, p_zone_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_error text;
begin
  v_error := public.task_zone_check(p_game_id, p_zone_id);
  if v_error is not null then
    return jsonb_build_object('error', v_error);
  end if;

  insert into public.game_task_runs (zone_id, player_id, game_id, started_at)
  values (p_zone_id, v_user_id, p_game_id, now())
  on conflict (zone_id, player_id) do update set started_at = excluded.started_at,
    completed_at = null;

  return jsonb_build_object('hold_seconds', 20);
end;
$$;

create or replace function public.complete_task(p_game_id uuid, p_zone_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_error text;
  v_game public.games;
  v_run public.game_task_runs;
  v_zone public.game_zones;
  v_done integer;
  v_red_done integer;
begin
  -- Lock the match first so two hiders finishing at once are counted once.
  select * into v_game from public.games where id = p_game_id for update;

  v_error := public.task_zone_check(p_game_id, p_zone_id);
  if v_error is not null then
    return jsonb_build_object('error', v_error);
  end if;

  select * into v_run from public.game_task_runs
  where zone_id = p_zone_id and player_id = v_user_id;
  if v_run.zone_id is null then
    return jsonb_build_object('error', 'Start the task first');
  end if;
  -- shortcut: only the start and end positions are checked, not every fix
  -- in between; add a mid-hold check if players start walking out and back.
  if now() - v_run.started_at < interval '20 seconds' then
    return jsonb_build_object('error', 'Keep holding the zone a little longer');
  end if;

  update public.game_task_runs set completed_at = now()
  where zone_id = p_zone_id and player_id = v_user_id;

  update public.game_zones set completed_at = now(), completed_by = v_user_id
  where id = p_zone_id
  returning * into v_zone;

  select count(*), count(*) filter (where rules ->> 'color' = 'red')
  into v_done, v_red_done
  from public.game_zones
  where game_id = p_game_id and type = 'TASK' and completed_at is not null;

  insert into public.game_events (game_id, player_id, event_type, payload)
  values (p_game_id, v_user_id, 'TASK_COMPLETED', jsonb_build_object(
    'zone_id', p_zone_id,
    'zone_name', v_zone.name,
    'color', v_zone.rules ->> 'color',
    'done', v_done,
    'red_done', v_red_done,
    'required', v_game.tasks_required));

  if v_game.tasks_required is not null
    and v_done >= v_game.tasks_required and v_red_done >= 1 then
    update public.games set status = 'FINISHED', ended_at = now()
    where id = p_game_id;
    insert into public.game_events (game_id, event_type, payload)
    values (p_game_id, 'GAME_FINISHED', jsonb_build_object('reason', 'tasks_done'));
  end if;

  return jsonb_build_object('ok', true);
end;
$$;
