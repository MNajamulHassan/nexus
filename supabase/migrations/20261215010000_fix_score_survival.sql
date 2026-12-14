-- Fixes for the scoring in 20261215000000:
--   * survival_seconds is NOT NULL, but null was written for a seeker who was
--     never caught, so finishing any match failed. They now get 0.
--   * survival stops at the match's scheduled end, so a match closed late by
--     the cleanup job doesn't award days of "survival".
-- Scoring lives in score_match() so it can be re-run; already finished
-- matches are rescored once at the end.
create or replace function public.score_match(p_game_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_game public.games;
  v_active_at timestamptz;
  v_end_at timestamptz;
begin
  select * into v_game from public.games where id = p_game_id;
  if v_game.id is null or v_game.started_at is null then
    return;
  end if;
  v_active_at := v_game.started_at + make_interval(secs => v_game.hiding_duration_seconds);
  v_end_at := least(
    coalesce(v_game.ended_at, now()),
    v_active_at + make_interval(secs => v_game.match_duration_seconds)
  );

  update public.game_players gp
  set survival_seconds = s.survived,
      score = s.survived / 10
        + 50 * (select count(*) from public.game_zones z
                where z.game_id = p_game_id and z.completed_by = gp.player_id)
        + 100 * (select count(*) from public.game_events e
                 where e.game_id = p_game_id
                   and e.event_type in ('PLAYER_CAUGHT', 'PLAYER_INFECTED')
                   and e.payload ->> 'by' = gp.player_id::text)
  from (
    select p.id,
      case when p.role = 'HIDER' or p.caught_at is not null then
        greatest(0, extract(epoch from (least(coalesce(p.caught_at, v_end_at), v_end_at) - v_active_at)))::integer
      else 0 end as survived
    from public.game_players p
    where p.game_id = p_game_id
  ) s
  where gp.id = s.id;
end;
$$;

create or replace function public.score_finished_match()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'FINISHED' and old.status is distinct from new.status then
    perform public.score_match(new.id);
  end if;
  return new;
end;
$$;

revoke execute on function public.score_match(uuid) from public, anon, authenticated;
revoke execute on function public.score_finished_match() from public, anon, authenticated;

select public.score_match(id) from public.games where status = 'FINISHED';
