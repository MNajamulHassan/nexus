-- Read-only verification for 20261210000000_finalize_mvp_hardening.sql.
-- Run each block in the Supabase SQL editor after applying the migration.

-- 1) New/changed functions are SECURITY DEFINER with a pinned search_path
-- (effective_catch_radius and generate_join_code are plain helpers).
select p.proname, p.prosecdef, p.proconfig
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('join_game', 'upsert_player_location', 'fetch_catch_candidates',
                    'attempt_catch', 'sync_match_state', 'end_game',
                    'purge_locations_on_finish')
order by p.proname;

-- 2) anon cannot execute any of them. Expect: zero rows.
select p.oid::regprocedure
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('join_game', 'upsert_player_location', 'fetch_catch_candidates',
                    'attempt_catch', 'sync_match_state', 'end_game',
                    'effective_catch_radius', 'generate_join_code')
  and has_function_privilege('anon', p.oid, 'execute');

-- 3) Constraints exist. Expect: 2 rows.
select conname, convalidated
from pg_constraint
where conname in ('games_settings_bounds', 'profiles_display_name_length');

-- 4) Purge trigger exists. Expect: 1 row.
select tgname from pg_trigger where tgname = 'games_purge_locations_on_finish';

-- 5) No finished match still holds location rows. Expect: 0.
select count(*)
from public.player_locations pl
join public.games g on g.id = pl.game_id
where g.status in ('FINISHED', 'CLOSED');

-- 6) Join codes use the unambiguous alphabet. Expect: 6 chars, none of 0,O,1,I,L.
select public.generate_join_code() as sample_code;

-- 7) Accuracy buffer math. Expect: 20 + 20 + 5 = 45 and 20 + 0 + 0 = 20.
select public.effective_catch_radius(20, 50, 5) as buffered,
       public.effective_catch_radius(20, null, null) as unbuffered;
