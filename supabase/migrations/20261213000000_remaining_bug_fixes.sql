-- Remaining-bug fixes on top of 20261210000000_finalize_mvp_hardening.
--   a) attempt_catch: the 2s cooldown is now durable for failed attempts
--      (they return {"error": ...} instead of raising, which rolled the
--      cooldown write back). Success returns the games row as jsonb.
--   b) sync_match_state: seekers get a 300s disconnect grace (hiders keep
--      120s), so a brief seeker GPS dropout no longer ends the match.
--   c) server_now(): server clock for client countdowns (clock-skew fix).

begin;

-- (a) Return type changes, so the old function must be dropped first.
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

-- (b)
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

-- (c)
create or replace function public.server_now()
returns timestamptz
language sql
stable
as $$
  select now();
$$;

revoke execute on function public.attempt_catch(uuid, uuid) from public, anon;
grant execute on function public.attempt_catch(uuid, uuid) to authenticated;
revoke execute on function public.sync_match_state(uuid) from public, anon;
grant execute on function public.sync_match_state(uuid) to authenticated;
revoke execute on function public.server_now() from public, anon;
grant execute on function public.server_now() to authenticated;

commit;
