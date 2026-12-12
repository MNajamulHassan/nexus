# QA & Engineering Audit — MANHUNT (Nexus)

| | |
|---|---|
| Date | 2026-12-10 |
| Branch audited | `main` @ `84048c9`; fixes on branch `Alrayyan` |
| Scope | Flutter client (`lib/`), Supabase schema/RPCs (`supabase/migrations/`), tests, Android config, docs |
| Companion | [`08_SRS.md`](08_SRS.md) (requirements and acceptance tests) |

---

## 1. Executive summary

The project's foundations are strong for a short build. It has a
server-authoritative design, RLS on every table, idempotent migrations with
verification scripts, honest status docs, and a clean analyzer. The serious
problems sat where real-world conditions meet the game rules: phones dying,
apps closed in the lobby, GPS going quiet, players spoofing realtime
messages. Several of those could leave a **match that can never finish**,
or let a modified client **lie about its position or pretend it was
caught**.

This branch fixes **15 of the 20 findings** below (every High-severity one
except the catch cooldown, which needs a contract change) and adds the
missing MVP pieces that were cheap: QR join, host "End match",
screen-off tracking. It also adds tests. What's left is mostly scope
(taunts, boundaries, pause, scoring) and release admin (app id, signing).

| Metric | Before | After |
|---|---|---|
| `flutter analyze` | 0 issues | 0 issues |
| `flutter test` | 7 passed | **15 passed** |
| Line coverage (`lib/`) | not measured | 16.2% (screens and repository still untested — see §6) |
| Open High-severity findings | 9 | **1** (catch cooldown, F-11) |

---

## 2. What was tested and how

| Activity | Method | Result |
|---|---|---|
| Static analysis | `flutter analyze` (flutter_lints 6) | Clean before and after |
| Automated tests | `flutter test --coverage` | 7/7 → 15/15 pass |
| SQL review | Read every migration and traced the *final* definition of each function across overrides | 13 findings |
| Client review | Read the match loop, lobby controller, repository, location service, router, auth | 9 findings |
| Security review | RLS, grants, realtime topics, trust boundaries, secret scan (`pk.`/`sk.`/JWT patterns) | No secrets committed; 3 trust-boundary findings |
| Config review | AndroidManifest, Gradle, pubspec, .gitignore | 4 findings |
| Live DB / device testing | **Not performed.** No database or device access from this session. | See the manual test plan in §7 |

---

## 3. Findings

Severity: **High** = breaks a match, loses data, or lets a client cheat
the authoritative rules. **Medium** = wrong behaviour in realistic cases.
**Low** = hygiene or polish.

### 3.1 Gameplay / reliability

| # | Sev | Finding | Fix on `Alrayyan` |
|---|---|---|---|
| F-1 | High | **Phantom players make a match unfinishable.** A player who joins and then closes the app (or whose phone dies) still gets `role=HIDER, status=ACTIVE` at start. They never report a location, and `attempt_catch` fails closed on a missing location, so they can't be caught. The "all caught" end condition is then unreachable; the match can only time out. A forged realtime "cancelled" (F-13) produced this state on purpose. | `sync_match_state` marks players with no fix in 120 s as `DISCONNECTED`. They no longer count, and they are set back to ACTIVE when they report again. The match also ends if no seeker is connected (`no_seekers`). |
| F-2 | High | **Heartbeat disguises dead GPS as fresh.** Every 5 s the client re-sent the *last known* fix with a new timestamp, forever. If GPS was lost, or deliberately turned off, the server kept seeing a "fresh" frozen position, so the 30 s freshness rule guaranteed nothing. | Heartbeat refuses fixes older than 20 s and shows "Waiting for a fresh GPS fix". On Android the stream now produces real fixes every 3 s (F-3), so the heartbeat is rarely needed. |
| F-3 | High | **Tracking stopped with the screen off.** There was no foreground service, so pocketing the phone (the normal way to play) stopped location updates. | `AndroidSettings` with `foregroundNotificationConfig`, a 3 s interval and distance filter 0; manifest has `FOREGROUND_SERVICE(_LOCATION)`, `WAKE_LOCK`, `POST_NOTIFICATIONS`. |
| F-4 | High | **No way to end a match early.** The blueprint MVP lists "End match manually". The host could not leave or end, so a bad match ran its full length (up to hours). | New `end_game` RPC (host-only, reason `host_ended`) and a confirm-guarded host button on the match screen. |
| F-5 | Medium | **Overlapping polls.** `Timer.periodic(3s)` fired `_tick()` again while the previous async tick was still waiting on the network, so an older response could overwrite a newer one (role or status flicker, duplicate banners). | Single in-flight guard (`_tickInFlight`). |
| F-6 | Medium | **GPS stream errors were unhandled.** `.listen()` had no error path. Turning GPS off or revoking permission mid-match threw an unhandled async error, and the player got no message. | Stream errors are mapped to `LocationError` and shown in the HUD. |
| F-7 | Medium | **Silent non-tracking.** Fixes worse than 100 m, and "approximate location only" (Android 12+), were dropped without telling the player, who could then never be caught. | HUD warnings for weak GPS and for approximate-only permission. |
| F-8 | Low | Eliminated hiders kept uploading their location for the rest of the match. | Client stops reporting; the server rejects it. |

### 3.2 Server rules / security

| # | Sev | Finding | Fix |
|---|---|---|---|
| F-9 | High | **Catch distance was a flat 100 m.** `attempt_catch` accepted any catch within 100 m whatever the host's 5–100 m catch radius. A modified client could catch from up to 100 m away even with a 10 m radius. | Both `fetch_catch_candidates` and `attempt_catch` use `effective_catch_radius` = radius + min(acc,20) + min(acc,20). This also resolves the TARGET_STATE "accuracy-aware tolerance" item. |
| F-10 | High | **Teleport window in the speed check.** The 12 m/s plausibility check was skipped if the previous fix was more than 60 s old, so a spoofing client could jump anywhere by waiting a minute. | No upper window; the elapsed time is measured on the server clock (floored at 1 s). |
| F-11 | High | **Catch cooldown not durable on failed attempts** (already documented). A raise rolls back the cooldown write, so a modified client can spam failing `attempt_catch` calls. | **Not fixed.** It needs `attempt_catch` to return a result value instead of raising, which is a Dart and SQL contract change. Lower impact now that the distance check is tight (F-9). |
| F-12 | Medium | **Settings and name limits were client-only.** The DB only checked `> 0`, so a direct RPC could create a 0.1 s reveal interval, a reveal longer than its interval (permanent reveal), a 10 km catch radius, or a 10,000-character display name that breaks every lobby screen. | `games_settings_bounds` and `profiles_display_name_length` CHECK constraints (`NOT VALID`, so old rows are kept). The client validation mirrors them. |
| F-13 | Medium | **Forgeable realtime "cancelled".** The lobby broadcast topic `lobby:<gameId>` is not authorised per game. Any signed-in client that knows the id (e.g. a kicked player) could send `reason: cancelled`, and every other client navigated home while staying a member (which led to F-1). | The broadcast payload is ignored; any message only triggers a DB reload, and "cancelled" is concluded only when the games row is really gone. |
| F-14 | Medium | **Location kept forever.** `player_locations` rows outlived the match. The blueprint privacy principle: "Track location only during an active match… do not permanently retain". Locations were also accepted in the lobby and after finish. | Locations are accepted only in `HIDING_PHASE`/`ACTIVE`; a trigger deletes them when the match finishes; existing finished-match rows are cleaned up by the migration. |
| F-15 | Medium | **Guessable join codes.** Codes came from hex (16⁶ ≈ 16.7 M) and `join_game` has no rate limit. | 31-character unambiguous alphabet (31⁶ ≈ 887 M). A rate limit is still recommended (§5). |
| F-16 | Low | `join_game` capacity race: concurrent joins could both pass `count < max_players`. | Row lock on the game during the join. |
| F-17 | Low | `sync_match_state`'s finish reason was always `all_caught`, even in Infected mode; `infected_at` was never written. | Mode-aware reason; `infected_at` is set. |

### 3.3 Repo / config / docs

| # | Sev | Finding | Fix |
|---|---|---|---|
| F-18 | Medium | **Release build is not publishable:** `applicationId com.example.nexus` (Play Store rejects `com.example.*`), and release signs with the **debug key**. | **Not changed.** The final package name is your decision, and changing it later breaks installs and Mapbox token restrictions. Listed in the SRS release checklist. |
| F-19 | Low | Gradle build output `android/build/reports/problems/problems-report.html` committed; `.gitignore` only ignored root `/build/`. A stray empty npm `package-lock.json` sits untracked in a Flutter repo. pubspec description was the template "A new Flutter project." | Build output untracked and `**/build/` ignored; description fixed. Delete `package-lock.json` yourself (the tool permissions here did not allow deleting it). |
| F-20 | Low | `qr_flutter` / `mobile_scanner` were declared but unused, while the MVP requires QR join. | QR dialog in the lobby and a scanner on the Join screen, with a prefixed payload (`manhunt:join:CODE`) so foreign QR codes are ignored. |

---

## 4. Senior-engineer review: the patterns behind the mistakes

These cause the individual bugs. Fixing the patterns stops new ones.

1. **The happy path was designed; the unhappy path wasn't.** Every
   function handles "player is here and GPS works" well. Almost every High
   finding (F-1 to F-4) is about what happens when a player *isn't*:
   crashed, pocketed the phone, lost signal, or left. For a real-world GPS
   game, disconnection is the normal case, not an edge case. Each new rule
   should answer: *what if this player disappears right now?*

2. **"Server-authoritative" was applied to decisions, not to limits.** The
   server decides catches, but it trusted the client for the *numbers*
   those decisions use: catch radius bounds, reveal timing, name length,
   and a flat 100 m backstop. If a constraint matters for fairness, it
   belongs in a CHECK constraint or RPC guard; client validation is only
   for UX.

3. **Workarounds that hid the real problem.** The 5 s heartbeat was added
   so stationary players don't go stale. It worked by making stale data
   *look* fresh, which quietly broke the freshness guarantee everything
   else relies on. The 4 s lobby poll covers an empty realtime publication
   that was never fixed at the source. A workaround should be marked
   temporary and come with a ticket to fix the root cause.

4. **Realtime was treated as a trusted channel.** Broadcast is a pub/sub
   pipe anyone can write to. Treat it as "something changed, go re-read
   the DB", never as the data itself.

5. **Migrations are untested.** Fifteen migrations replace the same
   functions repeatedly (`attempt_catch` is defined 4 times,
   `fetch_catch_candidates` 4 times). The verification scripts check
   grants, not behaviour, and none has been run against a database from
   this repo. One wrong `create or replace` would silently remove a
   security fix. A pgTAP suite against a local Supabase (`supabase start`)
   is the single highest-value next investment.

6. **Tests are pointed at layout, not logic.** 5 of the 7 original tests
   assert "renders at 360×640 without overflow". `match_screen.dart`
   (1,800 lines, all the game logic) and `game_repository.dart` have 0%
   coverage. The match loop needs extracting into a testable controller
   (see §5).

7. **God widget.** `match_screen.dart` mixes polling, GPS, networking,
   Mapbox annotation management and UI in one `State` with about 30
   mutable fields. That is why F-5 and F-2 were hard to see. The lobby
   already shows the right pattern (`LobbyController` as an
   `AsyncNotifier`); the match should follow it.

8. **Error contract by string matching.** The client decides what an error
   means with `message.contains('not found')`. Rewording a SQL message
   silently changes UX. Use `raise exception using errcode = 'P0001',
   hint = 'GAME_NOT_FOUND'` and switch on the hint.

9. **Docs are honest but split across many files.** CURRENT_STATE and
   TARGET_STATE are excellent and refreshingly candid. Keep the SRS's
   status columns as the single place a requirement's status lives.

---

## 5. Recommended next steps (priority order)

1. **Apply and verify** `20261210000000_finalize_mvp_hardening.sql` and run
   `supabase/verification/20261210000000_finalize_mvp_hardening_checks.sql`.
2. **Field test** with the manual plan in §7 (2–3 phones).
3. **Release admin:** final `applicationId`, a release keystore, and a
   Mapbox token restricted to the package.
4. **Extract `MatchController`** (Riverpod `Notifier`) from
   `match_screen.dart` and unit-test it with a fake `GameRepository`.
5. **pgTAP tests** for `attempt_catch`, `sync_match_state`,
   `upsert_player_location`, `join_game`, run on `supabase start` in CI.
6. **Fix F-11** by returning a result row from `attempt_catch` instead of
   raising.
7. **Rate-limit `join_game`** per user (e.g. 10 failed codes per minute)
   and add a scheduled job that closes lobbies idle for more than 24 h.
8. Remaining MVP scope: boundary warnings (zones are already stored),
   then scoring, then taunts, then pause.
9. CI: a GitHub Action running `flutter analyze` and `flutter test` on
   every push.

---

## 6. Automated test inventory

| File | Covers |
|---|---|
| `test/join_code_test.dart` | Code normalization and validation; **QR payload encode/decode, foreign QR rejection** (new) |
| `test/game_config_test.dart` | **Settings bounds, reveal < interval, radius, null safety** (new) |
| `test/location_settings_test.dart` | **Android foreground-service and interval tracking config** (new) |
| `test/widget_test.dart` | Home renders with identity, debug menu |
| `test/screens_smoke_test.dart` | Home/Join/Create render at 360×640 |
| `test/lobby_layout_test.dart` | Lobby renders at 360×640 (still passes with the added QR button) |
| `test/mode_cards_layout_test.dart` | Mode cards equal height |
| `test/map_editor_layout_test.dart` | Editor panel ≤35% of height |

Coverage gaps: `match_screen.dart` 0/786 lines, `game_repository.dart`
0/294, `lobby_controller.dart` 0/57, `results_screen.dart` 0/128.

---

## 7. Manual test plan (device)

Run on at least 2 Android phones outdoors. **P** = pass criteria.

| ID | Steps | P |
|---|---|---|
| MT-1 | Host creates a lobby; player B scans the QR from the lobby dialog. | B lands in the lobby; A's list shows B within 4 s. |
| MT-2 | Scan a non-Manhunt QR (e.g. a URL). | "Not a Manhunt lobby" hint; no join. |
| MT-3 | Create with reveal duration ≥ interval. | Validation message; no lobby created. |
| MT-4 | Full Hide & Seek: hide, reveal window, seeker within radius, hold 5 s. | Hider eliminated; match ends `all_caught`; both see Results. |
| MT-5 | Same, seeker 30 m away with a 10 m radius and good GPS. | Catch button not shown; a forced RPC is rejected "too far apart". |
| MT-6 | Infected with 3 phones: catch one hider. | They turn seeker; the remaining hider sees 2 seeker markers. |
| MT-7 | Player C joins, then force-closes the app; host starts. | About 2 min into the hunt C is DISCONNECTED; the match can still end by catches. |
| MT-8 | Reopen C's app into the match. | C returns to ACTIVE. |
| MT-9 | Lock a hider's screen and walk 100 m. | The seeker sees the moved position at the next reveal; a notification shows on the hider's phone. |
| MT-10 | Turn GPS off mid-match. | HUD warning; within 20 s no more uploads; later DISCONNECTED. |
| MT-11 | Host taps End match → confirm. | All phones go to Results; the host's tracking notification disappears. |
| MT-12 | After the match, query `player_locations` for that game in the SQL editor. | 0 rows. |
| MT-13 | Kicked player rejoins with the code. | Allowed; "You were removed" shown at kick time only. |
| MT-14 | Android 12+: grant "Approximate" location only. | HUD warns that precise location is required. |
