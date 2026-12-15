-- Task variety: each task zone is a 'hold' (stay 20 s), 'wires' or 'sort'
-- minigame (solve it on the phone while standing in the zone, at least 6 s).

create or replace function public.task_hold_seconds(p_kind text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case when coalesce(p_kind, 'hold') = 'hold' then 20 else 6 end;
$$;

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
      jsonb_build_object('color', case when n <= v_red then 'red' else 'green' end,
        -- Mix the task types: hold the zone, connect wires, sort colours.
        'kind', (array['wires', 'hold', 'sort'])[(n % 3)::integer + 1])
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

create function public.fetch_game_zones(p_game_id uuid)
returns table (id uuid, type text, name text, geojson text, color text, kind text)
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
  select z.id, z.type, z.name, st_asgeojson(z.geometry), z.rules ->> 'color',
    coalesce(z.rules ->> 'kind', 'hold')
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

create or replace function public.start_task(p_game_id uuid, p_zone_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_error text;
  v_kind text;
begin
  v_error := public.task_zone_check(p_game_id, p_zone_id);
  if v_error is not null then
    return jsonb_build_object('error', v_error);
  end if;

  insert into public.game_task_runs (zone_id, player_id, game_id, started_at)
  values (p_zone_id, v_user_id, p_game_id, now())
  on conflict (zone_id, player_id) do update set started_at = excluded.started_at,
    completed_at = null;

  select coalesce(rules ->> 'kind', 'hold') into v_kind
  from public.game_zones where id = p_zone_id;

  -- Minigames take their own time to solve, so they need less standing still.
  return jsonb_build_object('kind', v_kind,
    'hold_seconds', public.task_hold_seconds(v_kind));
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

  select * into v_zone from public.game_zones where id = p_zone_id;

  select * into v_run from public.game_task_runs
  where zone_id = p_zone_id and player_id = v_user_id;
  if v_run.zone_id is null then
    return jsonb_build_object('error', 'Start the task first');
  end if;
  -- shortcut: only the start and end positions are checked, not every fix
  -- in between; add a mid-hold check if players start walking out and back.
  if now() - v_run.started_at
      < make_interval(secs => public.task_hold_seconds(v_zone.rules ->> 'kind')) then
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
