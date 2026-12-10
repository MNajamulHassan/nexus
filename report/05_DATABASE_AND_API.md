# 05 — Database & API Reference

The whole backend is SQL in `supabase/migrations/`. Several functions are
re-defined by later migrations; **the last migration that defines a
function is the live version**. That's listed in the "Defined in" column.

## 1. Tables

| Table | Purpose | Key columns | Client access |
|---|---|---|---|
| `profiles` | Player identity | `id` (= auth user), `display_name` (1–24) | Read self + same-game players; update own name |
| `games` | One lobby/match | `host_id`, `join_code`, `mode`, `status`, timings, `catch_radius_meters`, `seeker_mode`, `seeker_player_id`, `max_players` (12), `started_at`, `ended_at` | Read if host or member |
| `game_players` | Membership + per-player state | `role` (SEEKER/HIDER), `status`, `caught_at`, `infected_at`, `last_catch_*_at` cooldowns, `score` (unused) | Read if same game |
| `game_zones` | Play-area polygons | `type` (PLAYABLE/RESTRICTED/START/SAFE), `geometry geography(Polygon)` | Read via `fetch_game_zones` |
| `player_locations` | **Latest** GPS fix per player per game | lat/lng, `accuracy_meters`, `server_received_at`, generated `location geography` | Own row only; writes only via RPC; deleted at match end |
| `game_events` | Append-only log | `event_type` (GAME_STARTED, HUNT_STARTED, PLAYER_CAUGHT, PLAYER_INFECTED, GAME_FINISHED), `payload` | Read if same game; no client inserts |
| `game_kicked_players` | Who the host removed | `game_id`, `player_id`, `kicked_at` | None (only via `was_kicked`) |

Settings bounds (constraint `games_settings_bounds`): hiding 10–3600 s,
match 60–14400 s, radius 5–100 m, reveal interval 30–3600 s, reveal
duration 5–600 s and shorter than the interval.

## 2. RPCs (client-callable, all `authenticated` only)

| RPC | Who | Rules enforced | Returns | Defined in |
|---|---|---|---|---|
| `create_game(...)` | anyone with a profile | valid mode, settings object, DB bounds | `games` | `…150300_authoritative_rpcs` |
| `replace_game_zones(game, zones)` | host, lobby | exactly 1 PLAYABLE, valid polygons, restricted ⊂ playable | `setof game_zones` | `…150300` |
| `cancel_lobby(game)` | host, lobby | — | void | `…183000_cancel_lobby` |
| `join_game(code)` | anyone with a profile | lobby status, ≤ max_players (row-locked), clears kick marker | `game_players` | **`20261210…_finalize`** |
| `leave_game(game)` | non-host, lobby | clears manual seeker pick | void | `…020000_lobby_management` |
| `update_game_settings(...)` | host, lobby | mode, seeker mode, chosen seeker is a member | `games` | `…020000` |
| `kick_player(game, player)` | host, lobby | not self, must be member | void | `…030000_kick_is_remove_only` |
| `was_kicked(game)` | anyone | — | boolean | `…020000` |
| `set_player_ready(game, ready)` | member, lobby | — (**no client caller yet**) | `game_players` | `…150300` |
| `start_game(game)` | host | ≥2 players, picks seeker | `games` | `…040000_infected_mode` |
| `sync_match_state(game)` | member | phase change, disconnects, end conditions | `games` | **`20261210…`** |
| `end_game(game)` | host, running match | reason `host_ended` | `games` | **`20261210…`** (new) |
| `upsert_player_location(...)` | member, live match, not eliminated | accuracy ≤100 m, speed ≤12 m/s, reactivates DISCONNECTED | `player_locations` | **`20261210…`** |
| `fetch_seeker_view(game)` | seeker | ACTIVE + reveal window + fresh | hider positions | `…010000_security_hardening` |
| `fetch_catch_candidates(game)` | seeker | ACTIVE, 2 s throttle, buffered radius | hider id, distance, lat/lng | **`20261210…`** |
| `attempt_catch(game, hider)` | active seeker | fresh fixes, buffered radius, 2 s cooldown | `games` | **`20261210…`** |
| `fetch_seeker_location(game)` | member | ACTIVE, fresh | all seeker positions | `…040000_infected_mode` |
| `fetch_game_zones(game)` | member/host | — | zones as GeoJSON | `…000000_match_lifecycle` |

Internal (not client-callable): `record_game_event` (service role),
`handle_new_user` (auth trigger), `player_locations_guard` (forces the
server timestamp), `purge_locations_on_finish` (deletes locations at the
end), `effective_catch_radius` (helper), `generate_join_code`,
`is_game_member`, `is_game_host`.

## 3. Security model checklist
* RLS **enabled and forced** on every table.
* Table grants: `authenticated` has SELECT only (plus own-profile
  insert/update); `anon` has nothing.
* Every function explicitly `revoke … from public, anon`, then `grant … to authenticated`.
* Every `SECURITY DEFINER` function pins `search_path = public`.
* Freshness uses `server_received_at` (set by trigger to `now()`), never
  the client clock.
* Realtime: only `games`/`game_players` are published, never locations.
  Broadcast messages are treated as untrusted hints.

## 4. Error messages the client relies on
The client maps some errors by text (`game_repository.dart` `_mapJoin`,
`_mapLeave`): "not found", "not joinable", "host cannot leave", "after the
match", "not authenticated", "profile required". **If you reword these in
SQL, update the Dart mapping too** (or move to error codes; see QA report
§4.8).
