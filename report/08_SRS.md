# Software Requirements Specification — MANHUNT (Nexus)

| | |
|---|---|
| Version | 1.0 (MVP finalization) |
| Date | 2026-12-10 |
| Branch | `Alrayyan` |
| Related | [`PROJECT_BLUEPRINT.md`](../docs/PROJECT_BLUEPRINT.md) (original vision), [`07_CURRENT_STATE.md`](07_CURRENT_STATE.md), [`TARGET_STATE.md`](../docs/TARGET_STATE.md), [`09_QA_AUDIT_REPORT.md`](09_QA_AUDIT_REPORT.md) |

Status legend used throughout: **Done** (implemented and in code), **Partial**, **Not built**, **Out of scope**.

---

## 1. Introduction

### 1.1 Purpose
This SRS defines what MANHUNT must do to count as a finished Android MVP. It
turns the blueprint's product vision into testable requirements, records
which are met, and gives each one an acceptance test. It is written for the
developer, testers and anyone reviewing the project.

### 1.2 Product scope
MANHUNT is a real-world multiplayer GPS game. A host draws a play area on a
satellite map, players join a lobby by code or QR, and the match runs on a
dark tactical map. Players physically move around. The Supabase/PostGIS
backend is authoritative: it assigns roles, decides catches and infections,
controls hider reveals, and ends the match.

Modes in this release: **Hide & Seek** and **Infected**. **Zombie Mode** is
a separate single-player local mode and is not covered by the multiplayer
requirements.

### 1.3 Definitions

| Term | Meaning |
|---|---|
| Host | Player who created the lobby. Only the host can edit settings, kick players, start the match or end it. |
| Seeker / Hider | Match roles (`game_players.role`). In Infected mode, a caught hider becomes a seeker. |
| Hiding phase | Time from `started_at` to `started_at + hiding_duration`. Catches are not possible yet. |
| Reveal window | During the hunt, every `reveal_interval` seconds the seekers see hider positions for `reveal_duration` seconds. |
| Catch radius | Host-set distance (5–100 m). The server adds a GPS-accuracy buffer of up to 20 m per player. |
| Fresh fix | A location the server received within the last 30 s, judged by the server's clock. |
| RPC | A `SECURITY DEFINER` Postgres function called through Supabase. This is the only way clients write data. |

### 1.4 References
Flutter 3.x / Dart ^3.13, Riverpod 3, GoRouter 18, `supabase_flutter` 2.18,
`mapbox_maps_flutter` 3, `geolocator` 14, PostGIS.

---

## 2. Overall description

### 2.1 Product perspective
```
Flutter Android client ──HTTPS (PostgREST RPC)──► Supabase Postgres + PostGIS
        │                                                │ RLS on every table
        └──── Realtime (lobby broadcast, hint only) ─────┘
Mapbox: satellite style (map editor), tactical style (match)
```
Clients send only observations: GPS fixes, plus "I want to catch X" after a
5-second hold. Every state change goes through a server RPC that
re-validates it.

### 2.2 User classes
* **Host**: creates and configures matches, usually the organizer.
* **Player**: joins by code or QR and plays a role.
* **Operator/developer**: applies migrations and builds releases.

### 2.3 Operating environment
Android 8+ phones with GPS and network access. iOS is out of scope for this
MVP. Supabase cloud project with anonymous auth and PostGIS enabled.

### 2.4 Constraints
* No secrets in the repo. Config comes from `env/dev.json` through `--dart-define-from-file`.
* The server is authoritative for roles, catches, infections, timers and match state.
* Hidden precise locations are never readable by clients that are not allowed to see them.
* Migrations are applied in filename order through the Supabase SQL editor.

### 2.5 Assumptions
Players are friends; the threat model is "a friend modifying their own
client", not a determined attacker. Matches are outdoors with GPS accuracy
of 100 m or better.

---

## 3. Functional requirements

### 3.1 Identity & onboarding

| ID | Requirement | Status | Acceptance test |
|---|---|---|---|
| FR-ID-1 | On first launch the app signs in anonymously and reuses the persisted session after that. | Done | Fresh install, then the Home screen appears without a sign-in form. Relaunch: the same user id. |
| FR-ID-2 | The user must pick a display name of 2–24 characters that is not "Player" before reaching Home. | Done | Router redirects to `/choose-name` while the name is a placeholder. |
| FR-ID-3 | The server enforces the display-name length (1–24 after trim). | **Done (this branch)** | A direct PostgREST update with 100 characters is rejected by `profiles_display_name_length`. |
| FR-ID-4 | Auth and network failures show a retryable error, not a crash. | Done | Airplane mode at boot shows the error state with Retry. |

### 3.2 Lobby creation & play area

| ID | Requirement | Status | Acceptance test |
|---|---|---|---|
| FR-LB-1 | The host picks a mode (Hide & Seek / Infected), timings, catch radius, reveal interval/duration and taunts. | Done | Create Game form. |
| FR-LB-2 | Settings are validated on the client and on the server: hiding 10–3600 s, match 60–14400 s, radius 5–100 m, reveal interval 30–3600 s, reveal duration 5–600 s and shorter than the interval. | **Done (this branch)** | `test/game_config_test.dart`; the `games_settings_bounds` CHECK rejects out-of-range RPC calls. |
| FR-LB-3 | The host draws exactly one playable polygon and optional restricted polygons inside it, on a satellite map. | Done | Map editor; `replace_game_zones` rejects zero or two playable areas, or a restricted zone outside the playable area. |
| FR-LB-4 | If saving the zones fails after the lobby row exists, the lobby is rolled back. | Done | `LobbyService.createLobby` then `cancel_lobby`. |
| FR-LB-5 | The server generates a unique 6-character join code from an unambiguous alphabet. | **Done (this branch)** | `generate_join_code` uses `A–Z, 2–9` without 0/O/1/I/L. |
| FR-LB-6 | The lobby shows the join code as text, with a copy button and a QR code. | **Done (this branch)** | Lobby → QR icon → dialog with `manhunt:join:<CODE>`. |

### 3.3 Joining & lobby management

| ID | Requirement | Status | Acceptance test |
|---|---|---|---|
| FR-JN-1 | A player joins by typing the code. | Done | Join screen. |
| FR-JN-2 | A player joins by scanning the host's QR code. QR codes from other apps are ignored. | **Done (this branch)** | Join → "Scan QR code"; `JoinQr.decode` tests. |
| FR-JN-3 | A lobby holds at most `max_players` (12), and concurrent joins cannot exceed it. | **Done (this branch)** | `join_game` locks the game row (`for update`). |
| FR-JN-4 | The lobby list updates live: realtime broadcast as a hint, plus a 4 s poll as a fallback. | Done | Two devices; join/leave shows up within 4 s. |
| FR-JN-5 | A realtime message alone can never eject players from the lobby. | **Done (this branch)** | A forged `lobby_changed {reason: cancelled}` only triggers a reload; players leave only if the game row is really gone. |
| FR-JN-6 | The host can edit settings, choose RANDOM or MANUAL seeker, and kick players. A kicked player sees "You were removed" and may rejoin. | Done | Lobby host controls. |
| FR-JN-7 | Non-hosts can leave the lobby. The host cancels instead. | Done | |
| FR-JN-8 | Ready-check before start (`set_player_ready`). | Not built | See TARGET_STATE #5. |

### 3.4 Match lifecycle

| ID | Requirement | Status | Acceptance test |
|---|---|---|---|
| FR-MT-1 | Only the host can start, with at least 2 players. The server assigns roles (random, or the manually chosen seeker). | Done | `start_game`. |
| FR-MT-2 | State machine `LOBBY → HIDING_PHASE → ACTIVE → FINISHED`, advanced lazily by `sync_match_state` against the server clock. | Done | |
| FR-MT-3 | The match ends when no ACTIVE hiders remain (`all_caught` / `all_infected`), when no seeker is connected (`no_seekers`), or at the time limit (`timeout`). | **Done (this branch)** | `sync_match_state` reasons are mode-aware. |
| FR-MT-4 | The host can end a running match manually. | **Done (this branch)** | Host sees an End-match button, then `end_game` (reason `host_ended`). |
| FR-MT-5 | A player who stops reporting for 120 s becomes `DISCONNECTED` and stops blocking the match. Reporting again restores them to `ACTIVE`. | **Done (this branch)** | Join, then kill the app: after the hunt starts, the match is no longer stuck on that player. |
| FR-MT-6 | All clients move to Results when the match finishes. | Done | |

### 3.5 Location engine

| ID | Requirement | Status | Acceptance test |
|---|---|---|---|
| FR-LC-1 | During a match the device reports high-accuracy fixes about every 3 s, including with the screen off (Android foreground service with a persistent notification). | **Done (this branch)** | `LocationService.matchLocationSettings`; `test/location_settings_test.dart`. |
| FR-LC-2 | The server accepts a fix only during `HIDING_PHASE`/`ACTIVE`, only from members who are not eliminated, and only with accuracy of 100 m or better. | **Done (this branch)** | `upsert_player_location`. |
| FR-LC-3 | The server rejects fixes that imply more than 12 m/s (jitter-adjusted), with no time window that resets the check. | **Done (this branch)** | |
| FR-LC-4 | The client never re-sends a fix older than 20 s as a heartbeat. It warns the player when GPS is weak (>100 m), approximate-only, switched off, or when permission is revoked mid-match. | **Done (this branch)** | Match HUD location notice. |
| FR-LC-5 | Location rows are deleted when a match finishes. | **Done (this branch)** | Trigger `games_purge_locations_on_finish`. |

### 3.6 Visibility, reveal & catching

| ID | Requirement | Status | Acceptance test |
|---|---|---|---|
| FR-VS-1 | Seekers see ACTIVE hider positions only during reveal windows (`fetch_seeker_view`). | Done | |
| FR-VS-2 | Hiders see every current seeker's fresh position (`fetch_seeker_location`). | Done | Design choice; see QA report §5. |
| FR-VS-3 | A seeker sees "catch candidates" within catch radius plus the accuracy buffer, at most one scan per 2 s. | Done (buffer added on this branch) | |
| FR-VS-4 | A catch requires a 5 s hold. The server re-checks role, target, freshness (30 s) and distance against the same buffered radius. | **Done (this branch)** | The flat 100 m backstop is gone; it's the radius + ≤40 m. |
| FR-VS-5 | Hide & Seek: a caught hider is eliminated. Infected: a caught hider becomes a seeker (`infected_at` is set). | Done | |

### 3.7 Results

| ID | Requirement | Status |
|---|---|---|
| FR-RS-1 | Show the winner side and each player's outcome (caught after X, survived, infected after X, disconnected). | Done |
| FR-RS-2 | Scores, taunt counts and rankings (blueprint §22). | Not built |

### 3.8 Blueprint MVP features not built (deferred)
Taunts (FR-TN), boundary enforcement and grace/disqualify (FR-BD), pause
system (FR-PS), scoring (FR-RS-2), ready flow (FR-JN-8), deep links. Each
one is listed with its fix in [`TARGET_STATE.md`](../docs/TARGET_STATE.md).

---

## 4. Non-functional requirements

| ID | Category | Requirement | Status |
|---|---|---|---|
| NFR-SEC-1 | Security | RLS on every client-facing table. No direct client writes. `anon` has no EXECUTE on app functions. | Done |
| NFR-SEC-2 | Security | Every server rule that matters is enforced on the server, not only in the client (settings, name length, catch distance). | **Done (this branch)** |
| NFR-SEC-3 | Security | Realtime payloads are never trusted for state changes. | **Done (this branch)** |
| NFR-PRV-1 | Privacy | Location is collected only during a live match and deleted when it finishes. A visible notification is shown while tracking. | **Done (this branch)** |
| NFR-REL-1 | Reliability | A player crashing or quitting cannot leave a match unfinishable. | **Done (this branch)** |
| NFR-REL-2 | Reliability | Client polling never applies out-of-order snapshots (single in-flight tick). | **Done (this branch)** |
| NFR-PERF-1 | Performance | Per player: about 1 sync + 1 player fetch every 3 s, 1 location upsert every 3 s, and for seekers 2 extra visibility calls. 12 players is about 20 req/s, which is fine on the Supabase free tier. | Done |
| NFR-UX-1 | Usability | Every screen renders at 360×640 without overflow. | Done (widget tests) |
| NFR-MNT-1 | Maintainability | `flutter analyze` clean. Every migration is idempotent and has a read-only verification script. | Done |
| NFR-PORT-1 | Portability | Android first. iOS needs Info.plist permission strings and testing. | Out of scope |

---

## 5. External interfaces

### 5.1 Server RPCs (current signatures)
| RPC | Caller | Purpose |
|---|---|---|
| `create_game(mode, hiding, match, radius, reveal_interval, reveal_duration, taunts, settings)` | any | Create a lobby; the caller becomes host and a member. |
| `replace_game_zones(game_id, zones jsonb)` | host, lobby | Set the playable and restricted polygons. |
| `join_game(code)` / `leave_game(id)` / `cancel_lobby(id)` | player / player / host | Lobby membership. |
| `update_game_settings(...)` / `kick_player(id, player)` / `was_kicked(id)` | host / host / player | Lobby management. |
| `start_game(id)` / `end_game(id)` | host | Start or end the match. |
| `sync_match_state(id)` | member | Lazy state tick. |
| `upsert_player_location(id, lat, lng, acc, heading, speed, ts)` | member, live match | Report GPS. |
| `fetch_seeker_view(id)` / `fetch_catch_candidates(id)` / `attempt_catch(id, hider)` | seeker | Reveals, candidates, catching. |
| `fetch_seeker_location(id)` / `fetch_game_zones(id)` | member | Seeker markers, map zones. |

### 5.2 Realtime
Topic `lobby:<gameId>`, event `lobby_changed`. This is a **hint only**:
receivers reload from the database.

### 5.3 Device
Location (fine), foreground service (location), notifications, camera (QR scan, added by `mobile_scanner`), wake lock.

---

## 6. Data model (summary)
`profiles`, `games` (+ `seeker_mode`, `seeker_player_id`, `max_players`),
`game_players` (role, status, caught/infected timestamps, cooldown
columns), `game_zones` (geography polygons), `player_locations` (latest fix
only, deleted when the match ends), `game_events` (append-only),
`game_kicked_players`. Full DDL is in `supabase/migrations/`.

---

## 7. Release checklist (definition of done for the MVP)

- [x] `flutter analyze` → no issues
- [x] `flutter test` → all pass (15 tests)
- [ ] Apply `20261210000000_finalize_mvp_hardening.sql` to the live project and run its verification script
- [ ] Confirm `supabase_realtime` publication contains `games` and `game_players` (CURRENT_STATE notes it was empty)
- [ ] Two-phone field test: Hide & Seek full match, Infected full match, host end, kill-app disconnect, screen-off tracking
- [ ] Three-phone Infected test (multi-seeker markers)
- [ ] Change `applicationId` from `com.example.nexus`, create a release keystore (release currently signs with the debug key)
- [ ] Restrict the Mapbox public token to the app's package and signing certificate
