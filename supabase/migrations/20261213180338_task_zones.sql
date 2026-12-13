-- Task zones: host-drawn areas a hider must hold for TASK_HOLD_SECONDS.
--
-- Flow: hider stands in a TASK zone -> start_task (server checks they are
-- inside) -> stays put -> complete_task (server checks they are still
-- inside and the hold time really passed) -> public TASK_COMPLETED event
-- that every client polls to alert seekers.
--
-- Starts live in game_task_runs, which clients cannot read: a TASK_STARTED
-- row in the public game_events feed would tell seekers where a hider is
-- standing right now.

-- (a) Allow the TASK zone type.
alter table public.game_zones drop constraint game_zones_type_check;
alter table public.game_zones add constraint game_zones_type_check check (
  type in ('PLAYABLE', 'RESTRICTED', 'START', 'SAFE', 'TASK')
);

-- (b) Task zones must sit inside the playable area too; cap at 10.
create or replace function public.replace_game_zones(
  p_game_id uuid,
  p_zones jsonb
)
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
  v_playable_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  select status, host_id
  into v_status, v_host_id
  from public.games
  where id = p_game_id;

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

  delete from public.game_zones
  where game_id = p_game_id;

  for v_zone in select value from jsonb_array_elements(p_zones)
  loop
    v_type := v_zone ->> 'type';

    if v_type is null then
      raise exception 'Each zone needs a type';
    end if;

    if coalesce(v_zone -> 'geometry' ->> 'type', '') <> 'Polygon' then
      raise exception 'Zone geometry must be a GeoJSON Polygon';
    end if;

    begin
      v_geom := st_setsrid(
        st_geomfromgeojson((v_zone -> 'geometry')::text),
        4326
      )::geography;
    exception
      when others then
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
    values (
      p_game_id,
      v_type,
      v_zone ->> 'name',
      v_geom,
      coalesce(v_zone -> 'rules', '{}'::jsonb)
    );
  end loop;

  if v_playable_count <> 1 then
    raise exception 'Exactly one PLAYABLE zone is required';
  end if;

  if exists (
    select 1
    from public.game_zones z
    where z.game_id = p_game_id
      and z.type in ('RESTRICTED', 'TASK')
      and not st_covers(v_playable, z.geometry)
  ) then
    raise exception 'Restricted and task zones must sit inside the playable area';
  end if;

  if (select count(*) from public.game_zones z
      where z.game_id = p_game_id and z.type = 'TASK') > 10 then
    raise exception 'A match can have at most 10 task zones';
  end if;

  return query
  select *
  from public.game_zones
  where game_id = p_game_id;
end;
$$;

-- (c) Private per-hider task progress. RLS on with no policies: only the
-- SECURITY DEFINER functions below touch it.
create table public.game_task_runs (
  zone_id uuid not null references public.game_zones (id) on delete cascade,
  player_id uuid not null references public.profiles (id) on delete cascade,
  game_id uuid not null references public.games (id) on delete cascade,
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  primary key (zone_id, player_id)
);

create index game_task_runs_game_idx on public.game_task_runs (game_id);

revoke all on table public.game_task_runs from public, anon, authenticated;
alter table public.game_task_runs enable row level security;
alter table public.game_task_runs force row level security;

-- (d) Shared checks: caller is an active hider in an active match, the zone
-- is a TASK zone of this match, and the caller's fresh fix is inside it
-- (allowing up to 20 m of GPS error, as the catch radius does).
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

revoke all on function public.task_zone_check(uuid, uuid) from public, anon, authenticated;

-- (e) start_task: (re)starts the hold timer. Returns
-- {"hold_seconds": n} or {"error": "..."}.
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

  if exists (
    select 1 from public.game_task_runs
    where zone_id = p_zone_id and player_id = v_user_id and completed_at is not null
  ) then
    return jsonb_build_object('error', 'You already finished this task');
  end if;

  insert into public.game_task_runs (zone_id, player_id, game_id, started_at)
  values (p_zone_id, v_user_id, p_game_id, now())
  on conflict (zone_id, player_id) do update set started_at = excluded.started_at;

  return jsonb_build_object('hold_seconds', 20);
end;
$$;

-- (f) complete_task: finishes a hold that started >= 20 s ago, if the
-- hider is still inside. Returns {"ok": true} or {"error": "..."}.
create or replace function public.complete_task(p_game_id uuid, p_zone_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_error text;
  v_run public.game_task_runs;
  v_zone_name text;
begin
  v_error := public.task_zone_check(p_game_id, p_zone_id);
  if v_error is not null then
    return jsonb_build_object('error', v_error);
  end if;

  select * into v_run from public.game_task_runs
  where zone_id = p_zone_id and player_id = v_user_id
  for update;

  if v_run.zone_id is null then
    return jsonb_build_object('error', 'Start the task first');
  end if;
  if v_run.completed_at is not null then
    return jsonb_build_object('error', 'You already finished this task');
  end if;
  -- shortcut: only the start and end positions are checked, not every fix
  -- in between; add a mid-hold check if players start walking out and back.
  if now() - v_run.started_at < interval '20 seconds' then
    return jsonb_build_object('error', 'Keep holding the zone a little longer');
  end if;

  update public.game_task_runs set completed_at = now()
  where zone_id = p_zone_id and player_id = v_user_id;

  select name into v_zone_name from public.game_zones where id = p_zone_id;

  insert into public.game_events (game_id, player_id, event_type, payload)
  values (p_game_id, v_user_id, 'TASK_COMPLETED',
    jsonb_build_object('zone_id', p_zone_id, 'zone_name', v_zone_name));

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.start_task(uuid, uuid) from public, anon;
revoke all on function public.complete_task(uuid, uuid) from public, anon;
grant execute on function public.start_task(uuid, uuid) to authenticated;
grant execute on function public.complete_task(uuid, uuid) to authenticated;
