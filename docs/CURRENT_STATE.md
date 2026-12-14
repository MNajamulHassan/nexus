# Current State



This is a live snapshot of what actually exists in the repo, not the plan.
For the original plan, see [`PROJECT_BLUEPRINT.md`](PROJECT_BLUEPRINT.md).
For what's left, see [`TARGET_STATE.md`](TARGET_STATE.md). Priorities come
from the team doc **MANHUNT — Team Onboarding & Roadmap** (Nov 1, 2026).

Everything below is marked **VERIFIED** (read from the current code on
`main`) unless stated otherwise. The live database state was checked on
2026-12-15 through the Supabase migration history, which now lists every
file in `supabase/migrations/`.

## One-line summary

MANHUNT is a GPS multiplayer hide-and-seek game on a live Supabase backend
with Hide & Seek and Infected modes, task zones for hiders, host pause,
end-of-match scoring and server-side cleanup of abandoned games. Released
builds are on GitHub Releases (v1.0.0, v1.1.0).

## Where this stands against the roadmap

The team is in **Phase 0 (setup and audit)**, heading for **Phase 1 (UI
overhaul and pinging rebuild)**. See TARGET_STATE for the phases and gates.

Decided in the onboarding doc, and how the code matches:

- **Name: MANHUNT (was NEXUS).** The in-app name is MANHUNT
  (`NexusTheme.appName`). The Flutter package, project folder, README and
  `NexusTheme` class are still called `nexus`. **VERIFIED**
- **Match screen target: dark navy tactical HUD map** (reference image 1).
  The match screen already uses a navy/cyan HUD with glass cards; whether
  it matches image 1 hasn't been checked. **unverified**
- **Fonts on trial: Rajdhani and Exo 2.** Both are bundled and wired into
  the theme (see UI theme below). **VERIFIED**

Needs work, per the onboarding doc:

- **UI / HCI:** everything outside the match screen needs a full
  overhaul. Flows are confusing and screens don't share a design system.
- **Pinging:** rebuild with reliable timing, clear seeker feedback and the
  server as the source of truth. Today's pings are the reveal windows
  described under Hide & Seek below.
- **Catching:** GPS alone is unreliable at short range, which is why a
  Bluetooth catch is planned (Phase 3).

None of the new hider features (task zones, early win, red zones, taunts
with reveals, group mode) exist in code yet. **VERIFIED**

## Implemented (VERIFIED in code)

- **Auth**: anonymous Supabase auth session per device on first boot, plus
  display-name onboarding (`lib/core/auth/`, `lib/features/onboarding/`).
- **Create / join lobby**: host creates a lobby (mode, timing, catch radius,
  reveal windows, taunts toggle), draws a play area in the map editor
  (`lib/features/map_editor/`), gets a 6-character join code; a second
  device joins by code (`join_game` RPC).
- **Lobby**: live player list, host-only **Edit settings** (reusing the
  Create Game fields), **manual seeker** selection (`seeker_mode`
  `'RANDOM'`/`'MANUAL'` + `seeker_player_id` on `games`, enforced in
  `update_game_settings`/`start_game`), host-only **kick** that is
  **remove-only** — a kicked player can rejoin with the same code
  (`kick_player`/`join_game`, `game_kicked_players` table,
  `was_kicked` RPC distinguishing "you were removed" from "the host
  cancelled").
- **Hide & Seek**: one random or host-chosen seeker, rest hiders; seeker
  catches a hider via a **hold-to-catch** button (`_HoldToCatchButton` in
  `lib/features/match/match_screen.dart`), server-validated by
  `attempt_catch`; eliminated hiders stop being tracked; match ends when no
  active hiders remain or time runs out.
- **Infected**: same match shell, but `attempt_catch` flips a caught hider's
  `role` to `SEEKER` instead of eliminating them (`caught_at` doubles as
  infection time); a hider can see **every** current seeker, not just one
  (`fetch_seeker_location` has no row limit); match ends the same way, with
  a distinct finish reason (`all_infected` vs `all_caught`).
- **Results**: Hide & Seek shows seeker-wins/hiders-win and per-hider
  caught-time or "survived"; Infected shows its own outcome text and a
  Seekers/Survivors listing with each seeker's "Original seeker" or
  "Infected after \<duration\>" line.
- **GPS reliability**: a 5s heartbeat re-sends the last fix so a stationary
  device's server-side freshness doesn't expire; `wakelock_plus` keeps the
  screen on for the whole match; a hider's seeker marker(s) are kept for a
  45s grace window after a poll comes back empty (distinguishes "briefly
  stale" from "actually gone"); client-side jitter smoothing on every
  marker (self, seeker, hider).
- **UI theme**: Rajdhani (headings/labels/buttons/timers) and Exo 2 (body)
  fonts, navy/cyan/glass-card tokens in `lib/app/theme.dart`, wired into
  cards/buttons/inputs/dialogs/snackbars/chips/etc. so every screen inherits
  it.

## Every migration in `supabase/migrations/`

| File | Purpose | Live DB |
|---|---|---|
| `20261004150000_enable_postgis.sql` | Enables PostGIS for polygon and distance checks. | applied |
| `20261004150100_create_core_tables.sql` | `profiles`, `games`, `game_players`, `game_zones`, `player_locations`, `game_events`. | applied |
| `20261004150200_rls_helpers_and_policies.sql` | `is_game_member`/`is_game_host` helpers and RLS on every client-facing table. | applied |
| `20261004150300_authoritative_rpcs.sql` | Original write RPCs (`create_game`, `join_game`, `replace_game_zones`, `upsert_player_location`, ...). | applied |
| `20261004183000_cancel_lobby.sql` | Host-only cancel for a lobby that never started. | applied |
| `20261004190000_lobby_realtime.sql` | Adds `games`/`game_players` to the realtime publication. | applied |
| `20261020000000_match_lifecycle.sql` | `start_game`, `sync_match_state`, `fetch_seeker_view`, `fetch_game_zones`. | applied |
| `20261020010000_manual_catch.sql` | Seeker-triggered `attempt_catch` + `fetch_catch_candidates`. | applied |
| `20261020020000_seeker_visibility_and_catch_radius.sql` | Catch candidates use the host catch radius. | applied |
| `20261020030000_fix_seeker_view_ambiguity.sql` | Fixes a column/variable name clash in `fetch_seeker_view`. | applied |
| `20261021000000_catch_candidate_locations.sql` | Catch candidates include coordinates. | applied |
| `20261021010000_security_hardening.sql` | Grant lockdown, location plausibility checks, cooldowns, 12-player cap. | applied |
| `20261021020000_lobby_management.sql` | `update_game_settings`, `kick_player`, manual seeker choice. | applied |
| `20261021030000_kick_is_remove_only.sql` | Kick removes only; rejoin clears the kick. | applied |
| `20261021040000_infected_mode.sql` | Infected mode. | applied |
| `20261210000000_finalize_mvp_hardening.sql` | Settings/name bounds, accuracy-aware catch distance, disconnects, `end_game`, location purge, stronger join codes. | applied |
| `20261213000000_remaining_bug_fixes.sql` | Durable catch cooldown, 300 s seeker disconnect grace, `server_now()`. | applied |
| `20261213180338_task_zones.sql` | Task zones hiders hold for 20 s; seekers are alerted. | applied |
| `20261213180616_lock_spatial_ref_sys.sql` | Locks down `spatial_ref_sys`. | applied |
| `20261214182153_auto_task_zones.sql` | Server places task zones automatically. | applied |
| `20261214191028_hider_teammates.sql` | Hiders see each other (`fetch_hider_teammates`). | applied |
| `20261214201144_red_green_task_zones.sql` | Red/green task zones, building footprints, `tasks_done` win. | applied |
| `20261215000000_pause_scoring_limits_cleanup.sql` | Host pause/resume, end-of-match scores, create/join rate limits, pg_cron cleanup of abandoned games. | **pending** |

"Applied" is read from the live migration history (`supabase_migrations.schema_migrations`).
New migrations should be applied with `supabase db push` so the history stays in sync.

## Security model (plain language, VERIFIED in the migrations above)

- Row-Level Security is enabled on every client-facing table.
- `player_locations` is readable only by its own owner via RLS — the seeker
  never reads hider coordinates from the table directly, only through
  `fetch_seeker_view`/`fetch_catch_candidates`, which apply their own
  role/reveal-window/freshness checks.
- Every write goes through a `SECURITY DEFINER` RPC, never a direct table
  insert/update from the client.
- `anon` has no `EXECUTE` on any app-facing function (Supabase's default
  privileges grant EXECUTE to `anon`/`authenticated` directly on new
  functions, independent of the `public` role, so every function
  explicitly revokes from `public, anon` and grants only to
  `authenticated`).
- Location plausibility checks in `upsert_player_location`: accuracy must
  be present and `<= 100m`; implied speed since the previous fix (jitter-
  adjusted by subtracting both fixes' accuracy radii) must be `<= 12 m/s`
  within a 60s window.
- Freshness is judged on the server clock (`server_received_at`), never the
  client-supplied `client_timestamp` (which is attacker-controlled and
  stored for display only).
- `attempt_catch` fails closed: a missing or >30s-stale location fix for
  either party blocks the catch instead of silently skipping the distance
  check.
- Rate limits: a 2s cooldown per seeker on catch attempts (not durable
  across a *failed* attempt — see Known limitations), a 2s throttle per
  seeker on catch-candidate scans.
- `games.max_players` caps a lobby at 12 (enforced in `join_game`).

## Lobby realtime mechanism (VERIFIED)

Postgres Changes (`onPostgresChanges` in `game_repository.dart`'s
`subscribeLobby`) is wired up but does not reliably fire — the live
project's `supabase_realtime` publication was found empty during this
project's work, meaning the `alter publication ... add table` statements in
`20261004190000_lobby_realtime.sql` either were never applied or were reset
afterward (unverified which). The mechanism that actually works today is:
an explicit Realtime **Broadcast** (`lobby_changed` event) the client sends
right after a successful `join_game`/`leave_game`/`cancel_lobby`/
`kick_player`/`update_game_settings`/`start_game` RPC call, plus an
unconditional **4-second polling timer** in `LobbyController` as the
fallback that guarantees eventual consistency regardless of realtime state.

## Known limitations

- **`set_player_ready` has no client wrapper**; the `READY` status is unused.
- **`games.settings` blob is unused**; `update_game_settings` ignores `p_settings`.
- **Taunts are not implemented**; the setting is stored but hidden in the UI.
- **Pause is host-only** and freezes the clock for everyone; there is no
  per-player pause budget (`game_players.pause_used_seconds` is unused).
- **Out-of-bounds is a warning only**: players outside the play area or in a
  restricted zone see a HUD message, but the server does not penalise them.
- **Scores** (+1 per 10 s a hider stays free, +50 per task, +100 per catch)
  are computed once when a match finishes and shown on Results.
- **`headingDegrees` is GPS course-over-ground**, only meaningful while moving.
- **Zombie Mode** is a separate, fully local single-player feature.
- **Debug screens are gated behind `kDebugMode`.**
- **Release builds are signed with the debug key** and use the
  `com.example.nexus` package name; both must change before a Play Store release.

## Syllabus coverage (implicit-animation widgets added for the UI-polish pass)

**AnimatedContainer**
- `lib/features/game_create/game_settings_form.dart:159` — mode card border/background eases between selected and unselected.
- `lib/features/lobby/lobby_screen.dart:742` — settings summary card's border flashes accent then eases back ~800ms after a settings change.
- `lib/features/match/match_screen.dart:1292` — hold-to-catch button's border eases between idle and actively-held.
- `lib/features/match/match_screen.dart:1617` — legend panel's background shape/radius eases between collapsed and expanded.

**AnimatedCrossFade**
- `lib/features/home/home_screen.dart:90` — name block ("name set" vs "no name yet").
- `lib/features/game_create/create_game_screen.dart:198` — play-area status/error text.
- `lib/features/join_game/join_game_screen.dart:103` — join-code error text.
- `lib/features/lobby/lobby_screen.dart:555` — Start Match button vs "waiting for players" card.
- `lib/features/match/match_screen.dart:1624` — legend's collapsed icon vs full panel.

**AnimatedOpacity**
- `lib/features/lobby/lobby_screen.dart:684` — realtime banner dims while not fully connected.
- `lib/features/match/match_screen.dart:1104` — catch/infection banner fade.
- `lib/features/match/match_screen.dart:1036` and `:1187` — pre-existing intro-reveal fades (not new; the catch banner above reuses their duration/curve).

Line numbers VERIFIED by grep against `development` at the time of writing;
they will drift with future edits.
