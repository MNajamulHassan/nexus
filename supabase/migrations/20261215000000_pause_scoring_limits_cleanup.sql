-- Finalize: host pause, end-of-match scoring, join/create rate limits and
-- automatic cleanup of abandoned games.
begin;

-- ---------------------------------------------------------------------------
-- Pause (host only). While paused_at is set the match clock is frozen:
-- resume_game moves started_at forward by the paused time, so every
-- countdown (server and client) continues where it stopped.
-- ---------------------------------------------------------------------------
alter table public.games add column if not exists paused_at timestamptz;

create or replace function public.pause_game(p_game_id uuid)
returns public.games
language plpgsql
security definer
set search_path = public
as $$
declare
  v_game public.games;
begin
  select * into v_game from public.games where id = p_game_id for update;
  if v_game.id is null then
    raise exception 'Game not found';
  end if;
  if v_game.host_id is distinct from auth.uid() then
    raise exception 'Only the host can pause the match';
  end if;
  if v_game.status not in ('HIDING_PHASE', 'ACTIVE') then
    raise exception 'Match is not running';
  end if;
  if v_game.paused_at is not null then
    return v_game;
  end if;
  update public.games set paused_at = now() where id = p_game_id returning * into v_game;
  insert into public.game_events (game_id, player_id, event_type)
  values (p_game_id, auth.uid(), 'MATCH_PAUSED');
  return v_game;
end;
$$;

create or replace function public.resume_game(p_game_id uuid)
returns public.games
language plpgsql
security definer
set search_path = public
as $$
declare
  v_game public.games;
begin
  select * into v_game from public.games where id = p_game_id for update;
  if v_game.id is null then
    raise exception 'Game not found';
  end if;
  if v_game.host_id is distinct from auth.uid() then
    raise exception 'Only the host can resume the match';
  end if;
  if v_game.paused_at is null then
    return v_game;
  end if;
  update public.games
  set started_at = started_at + (now() - paused_at), paused_at = null
  where id = p_game_id returning * into v_game;
  -- Locations went stale while everyone stood still; don't mark them all
  -- disconnected on the first sync after resuming.
  update public.player_locations set server_received_at = now() where game_id = p_game_id;
  insert into public.game_events (game_id, player_id, event_type)
  values (p_game_id, auth.uid(), 'MATCH_RESUMED');
  return v_game;
end;
$$;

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

  -- Paused: the clock is frozen (resume_game shifts started_at), so no
  -- phase change, timeout or disconnect marking happens meanwhile.
  if v_game.paused_at is not null then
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
    -- app killed) stop counting as live. Seekers get 300s: losing the only
    -- seeker ends the match (no_seekers), so a short GPS dropout must not. They are set back to ACTIVE by
    -- upsert_player_location as soon as they report again.
    update public.game_players gp
    set status = 'DISCONNECTED'
    where gp.game_id = p_game_id
      and gp.status = 'ACTIVE'
      and not exists (
        select 1 from public.player_locations pl
        where pl.game_id = gp.game_id
          and pl.player_id = gp.player_id
          and pl.server_received_at >= v_now - case when gp.role = 'SEEKER'
            then interval '300 seconds' else interval '120 seconds' end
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

drop function if exists public.attempt_catch(uuid, uuid);

create or replace function public.attempt_catch(p_game_id uuid, p_hider_id uuid)
returns jsonb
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
  if v_game.paused_at is not null then
    raise exception 'The match is paused';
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

  -- Cooldown: failures after this point RETURN an error object instead of
  -- raising, so the cooldown write is committed even for a failed attempt.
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
    return jsonb_build_object('error', 'Your location is missing or too old to catch right now');
  end if;
  if v_hider_loc.player_id is null or v_hider_loc.server_received_at < v_now - interval '30 seconds' then
    return jsonb_build_object('error', 'That player''s location is missing or too old to catch right now');
  end if;

  v_distance := st_distance(v_seeker_loc.location, v_hider_loc.location);
  v_limit := public.effective_catch_radius(
    v_game.catch_radius_meters, v_seeker_loc.accuracy_meters, v_hider_loc.accuracy_meters
  );
  if v_distance > v_limit then
    return jsonb_build_object('error', 'Players are too far apart for a catch');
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

  return to_jsonb(v_game);
end;
$$;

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
  if exists (select 1 from public.games where id = p_game_id and paused_at is not null) then
    return 'The match is paused';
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

-- ---------------------------------------------------------------------------
-- Scoring, written once when a match finishes:
--   +1 point for every 10 s a hider stays free after the hunt starts
--   +50 per task zone a player completes
--   +100 per catch (seekers, including infected players)
-- ---------------------------------------------------------------------------
create or replace function public.score_finished_match()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_active_at timestamptz;
begin
  if new.status <> 'FINISHED' or old.status is not distinct from new.status then
    return new;
  end if;
  v_active_at := new.started_at + make_interval(secs => new.hiding_duration_seconds);

  update public.game_players gp
  set survival_seconds = case
        when gp.role = 'HIDER' or gp.caught_at is not null then
          greatest(0, extract(epoch from (coalesce(gp.caught_at, new.ended_at, now()) - v_active_at)))::integer
        end,
      score =
        coalesce(case when gp.role = 'HIDER' or gp.caught_at is not null then
          greatest(0, extract(epoch from (coalesce(gp.caught_at, new.ended_at, now()) - v_active_at)))::integer / 10
        end, 0)
        + 50 * (select count(*) from public.game_zones z
                where z.game_id = new.id and z.completed_by = gp.player_id)
        + 100 * (select count(*) from public.game_events e
                 where e.game_id = new.id
                   and e.event_type in ('PLAYER_CAUGHT', 'PLAYER_INFECTED')
                   and e.payload ->> 'by' = gp.player_id::text)
  where gp.game_id = new.id;
  return new;
end;
$$;

drop trigger if exists games_score_on_finish on public.games;
create trigger games_score_on_finish
  after update of status on public.games
  for each row execute function public.score_finished_match();

-- ---------------------------------------------------------------------------
-- Rate limits.
--   create: at most 5 games per host per 10 minutes.
--   join: at most 10 wrong codes per player per 10 minutes. A wrong code now
--   RETURNS null instead of raising, so the attempt row is kept.
-- ---------------------------------------------------------------------------
create or replace function public.limit_game_creation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (select count(*) from public.games
      where host_id = new.host_id and created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'You are creating games too fast. Wait a few minutes and try again.';
  end if;
  return new;
end;
$$;

drop trigger if exists games_limit_creation on public.games;
create trigger games_limit_creation
  before insert on public.games
  for each row execute function public.limit_game_creation();

create table if not exists public.join_attempts (
  player_id uuid not null references public.profiles(id) on delete cascade,
  attempted_at timestamptz not null default now()
);
create index if not exists join_attempts_player_time
  on public.join_attempts (player_id, attempted_at);
alter table public.join_attempts enable row level security;
revoke all on table public.join_attempts from anon, authenticated;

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

  if (select count(*) from public.join_attempts
      where player_id = v_user_id and attempted_at > now() - interval '10 minutes') >= 10 then
    raise exception 'Too many wrong codes. Wait a few minutes and try again.';
  end if;

  select * into v_game
  from public.games
  where join_code = upper(trim(p_join_code))
  for update;

  if v_game.id is null then
    insert into public.join_attempts (player_id) values (v_user_id);
    return null; -- not raised, so the attempt above is kept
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
-- Cleanup, run every 10 minutes by pg_cron:
--   lobbies never started within 12 hours -> CLOSED
--   matches 10 minutes past their end time (nobody's app synced them) ->
--   FINISHED (reason abandoned); paused matches are left alone for 12 hours.
-- ---------------------------------------------------------------------------
create or replace function public.close_stale_games()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_lobbies integer;
  v_matches integer;
begin
  update public.games set status = 'CLOSED', ended_at = now()
  where status in ('CREATED', 'LOBBY') and created_at < now() - interval '12 hours';
  get diagnostics v_lobbies = row_count;

  with done as (
    update public.games g set status = 'FINISHED', ended_at = now(), paused_at = null
    where g.status in ('STARTING', 'HIDING_PHASE', 'ACTIVE')
      and (
        (g.paused_at is null and coalesce(g.started_at, g.created_at)
          + make_interval(secs => g.hiding_duration_seconds + g.match_duration_seconds)
          + interval '10 minutes' < now())
        or g.paused_at < now() - interval '12 hours'
      )
    returning g.id
  )
  insert into public.game_events (game_id, event_type, payload)
  select id, 'GAME_FINISHED', jsonb_build_object('reason', 'abandoned') from done;
  get diagnostics v_matches = row_count;

  delete from public.join_attempts where attempted_at < now() - interval '1 day';
  return v_lobbies + v_matches;
end;
$$;

create extension if not exists pg_cron;
select cron.unschedule('close-stale-games')
where exists (select 1 from cron.job where jobname = 'close-stale-games');
select cron.schedule('close-stale-games', '*/10 * * * *', 'select public.close_stale_games()');

-- ---------------------------------------------------------------------------
-- Grants.
-- ---------------------------------------------------------------------------
revoke execute on function public.pause_game(uuid) from public, anon;
grant execute on function public.pause_game(uuid) to authenticated;
revoke execute on function public.resume_game(uuid) from public, anon;
grant execute on function public.resume_game(uuid) to authenticated;
revoke execute on function public.attempt_catch(uuid, uuid) from public, anon;
grant execute on function public.attempt_catch(uuid, uuid) to authenticated;
revoke execute on function public.sync_match_state(uuid) from public, anon;
grant execute on function public.sync_match_state(uuid) to authenticated;
revoke execute on function public.join_game(text) from public, anon;
grant execute on function public.join_game(text) to authenticated;
revoke execute on function public.close_stale_games() from public, anon, authenticated;
revoke execute on function public.score_finished_match() from public, anon, authenticated;
revoke execute on function public.limit_game_creation() from public, anon, authenticated;

commit;
