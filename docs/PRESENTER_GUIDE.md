# MANHUNT: presenter's guide

Everything you need to explain the app: what it is, how a match plays out,
how the code is organised, and what happens behind each tap. Read it top to
bottom once; the last section is a cheat sheet of likely questions.

To see the whole codebase as a graph, open `../../presentation/code-map.html`
in a browser (made with graphify: every file, class and function, and what
imports or uses what). For a plain-English map with descriptions, run
`node floorplan/serve.mjs` from the `hide and seek` folder.

---

## 1. The pitch (30 seconds)

MANHUNT is hide-and-seek played on real streets. The host draws a play area on
a map, friends join with a 6-letter code, and everyone's phone GPS becomes
their position in the game. The seeker hunts the hiders with the help of
timed "reveals"; the hiders survive by staying hidden and by completing task
zones together. The **server decides everything that matters** (who is
caught, whether a task counts, who won), so nobody can cheat by editing
their phone.

Modes:

| Mode | Who | How it ends |
|---|---|---|
| **Hide & Seek** | 1 seeker vs hiders | Seeker catches everyone, or hiders finish their tasks / outlast the clock |
| **Infected** | Caught hiders become seekers | Everyone infected, or hiders survive / finish tasks |
| **Zombie** | Solo, offline | Walk to a destination while AI zombies chase you |

---

## 2. A match, step by step

1. **Boot.** The app opens on an animated radar-pin logo while it connects to
   Supabase and signs the phone in anonymously (no email or password). First
   time only: pick a display name.
2. **Create.** The host picks a mode, sets timings (match length, hiding time,
   catch radius, reveal interval and length) and draws the **play area** in the
   map editor, on a bright street map (parks, paths and buildings are easy to
   see). They can also draw **restricted zones** (out of bounds). The
   editor also grabs nearby building outlines from Mapbox so task zones are
   never placed where nobody can reach them.
3. **Lobby.** The server makes a 6-letter join code (also shown as a QR code).
   Players join; the host sees them live, can kick people, edit settings, and
   pick the seeker or leave it random. First-timers see the **How to play**
   cards; the `?` button brings them back.
4. **Start.** The server picks the seeker, marks everyone ACTIVE and places
   the **task zones** (section 3). Hiding phase begins: hiders run, the seeker
   waits.
5. **Hunt.** When hiding time ends the hunt starts (sound cue). Every phone
   sends its GPS position every few seconds. The seeker sees:
   - **Reveals:** every N minutes, for N seconds, all hiders show on the map.
     Between reveals, only their last pings fade on the map.
   - **Red task zones** (the ones hiders must eventually visit).
   - **Catch radar:** a red sweep turns inside the seeker's catch radius, so
     they can see exactly how close a hider must be.
   - **Catch button:** when a hider is within the catch radius, a
     "hold 5 s to catch" button appears. The server re-checks the distance.
   - **Hider warning:** while the seeker holds Catch, the hider's phone shows
     "Bilal is catching you!" with a bar filling over the 5 s, plus a buzz and
     the alert sound, so they can still run out of range. It is sent over a
     Supabase Realtime broadcast; a forged one could only show a false
     warning, since the catch itself is checked by the server.
6. **Tasks.** Hiders see every unfinished task zone. Standing inside one shows
   a card: either *hold the zone for 20 s* or a *minigame* (connect the wires,
   sort the colours) that must be solved while standing inside. Finished
   zones disappear for everyone, and the seeker gets an alert when a red one
   is done.
7. **End.** The match ends when: all hiders are caught (seeker wins), hiders
   finish enough tasks including a red one (hiders win), the clock runs out
   (hiders win), the host ends it, or everyone leaves (cleanup closes it).
8. **Results.** Win/lose banner with a sound, every player's line ("Caught
   after 2m 48s", "Not caught · host ended it at 2m 52s") and points.

The host can also **pause**: all timers freeze for everyone.

### Sounds (what the audience will hear)

Every sound is our own, synthesised by `tools/make_sounds.py` (no samples, no
third-party audio). They follow the phone's **media volume** (not the
ringer), never pause the player's own music, and the speaker icon on Home
turns them all off.

| When | Sound |
|---|---|
| Home, creating, joining or waiting in a lobby | Soft looping **setup music** (quiet, 25% volume). Stops when the match starts, the app goes to the background, or sound is off |
| Picking a mode on Home | Mode-select chime |
| Swiping the How to play cards | Card flip |
| Joining a lobby, pressing Start, tapping in a minigame | Tap |
| Match starts (only in its first 15 s, so reopening the app doesn't replay it) | Match start |
| Hiding time ends | Hunt start |
| A reveal window opens | Reveal ping |
| Starting a task / finishing your task | Task start / task done |
| A teammate finishes a task (hiders) | Teammate task |
| A red task is finished (seeker), or the seeker starts catching you (hider) | Red alert |
| Seeker catches someone / you get caught | Catch / caught |
| A catch attempt fails (out of range, etc.) | Failed catch |
| Results screen | Win or lose |

---

## 3. Task zones (the newest feature)

Placed by the server in `start_game`:

- **Red zones: 2** (one more than the number of seekers). Seekers can see them,
  so they are dangerous to visit. Hiders must finish **at least one red**.
- **Green zones:** hiders only. One per required task, so hiders can always
  skip a red zone the seeker is guarding.
- **Required tasks = hiders + 1** (capped at 8), never more than the zones
  that fit. Small areas get fewer zones (one per 3000 m²).
- **Placement** avoids restricted zones and buildings. A zone may sit on a
  building only if the building is big enough to reach from outside.
- **Task types** (`kind`): `hold` (stay 20 s), `wires` and `sort` minigames
  (solve on the phone, at least 6 s, still standing in the zone). The server
  enforces the time and checks the player's last GPS fix is inside the zone,
  both when starting and when finishing.

---

## 4. Architecture

```mermaid
flowchart LR
  subgraph Phone["Flutter app (lib/)"]
    UI["Screens<br/>features/*"] --> Prov["Riverpod providers<br/>core/*/..._providers.dart"]
    Prov --> Repo["GameRepository<br/>core/game/game_repository.dart"]
    Prov --> Loc["LocationService<br/>core/location"]
    UI --> Map["Mapbox map<br/>core/maps"]
    UI --> Snd["SoundService<br/>core/audio"]
  end
  Repo -- "RPC calls (HTTPS)" --> RPC
  Repo -- "Realtime (lobby changes)" --> DB
  subgraph Supabase["Supabase (Postgres + PostGIS)"]
    RPC["SECURITY DEFINER functions<br/>start_game, attempt_catch,<br/>start_task, complete_task, ..."] --> DB[("Tables<br/>games, game_players,<br/>game_zones, player_locations,<br/>game_events, game_task_runs")]
    Cron["pg_cron every 10 min<br/>close_stale_games"] --> DB
  end
```

### The phone side (`nexus/lib/`)

| Folder | What lives there |
|---|---|
| `main.dart` | Shows the animated logo, connects to Supabase, loads sound settings, starts the app |
| `app/` | `router.dart` (every screen's URL), `theme.dart` (colours, fonts, the cream "Oddball" look) |
| `core/auth/` | Anonymous sign-in and the player's name (`playerIdentityProvider`) |
| `core/game/` | **`game_repository.dart`**: the only place that talks to the server. One Dart method per server function. Also the lobby controller (live lobby via Realtime) |
| `core/location/` | GPS stream, permission prompts, fallback when Google's accuracy prompt is declined |
| `core/maps/` | Map styles, zone/polygon models, point-in-polygon maths |
| `core/audio/` | `SoundService`: 15 sound effects plus looping setup music (all made by `tools/make_sounds.py`, no third-party audio) and the on/off switch. `app/router.dart` turns the music on for the create, join and lobby screens |
| `core/widgets/` | Shared pieces: cards, busy button, error state, radar loader |
| `models/` | `GameRecord`, players, sightings, `GameConfig` (mode names and wire values) |
| `features/` | One folder per screen: onboarding, home, game_create, map_editor, join_game, lobby, **match**, results, zombie, tutorial, tasks (minigames) |

**State management** is Riverpod: screens `ref.watch` providers, and
providers hand out the repository and services. **Navigation** is go_router
(`/lobby/:gameId`, `/match/:gameId`, `/results/:gameId`, ...).

### The match screen (`features/match/match_screen.dart`)

The biggest file (about 2,700 lines). Its loop:

- **Every 3 s `_tick()`** calls `sync_match_state` (game row, players, clock),
  then role-specific fetches in parallel: the seeker gets sightings and catch
  candidates, a hider gets the seeker's position and teammates' dots.
- **GPS stream:** each fix updates the blue arrow, warns when out of bounds,
  and is sent to the server (`upsert_player_location`).
- **Every 1 s:** redraws timers and checks the task hold and reveal start.
- Map layers (zones, hiders, seekers, catch radius) are only redrawn when their
  inputs change, to avoid flicker.
- The server's clock is the reference (`server_now`), so phones with wrong
  clocks still agree on timers.

### The server side (`nexus/supabase/migrations/`)

All game rules are SQL functions marked `SECURITY DEFINER`: they run with
full rights but check `auth.uid()` themselves. **Row Level Security** stops
anyone reading tables directly (for example a hider cannot read where other
players are). Key functions:

| Function | Does |
|---|---|
| `create_game`, `join_game` | Make a lobby with a code; join it (rate-limited: 10 wrong codes per 10 min) |
| `start_game` | Pick the seeker, place task zones, start hiding phase |
| `sync_match_state` | One call that advances the phase (hiding → active → finished on timeout) and returns everything the screen needs |
| `upsert_player_location` | Store a GPS fix (fixes worse than 100 m are dropped) |
| `fetch_seeker_view`, `fetch_catch_candidates` | What the seeker may see right now (respecting reveal windows) |
| `attempt_catch` | Server re-checks distance and roles, marks the hider caught, may end the match |
| `start_task`, `complete_task` | Task checks: inside the zone, held long enough, counts toward the team win |
| `pause_game`, `resume_game`, `end_game` | Host controls |
| `score_match` | Points: 1 per 10 s survived, 50 per task, 100 per catch |
| `close_stale_games` (pg_cron) | Closes games nobody is playing any more |

Tables: `profiles`, `games`, `game_players`, `game_zones` (play area,
restricted and task zones, as PostGIS geography), `player_locations`,
`game_events` (an audit trail: caught, task done, finished...),
`game_task_runs`, `game_kicked_players`, `join_attempts`.

### Tools

- `tools/bot_players.py CODE --bots 4 [--no-chase]` fills a lobby with fake
  players that walk around, do tasks and (without `--no-chase`) chase. This
  is how the game is tested on one laptop.
- `tools/make_sounds.py` synthesises the sound effects and the setup music.

---

## 5. Anti-cheat and safety, in one breath

- Phones never decide outcomes; they ask the server, which checks positions,
  distances, timing and roles.
- RLS on every table; anonymous auth means no personal data is collected
  beyond a display name and in-game GPS.
- Join-code guessing is rate limited; game creation is limited per player.
- Abandoned games are closed automatically.

---

## 6. Likely questions

- **"How do you stop someone faking GPS?"** We can't stop a spoofed fix
  entirely; the server ignores fixes worse than 100 m accuracy and checks
  every catch and task server-side. Bluetooth proximity for catches is on the
  roadmap.
- **"Why Supabase?"** Postgres + PostGIS gives real geometry (distances,
  point-in-polygon) inside the database, plus auth and realtime in one
  service.
- **"What happens if a phone loses signal?"** The player shows as
  disconnected; their last position stays. The match continues.
- **"Why do minigames exist?"** Standing still for 20 s is boring and makes
  hiders easy to find; minigames make tasks varied and engaging.
- **"How is it tested?"** 37 automated tests (`flutter test`) plus full matches
  on an emulator against bot players.
- **"Where are the sounds from?"** We generate them ourselves with a Python
  script (`tools/make_sounds.py`), so there are no licensing issues. They play
  on the media channel and don't interrupt the player's music or podcast.
- **"I can't hear anything."** Turn up media volume (not ringer) and check the
  speaker icon on Home. Menus are mostly quiet; the setup music plays on the
  create, join and lobby screens.
