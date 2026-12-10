-- Finalization pass: closes the gameplay, privacy and integrity gaps found in
-- the December 2026 QA audit (report/09_QA_AUDIT_REPORT.md). Idempotent: safe to
-- re-run. Apply after every earlier migration.
--
-- Changes:
--   a) Server-side bounds on match settings (previously client-only), and a
--      server-side length limit on display names. Added NOT VALID so any
--      pre-existing rows are not rejected; every new INSERT/UPDATE is checked.
--   b) generate_join_code: uses a 31-char unambiguous alphabet instead of
--      hex (16^6 ≈ 16.7M codes → 31^6 ≈ 887M), making code guessing far
--      harder.
--   c) join_game: locks the games row so two concurrent joins cannot both
--      pass the max_players check.
--   d) upsert_player_location:
--        - only accepted while the match is live (HIDING_PHASE / ACTIVE) —
--          "track location only during an active match" (blueprint §2);
--        - rejected for eliminated players (they no longer need tracking);
--        - the implausible-speed check no longer has a 60s blind window, so
--          waiting a minute no longer allows teleporting;
--        - a DISCONNECTED player who reports again is set back to ACTIVE.
--   e) Accuracy-aware catch distance: both fetch_catch_candidates and
--      attempt_catch use catch_radius + min(accuracy, 20m) per party,
--      replacing the flat hardcoded 100m backstop in attempt_catch.
--   f) sync_match_state: players who never report (closed the app in the
--      lobby, phone died) are marked DISCONNECTED instead of blocking the
--      match forever as uncatchable "phantom" hiders. If no seeker is
--      connected the match ends ('no_seekers'). Finish reason is now
--      mode-aware ('all_infected' vs 'all_caught').
--   g) end_game: host-only manual end (blueprint MVP §3 "End match manually").
--   h) Location data is deleted as soon as a match finishes (privacy).

begin;

-- ---------------------------------------------------------------------------
-- (a) Server-side bounds.
-- ---------------------------------------------------------------------------
alter table public.games drop constraint if exists games_settings_bounds;
alter table public.games
  add constraint games_settings_bounds check (
    hiding_duration_seconds between 10 and 3600
    and match_duration_seconds between 60 and 14400
    and catch_radius_meters between 5 and 100
    and reveal_interval_seconds between 30 and 3600
    and reveal_duration_seconds between 5 and 600
    and reveal_duration_seconds < reveal_interval_seconds
  ) not valid;

alter table public.profiles drop constraint if exists profiles_display_name_length;
alter table public.profiles
  add constraint profiles_display_name_length
  check (char_length(trim(display_name)) between 1 and 24) not valid;

-- ---------------------------------------------------------------------------
-- (b) generate_join_code: unambiguous alphabet (no 0/O, 1/I/L).
-- ---------------------------------------------------------------------------
create or replace function public.generate_join_code()
returns text
language plpgsql
as $$
declare
  v_alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_bytes bytea;
  v_code text;
  i integer;
begin
  loop
    v_bytes := uuid_send(gen_random_uuid());
    v_code := '';
    for i in 0..5 loop
      v_code := v_code || substr(
        v_alphabet,
        (get_byte(v_bytes, i) % length(v_alphabet)) + 1,
        1
      );
    end loop;
    exit when not exists (select 1 from public.games where join_code = v_code);
  end loop;
  return v_code;
end;
$$;

-- ---------------------------------------------------------------------------
-- (c) join_game: lock the game row for the capacity check.
-- ---------------------------------------------------------------------------
create or replace function public.join_game(p_join_code text)
returns public.game_players
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_game public.games;
  v_player public.game_players;
  v_player_count integer;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  if not exists (select 1 from public.profiles where id = v_user_id) then
    raise exception 'Profile required';
  end if;

  select * into v_game
  from public.games
  where join_code = upper(trim(p_join_code))
  for update;

  if v_game.id is null then
    raise exception 'Game not found';
  end if;

  if v_game.status not in ('CREATED', 'LOBBY') then
    raise exception 'Game is not joinable';
  end if;

  delete from public.game_kicked_players
  where game_id = v_game.id and player_id = v_user_id;

  select * into v_player
  from public.game_players
  where game_id = v_game.id and player_id = v_user_id;

  if v_player.id is not null then
    return v_player;
  end if;

  select count(*) into v_player_count
  from public.game_players
  where game_id = v_game.id;

  if v_player_count >= v_game.max_players then
    raise exception 'This lobby is full';
  end if;

  insert into public.game_players (game_id, player_id, status)
  values (v_game.id, v_user_id, 'JOINED')
  returning * into v_player;

  return v_player;
end;
$$;

-- ---------------------------------------------------------------------------
-- (d) upsert_player_location.
-- ---------------------------------------------------------------------------
create or replace function public.upsert_player_location(
  p_game_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_accuracy_meters double precision,
  p_heading double precision default null,
  p_speed double precision default null,
  p_client_timestamp timestamptz default now()
)
returns public.player_locations
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_status text;
  v_player_status text;
  v_previous public.player_locations;
  v_row public.player_locations;
  v_now timestamptz := now();
  v_elapsed_seconds double precision;
  v_distance_meters double precision;
  v_implied_speed double precision;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  select g.status into v_status from public.games g where g.id = p_game_id;
  select gp.status into v_player_status
  from public.game_players gp
  where gp.game_id = p_game_id and gp.player_id = v_user_id;

  if v_player_status is null then
    raise exception 'Not a member of this game';
  end if;

  if v_status is null or v_status not in ('HIDING_PHASE', 'ACTIVE') then
    raise exception 'Location is only accepted during a live match';
  end if;

  if v_player_status = 'ELIMINATED' then
    raise exception 'Eliminated players are no longer tracked';
  end if;

  if p_accuracy_meters is null or p_accuracy_meters > 100 then
    raise exception 'Location accuracy is missing or worse than 100m';
  end if;

  select * into v_previous
  from public.player_locations
  where game_id = p_game_id and player_id = v_user_id;

  if v_previous.player_id is not null then
    -- Judged on the server clock only. No upper time window: waiting no
    -- longer resets the check, so a client cannot "teleport" by pausing.
    v_elapsed_seconds := greatest(
      extract(epoch from (v_now - v_previous.server_received_at)),
      1
    );
    v_distance_meters := st_distance(
      st_setsrid(st_makepoint(p_longitude, p_latitude), 4326)::geography,
      v_previous.location
    );
    v_implied_speed := greatest(
      0,
      v_distance_meters - coalesce(v_previous.accuracy_meters, 0) - p_accuracy_meters
    ) / v_elapsed_seconds;

    if v_implied_speed > 12 then
      raise exception 'Location implies an implausible speed of % m/s (limit 12 m/s)',
        round(v_implied_speed::numeric, 1);
    end if;
  end if;

  insert into public.player_locations (
    game_id, player_id, latitude, longitude, accuracy_meters,
    heading, speed, client_timestamp, server_received_at
  )
  values (
    p_game_id, v_user_id, p_latitude, p_longitude, p_accuracy_meters,
    p_heading, p_speed, p_client_timestamp, v_now
  )
  on conflict (game_id, player_id) do update
    set latitude = excluded.latitude,
        longitude = excluded.longitude,
        accuracy_meters = excluded.accuracy_meters,
        heading = excluded.heading,
        speed = excluded.speed,
        client_timestamp = excluded.client_timestamp,
        server_received_at = v_now
  returning * into v_row;

  if v_player_status = 'DISCONNECTED' then
    update public.game_players
    set status = 'ACTIVE'
    where game_id = p_game_id and player_id = v_user_id;
  end if;

  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- (e) Accuracy-aware catch distance, shared by both catch functions.
-- ---------------------------------------------------------------------------
create or replace function public.effective_catch_radius(
  p_catch_radius double precision,
  p_accuracy_a double precision,
  p_accuracy_b double precision
)
returns double precision
language sql
immutable
as $$
  select p_catch_radius
    + least(coalesce(p_accuracy_a, 0), 20)
    + least(coalesce(p_accuracy_b, 0), 20);
$$;

drop function if exists public.fetch_catch_candidates(uuid);

create function public.fetch_catch_candidates(p_game_id uuid)
returns table (
  hider_id uuid,
  distance_meters double precision,
  latitude double precision,
  longitude double precision
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_game public.games;
  v_seeker public.player_locations;
  v_last_scan timestamptz;
  v_now timestamptz := now();
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_game from public.games where id = p_game_id;
  if v_game.id is null then
    raise exception 'Game not found';
  end if;

  if not exists (
    select 1 from public.game_players
    where game_id = p_game_id and player_id = v_user_id and role = 'SEEKER'
  ) then
    raise exception 'Only the seeker can view this';
  end if;

  if v_game.status <> 'ACTIVE' then
    return;
  end if;

  select last_catch_scan_at into v_last_scan
  from public.game_players
  where game_id = p_game_id and player_id = v_user_id;

  if v_last_scan is not null and v_now - v_last_scan < interval '2 seconds' then
    return;
  end if;

  update public.game_players
  set last_catch_scan_at = v_now
  where game_id = p_game_id and player_id = v_user_id;

  select * into v_seeker
  from public.player_locations pl
  where pl.game_id = p_game_id and pl.player_id = v_user_id;

  if v_seeker.player_id is null or v_seeker.server_received_at < v_now - interval '30 seconds' then
    return;
  end if;

  return query
  select gp.player_id,
    st_distance(pl.location, v_seeker.location),
    pl.latitude,
    pl.longitude
  from public.game_players gp
  join public.player_locations pl
    on pl.game_id = gp.game_id and pl.player_id = gp.player_id
  where gp.game_id = p_game_id
    and gp.role = 'HIDER'
    and gp.status = 'ACTIVE'
    and pl.server_received_at >= v_now - interval '30 seconds'
    and st_dwithin(
      pl.location,
      v_seeker.location,
      public.effective_catch_radius(
        v_game.catch_radius_meters, v_seeker.accuracy_meters, pl.accuracy_meters
      )
    );
end;
$$;

create or replace function public.attempt_catch(p_game_id uuid, p_hider_id uuid)
returns public.games
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_game public.games;
  v_seeker_loc public.player_locations;
  v_hider_loc public.player_locations;
  v_distance double precision;
  v_limit double precision;
  v_active_hiders integer;
  v_now timestamptz := now();
  v_last_attempt timestamptz;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_game from public.games where id = p_game_id for update;
  if v_game.id is null then
    raise exception 'Game not found';
  end if;
  if v_game.status <> 'ACTIVE' then
    raise exception 'Match is not active';
  end if;

  if not exists (
    select 1 from public.game_players
    where game_id = p_game_id and player_id = v_user_id and role = 'SEEKER' and status = 'ACTIVE'
  ) then
    raise exception 'Only the active seeker can catch';
  end if;

  if not exists (
    select 1 from public.game_players
    where game_id = p_game_id and player_id = p_hider_id and role = 'HIDER' and status = 'ACTIVE'
  ) then
    raise exception 'Target is not an active hider';
  end if;

  -- Cooldown: still only durable across a successful catch (a raise below
  -- rolls it back). See report/09_QA_AUDIT_REPORT.md, "Known remaining issues".
  select last_catch_attempt_at into v_last_attempt
  from public.game_players
  where game_id = p_game_id and player_id = v_user_id;

  if v_last_attempt is not null and v_now - v_last_attempt < interval '2 seconds' then
    raise exception 'Catch attempts are rate-limited; wait a moment and try again';
  end if;

  update public.game_players
  set last_catch_attempt_at = v_now
  where game_id = p_game_id and player_id = v_user_id;

  select * into v_seeker_loc
  from public.player_locations where game_id = p_game_id and player_id = v_user_id;
  select * into v_hider_loc
  from public.player_locations where game_id = p_game_id and player_id = p_hider_id;

  if v_seeker_loc.player_id is null or v_seeker_loc.server_received_at < v_now - interval '30 seconds' then
    raise exception 'Your location is missing or too old to catch right now';
  end if;
  if v_hider_loc.player_id is null or v_hider_loc.server_received_at < v_now - interval '30 seconds' then
    raise exception 'That player''s location is missing or too old to catch right now';
  end if;

  v_distance := st_distance(v_seeker_loc.location, v_hider_loc.location);
  v_limit := public.effective_catch_radius(
    v_game.catch_radius_meters, v_seeker_loc.accuracy_meters, v_hider_loc.accuracy_meters
  );
  if v_distance > v_limit then
    raise exception 'Players are too far apart for a catch';
  end if;

  if v_game.mode = 'infected' then
    update public.game_players
    set role = 'SEEKER', caught_at = v_now, infected_at = v_now
    where game_id = p_game_id and player_id = p_hider_id;

    insert into public.game_events (game_id, player_id, event_type, payload)
    values (p_game_id, p_hider_id, 'PLAYER_INFECTED',
      jsonb_build_object('player_id', p_hider_id, 'by', v_user_id, 'method', 'manual'));
  else
    update public.game_players
    set status = 'ELIMINATED', caught_at = v_now
    where game_id = p_game_id and player_id = p_hider_id;

    insert into public.game_events (game_id, player_id, event_type, payload)
    values (p_game_id, p_hider_id, 'PLAYER_CAUGHT',
      jsonb_build_object('player_id', p_hider_id, 'by', v_user_id, 'method', 'manual'));
  end if;

  select count(*) into v_active_hiders
  from public.game_players
  where game_id = p_game_id and role = 'HIDER' and status = 'ACTIVE';

  if v_active_hiders = 0 then
    update public.games set status = 'FINISHED', ended_at = v_now
    where id = p_game_id returning * into v_game;
    insert into public.game_events (game_id, event_type, payload)
    values (p_game_id, 'GAME_FINISHED', jsonb_build_object(
      'reason', case when v_game.mode = 'infected' then 'all_infected' else 'all_caught' end));
  end if;

  return v_game;
end;
$$;

-- ---------------------------------------------------------------------------
-- (f) sync_match_state: disconnect handling + mode-aware finish reason.
-- ---------------------------------------------------------------------------
create or replace function public.sync_match_state(p_game_id uuid)
returns public.games
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_game public.games;
  v_active_hiders integer;
  v_active_seekers integer;
  v_now timestamptz := now();
  v_active_at timestamptz;
  v_end_at timestamptz;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  if not public.is_game_member(p_game_id) then
    raise exception 'Not a member of this game';
  end if;

  select * into v_game from public.games where id = p_game_id for update;
  if v_game.id is null then
    raise exception 'Game not found';
  end if;

  if v_game.status not in ('HIDING_PHASE', 'ACTIVE') then
    return v_game;
  end if;

  v_active_at := v_game.started_at + make_interval(secs => v_game.hiding_duration_seconds);
  v_end_at := v_active_at + make_interval(secs => v_game.match_duration_seconds);

  if v_game.status = 'HIDING_PHASE' and v_now >= v_active_at then
    update public.games set status = 'ACTIVE' where id = p_game_id returning * into v_game;
    insert into public.game_events (game_id, event_type) values (p_game_id, 'HUNT_STARTED');
  end if;

  if v_game.status = 'ACTIVE' then
    -- Players with no fix in 120s (never opened the match, phone died,
    -- app killed) stop counting as live. They are set back to ACTIVE by
    -- upsert_player_location as soon as they report again.
    update public.game_players gp
    set status = 'DISCONNECTED'
    where gp.game_id = p_game_id
      and gp.status = 'ACTIVE'
      and not exists (
        select 1 from public.player_locations pl
        where pl.game_id = gp.game_id
          and pl.player_id = gp.player_id
          and pl.server_received_at >= v_now - interval '120 seconds'
      );

    select
      count(*) filter (where role = 'HIDER' and status = 'ACTIVE'),
      count(*) filter (where role = 'SEEKER' and status = 'ACTIVE')
    into v_active_hiders, v_active_seekers
    from public.game_players
    where game_id = p_game_id;

    if v_active_hiders = 0 then
      update public.games set status = 'FINISHED', ended_at = v_now
      where id = p_game_id returning * into v_game;
      insert into public.game_events (game_id, event_type, payload)
      values (p_game_id, 'GAME_FINISHED', jsonb_build_object(
        'reason', case when v_game.mode = 'infected' then 'all_infected' else 'all_caught' end));
    elsif v_active_seekers = 0 then
      update public.games set status = 'FINISHED', ended_at = v_now
      where id = p_game_id returning * into v_game;
      insert into public.game_events (game_id, event_type, payload)
      values (p_game_id, 'GAME_FINISHED', jsonb_build_object('reason', 'no_seekers'));
    elsif v_now >= v_end_at then
      update public.games set status = 'FINISHED', ended_at = v_now
      where id = p_game_id returning * into v_game;
      insert into public.game_events (game_id, event_type, payload)
      values (p_game_id, 'GAME_FINISHED', jsonb_build_object('reason', 'timeout'));
    end if;
  end if;

  return v_game;
end;
$$;

-- ---------------------------------------------------------------------------
-- (g) end_game: host-only manual end.
-- ---------------------------------------------------------------------------
create or replace function public.end_game(p_game_id uuid)
returns public.games
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_game public.games;
begin
  if v_user_id is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_game from public.games where id = p_game_id for update;
  if v_game.id is null then
    raise exception 'Game not found';
  end if;

  if v_game.host_id <> v_user_id then
    raise exception 'Only the host can end the match';
  end if;

  if v_game.status not in ('STARTING', 'HIDING_PHASE', 'ACTIVE') then
    raise exception 'Match is not running';
  end if;

  update public.games set status = 'FINISHED', ended_at = now()
  where id = p_game_id returning * into v_game;

  insert into public.game_events (game_id, player_id, event_type, payload)
  values (p_game_id, v_user_id, 'GAME_FINISHED', jsonb_build_object('reason', 'host_ended'));

  return v_game;
end;
$$;

-- ---------------------------------------------------------------------------
-- (h) Purge location data when a match finishes.
-- ---------------------------------------------------------------------------
create or replace function public.purge_locations_on_finish()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status in ('FINISHED', 'CLOSED') and old.status is distinct from new.status then
    delete from public.player_locations where game_id = new.id;
  end if;
  return new;
end;
$$;

drop trigger if exists games_purge_locations_on_finish on public.games;
create trigger games_purge_locations_on_finish
  after update of status on public.games
  for each row execute function public.purge_locations_on_finish();

-- Clean up locations of matches that already finished before this migration.
delete from public.player_locations pl
using public.games g
where g.id = pl.game_id and g.status in ('FINISHED', 'CLOSED');

-- ---------------------------------------------------------------------------
-- Grants.
-- ---------------------------------------------------------------------------
revoke execute on function public.generate_join_code() from public, anon;
grant execute on function public.generate_join_code() to authenticated;

revoke execute on function public.join_game(text) from public, anon;
grant execute on function public.join_game(text) to authenticated;

revoke execute on function public.upsert_player_location(
  uuid, double precision, double precision, double precision,
  double precision, double precision, timestamptz
) from public, anon;
grant execute on function public.upsert_player_location(
  uuid, double precision, double precision, double precision,
  double precision, double precision, timestamptz
) to authenticated;

revoke execute on function public.effective_catch_radius(
  double precision, double precision, double precision
) from public, anon;
grant execute on function public.effective_catch_radius(
  double precision, double precision, double precision
) to authenticated;

revoke execute on function public.fetch_catch_candidates(uuid) from public, anon;
grant execute on function public.fetch_catch_candidates(uuid) to authenticated;

revoke execute on function public.attempt_catch(uuid, uuid) from public, anon;
grant execute on function public.attempt_catch(uuid, uuid) to authenticated;

revoke execute on function public.sync_match_state(uuid) from public, anon;
grant execute on function public.sync_match_state(uuid) to authenticated;

revoke execute on function public.end_game(uuid) from public, anon;
grant execute on function public.end_game(uuid) to authenticated;

revoke execute on function public.purge_locations_on_finish() from public, anon, authenticated;

commit;
