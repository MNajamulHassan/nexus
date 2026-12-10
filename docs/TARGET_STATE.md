# Target State

Last updated: 2026-12-10

What's next. The source of truth for priorities is the team doc
**MANHUNT — Team Onboarding & Roadmap** (Nov 1, 2026). This file restates
it against the code. For what's already built, see
[`CURRENT_STATE.md`](CURRENT_STATE.md), including its Known limitations
section.

## The direction in one paragraph

MANHUNT is real-world hide-and-seek on phones. What sets it apart is that
**hiders get goals, not just a place to sit**: every new feature makes a
hider choose between staying safe and taking a risk for a reward. The base
game exists, but **the UI and the pinging system are rebuilt before any
new feature goes in.** Each phase starts only once the gate before it is
met.

Core loop: the match starts → hiders get a head start → the seeker gets
pings → hiders hide, move or do tasks → the match ends when everyone is
caught, time runs out, or hiders finish their tasks.

## Roadmap: 5 phases, 4 gates

### Phase 0: Setup and audit

- Agree on stack, roles and branch rules.
- Everyone builds and runs the app on their own phone.
- Audit the current code per workstream.
- Define design tokens: colours, type, spacing, components. (A first set
  already exists in `lib/app/theme.dart`; the audit decides whether it
  stays.)

**Gate:** everyone runs the app, audit notes are written, open questions
are answered.

### Phase 1: Clean core, UI overhaul and pinging (current priority)

- **UI / HCI overhaul.** Rebuild every screen outside the match screen on
  one design system. Flows are confusing today and screens don't share a
  design system.
- **HUD match screen.** Build it to match reference image 1: a dark navy
  tactical HUD map.
- **Pinging rebuild.** Server as the source of truth, reliable timing,
  clear seeker feedback, validated catches. Today's "pings" are the reveal
  windows (`reveal_interval_seconds` / `reveal_duration_seconds`, read via
  `fetch_seeker_view`).

Known issues that fit under "validated catches" and a clean core:

- Accuracy-aware catch tolerance: `fetch_catch_candidates`'s `ST_DWithin`
  check doesn't buffer for either party's GPS accuracy, so results flicker
  near the boundary. Add a capped buffer (e.g. `least(accuracy, 20)` per
  party).
- Durable catch cooldown: `attempt_catch`'s 2s cooldown only survives a
  *successful* catch, because failure is signalled by raising (which rolls
  back the cooldown write). Fix with a result value instead of an
  exception, or a separate transaction for the cooldown write.
- The flat 100m catch backstop in `attempt_catch` ignores the game's
  `catch_radius_meters`.
- Catch radius bounds (5–100m) are enforced on the client only.
- Ready flow: `set_player_ready` has no Dart caller. Wire it into the
  lobby or remove the RPC and the `READY` status.
- Tests for match/lobby RPCs: server logic has only been checked by
  reading, never by running pgTAP or integration tests against a database.

**Gate:** a full match plays end to end on 3+ phones with no blocking
bugs. (So far only 2 phones have been tested; see CURRENT_STATE.)

### Phase 2: Task zones

- Zones on the hider's map. Entering one opens a puzzle or mini-task on
  the phone.
- 3 to 4 task types, short (5–15s, safe) and long (30–60s, worth more but
  exposed).
- Zone radius 15–25m to absorb GPS drift. The hider must stay inside until
  the task is done; leaving cancels it.
- Zones are single-use or on cooldown; new ones spawn mid-match.
- Server-side task validation.
- Seeker is alerted when a task completes (the zone, not the hider). Each
  completion can shorten the ping interval.
- Early win: finishing N tasks wins the match for hiders. N is tuned in
  playtests.
- Every task type needs an accessible fallback that doesn't depend on
  colour vision or fine motor control.

**Gate:** an outdoor playtest where tasks complete without false cancels
and the early win feels fair.

### Phase 3: Red zones, taunts, Bluetooth catch

- **Red zones:** high-value zones the seeker can also see. 2–3× reward,
  longer task. The seeker sees the zone but not who is in it until the
  task is half done.
- **Taunts:** a hider sends a sound, emote or message to the seeker. It
  briefly reveals a fuzzy 50–100m circle in exchange for bonus points.
  Cooldown plus a per-match cap. (A `taunts_enabled` setting exists today;
  nothing else is built.)
- **Bluetooth catch** (still unconfirmed whether it's needed): confirm a
  catch by phone-to-phone proximity where GPS fails, e.g. different floors
  of the same building. Earlier technical notes: use BLE signal strength
  (RSSI) as a first check, then a rotating per-device token exchanged over
  BLE so a replayed signal can't fake proximity. GPS stays the fallback.

**Gate:** balance playtests show neither side wins too easily.

### Phase 4: Group mode and beta

- Team play where tasks give points instead of an early win. Taunts can
  buff teammates, e.g. delay the next ping.
- Battery tuning: raise the GPS rate only near zones.
- Closed beta with friends, crash reporting, store listings.

## Backlog, not yet placed in a phase

These came from earlier sessions and aren't in the onboarding doc. Place
them during the Phase 0 audit or drop them.

- **Compass heading.** `AppLocation.headingDegrees` is GPS
  course-over-ground and means nothing while standing still. Reading the
  magnetometer would make the arrow markers point where the phone faces.
- **`DO NOT ENTER` zones.** Restricted zones are drawn and stored but
  nothing enforces them during a match.
- **Ban as a separate action from kick.** Kick is remove-only by design; a
  real ban should be its own RPC and table state.
- **Settings screen.** Doesn't exist.
- **From the original blueprint, still unbuilt:** scoring
  (`game_players.score` / `survival_seconds` are never written; Phase 2–4
  points will need them), background location / Android foreground
  service, and the pause system.
- **Unused dependencies.** `qr_flutter` and `mobile_scanner` have no
  references in `lib/`.
- **Rename leftovers.** The Flutter package, folder and README are still
  called `nexus`; the in-app name is already MANHUNT.

## Still out of scope

Public matchmaking, friends, leaderboards, chat/voice, custom taunt audio,
cosmetics, achievements, payments, ads, ranked play, spectator streaming,
full anti-cheat, indoor positioning, and a Zombie Mode roadmap (it's a
separate local singleplayer feature). iOS isn't planned yet; Phase 4's
store listings don't say which stores.
