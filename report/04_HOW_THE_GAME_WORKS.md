# 04 — How the Game Works (End to End)

This document follows one match through every screen, and shows which
code and which server function handle each step.

## Step 0 — First launch
| What the user sees | What happens |
|---|---|
| Splash/boot | `PlayerIdentityController` → `AuthService.ensureSignedIn()` reuses the stored session or calls `signInAnonymously()`. A DB trigger (`handle_new_user`) creates a `profiles` row named "Player". |
| "Choose your name" | The router forces `/choose-name` while the name is a placeholder. `ProfileRepository.updateDisplayName` updates `profiles.display_name` (2–24 characters; the DB enforces at most 24). |
| Home | Create Game · Join Game · Zombie Mode (Solo) · Edit Name |

## Step 1 — Host creates a game
1. **Create Game screen** (`features/game_create/`): choose the mode,
   timings, catch radius, reveal interval/duration and taunts.
   `GameConfig.validateSettings` checks the same bounds the DB enforces.
2. **Map editor** (`features/map_editor/`): on a satellite-streets map the
   host taps points to draw the **playable polygon**, and optionally
   **restricted polygons** inside it. `PolygonService.validateForConfirm`
   rejects fewer than 3 points, duplicate points, and restricted zones
   outside the play area.
3. **Create Lobby** → `LobbyService.createLobby`:
   * `create_game` RPC → inserts the `games` row (status `LOBBY`), makes the
     host a member and generates the join code;
   * `replace_game_zones` RPC → stores the polygons as PostGIS geography;
   * if the zones fail, `cancel_lobby` deletes the half-made lobby.

## Step 2 — Players join
* **By code:** Join screen → `join_game(code)`. The server checks the game
  is still in the lobby, the lobby isn't full (12), and clears any
  "kicked" marker.
* **By QR:** the host taps the QR icon in the lobby (payload
  `manhunt:join:CODE`). The player taps *Scan QR code* on the Join screen.
* The lobby list refreshes from a realtime broadcast or the 4 s poll.
* The host can **edit settings**, choose **Random/Manual seeker**, **kick**
  players (they may rejoin), or **cancel** the lobby. Players can **leave**.

## Step 3 — Start
Host taps **Start Match** → `start_game`:
* requires ≥2 players;
* picks the seeker (random, or the host's manual pick);
* sets everyone to `ACTIVE`, with role `SEEKER` or `HIDER`;
* game status becomes `HIDING_PHASE`, and `started_at` is set to now.
Every phone in the lobby sees the new status and navigates to `/match/:id`.

## Step 4 — The match loop (on every phone)

| Loop | Interval | Calls | Purpose |
|---|---|---|---|
| GPS stream | ~3 s (Android foreground service) | `upsert_player_location` | Report a fresh position |
| Heartbeat | 5 s | `upsert_player_location` | Re-send only if the last real fix is under 20 s old |
| Tick | 3 s (one at a time) | `sync_match_state`, then a read of `game_players` | Advance phase, detect catches and infections, detect the end |
| Seeker visibility | each tick, hunt only | `fetch_seeker_view`, `fetch_catch_candidates` | Reveal-window hider markers; who is in catch range |
| Hider visibility | each tick, hunt only | `fetch_seeker_location` | Where the seeker(s) are |
| Display | 1 s | none | Countdown timers |

**Hiding phase** (`hiding_duration` seconds): no catches and no reveals.
Hiders move away.

**Hunt** (`ACTIVE`, `match_duration` seconds):
* Every `reveal_interval` seconds, for `reveal_duration` seconds, seekers
  see all active hiders (`fetch_seeker_view` returns rows only inside that
  window).
* `fetch_catch_candidates` lists hiders within
  `catch_radius + min(accuracy,20) + min(accuracy,20)` metres of the
  seeker. Each one gets a **hold-to-catch** button.
* Holding it for 5 s calls `attempt_catch(hider)`. The server re-validates
  everything and then:
  * **Hide & Seek**: the hider becomes `ELIMINATED` (the event is `PLAYER_CAUGHT`);
  * **Infected**: the hider's role becomes `SEEKER` (`PLAYER_INFECTED`).
* Every phone's next tick sees the change and shows a banner ("X was
  caught!" / "You were infected").

**Disconnections:** a player with no fix for 120 s becomes `DISCONNECTED`
and stops counting toward "hiders left". Reporting again sets them back to
`ACTIVE`.

## Step 5 — The end
`FINISHED` is set by whichever comes first:

| Reason | Set by |
|---|---|
| `all_caught` / `all_infected` | `attempt_catch` (last hider) or `sync_match_state` |
| `no_seekers` | `sync_match_state` (every seeker disconnected) |
| `timeout` | `sync_match_state` once `started_at + hiding + match` has passed |
| `host_ended` | `end_game` (host's End-match button) |

A trigger then **deletes all `player_locations` rows** for that game. Each
phone stops its timers and GPS, releases the wakelock and goes to
`/results/:id`.

## Step 6 — Results
`results_screen.dart` loads the game and players and shows:
* the winner side (seekers if no active hiders remain, otherwise the hiders);
* Hide & Seek: the seeker, then hiders sorted by survival time ("Caught after
  4:12", "Survived the whole match", "Disconnected");
* Infected: the original seeker, everyone infected (with infection time),
  and survivors.

## Zombie Mode (solo)
Entirely local (`features/zombie/`). Zombies patrol, investigate and hunt
around your real GPS position while you walk to a destination. It uses no
server and is not part of the multiplayer rules.
