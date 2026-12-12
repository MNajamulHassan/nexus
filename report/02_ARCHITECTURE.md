# 02 — Architecture

## 1. System diagram

```
┌────────────────────────── Android phone (Flutter) ──────────────────────────┐
│  UI screens (lib/features/*)                                                  │
│     │  Riverpod providers / controllers                                       │
│     ▼                                                                         │
│  Services & repositories (lib/core/*)                                         │
│     ├─ AuthService / ProfileRepository ── anonymous login + display name      │
│     ├─ GameRepository / LobbyService ──── every game RPC + lobby realtime     │
│     ├─ LocationService ────────────────── GPS stream (foreground service)     │
│     └─ PolygonService / MapStyleService ─ geometry + map styles               │
└───────────┬───────────────────────────────┬──────────────────┬───────────────┘
            │ HTTPS: PostgREST RPC calls     │ WebSocket         │ HTTPS tiles
            ▼                               ▼                   ▼
┌──────────────────── Supabase ───────────────────────┐   ┌──────────────┐
│ Auth (anonymous users)                               │   │   Mapbox     │
│ PostgreSQL + PostGIS                                 │   │  styles/tiles│
│   tables  — RLS on, clients have read-only grants    │   └──────────────┘
│   RPCs    — SECURITY DEFINER functions = all writes  │
│   trigger — purge locations when a match finishes    │
│ Realtime — "lobby:<id>" broadcast (hint to reload)   │
└──────────────────────────────────────────────────────┘
```

## 2. Key architectural decisions

| Decision | Why | Consequence |
|---|---|---|
| **All writes go through Postgres RPCs** (`SECURITY DEFINER`) | Clients can't be trusted; RPCs re-check role, state, distance and time on the server | No custom backend server is needed. The business rules live in SQL migrations. |
| **RLS + revoked table grants** | Defence in depth: even if an RPC were missing, clients can only `SELECT` what policies allow | `player_locations` is readable only by its owner; others see positions only through role-checked RPCs |
| **Lazy state machine** (`sync_match_state`) | No cron or Edge Function needed; any client's poll advances the phase using the server clock | Phase changes happen on the next poll (≤3 s late). They're idempotent and safe to call from every phone. |
| **Polling + realtime hint** | The `supabase_realtime` publication was unreliable on the live project | Lobby polls every 4 s; the match polls every 3 s. Broadcasts only speed up a reload. |
| **Latest-fix-only location table** | Privacy and simplicity | No location history; rows are deleted at match end |
| **PostGIS `geography`** | Distances in real metres on the globe | `ST_DWithin` and `ST_Distance` are used for catches and speed checks |
| **Riverpod providers as DI** | Easy overrides in tests | `GameRepository`, `LocationService` etc. are plain classes behind providers |

## 3. Client layers

```
features/   Screens. Hold UI state; call controllers/repositories.
core/       Framework-free-ish services: auth, game, location, maps, widgets.
models/     Plain data classes parsed from DB rows (GameRecord, GamePlayerRecord…).
app/        App shell: router (auth redirects), theme, debug flags.
```

* **Navigation** (`lib/app/router.dart`): `/boot` → (`/choose-name`) → `/`
  (Home) → `/create-game` → `/map-editor` → `/lobby/:id` → `/match/:id` →
  `/results/:id`. Also `/join-game` and `/zombie-mode`. The router redirects
  anyone without an identity to `/boot`, and anyone without a display name
  to `/choose-name`.
* **Lobby state**: `LobbyController` (`AsyncNotifier.family`) combines a
  realtime subscription, a 200 ms debounce and a 4 s safety poll.
* **Match state**: kept inside `_MatchScreenState` (a 3 s tick loop, a GPS
  stream, a 5 s heartbeat, and Mapbox annotation managers). This is the
  biggest refactoring candidate (see the QA report §4.7).

## 4. Match state machine (server)

```
 create_game        start_game          sync_match_state            attempt_catch / sync / end_game
  ┌──────┐  host   ┌──────────────┐ hiding time ┌────────┐  all caught | no seekers |  ┌──────────┐
  │LOBBY │ ──────► │ HIDING_PHASE │ ──────────► │ ACTIVE │  timeout | host ended  ──►  │ FINISHED │
  └──────┘         └──────────────┘   elapsed   └────────┘                             └──────────┘
     │ cancel_lobby → row deleted                                                         │
     ▼                                                                       locations purged (trigger)
```

Player status (separate from role):
`JOINED → ACTIVE → (ELIMINATED | DISCONNECTED ⇄ ACTIVE)`.
`READY`, `PAUSED`, `OUT_OF_BOUNDS` and `FINISHED` exist in the schema for
future features.

## 5. Trust boundaries

| Data from the phone | What the server does with it |
|---|---|
| GPS fix | Accepted only during a live match, accuracy ≤100 m, implied speed ≤12 m/s; the server clock decides freshness |
| "Catch hider X" | Re-checks: caller is an active seeker, X is an active hider, both fixes ≤30 s old, distance ≤ radius + accuracy buffer, 2 s cooldown |
| Settings | DB CHECK constraints bound every value |
| Realtime broadcast | Never trusted; it only triggers a re-read from the DB |
| `client_timestamp` | Stored for display only; never used for any decision |
