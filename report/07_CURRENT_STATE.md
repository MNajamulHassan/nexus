# 07 — Current State of the Project

**As of 2026-12-10, branch `Alrayyan`.**

## Verdict in one paragraph

MANHUNT is a **working Android demo** of both multiplayer modes. You can
create a match, draw a play area, have friends join by code or QR, play a
full Hide & Seek or Infected round with server-validated catches and timed
reveals, and see results. The security model is unusually solid for a
project this size. It **is not yet release-ready**:
* the newest database migration (with this branch's fixes) is not yet
  applied to the live Supabase project;
* nothing on this branch has been tested on real phones;
* the Android package id and release signing are still template defaults;
* four blueprint MVP features (taunts, boundary penalties, pause,
  scoring) are not built.

## Health dashboard

| Area | State | Notes |
|---|---|---|
| Build | 🟢 | `flutter build apk --debug` succeeds |
| Static analysis | 🟢 | `flutter analyze`: no issues |
| Automated tests | 🟡 | 15/15 pass, but only ~16% line coverage; match/lobby logic is untested |
| Core gameplay (Hide & Seek, Infected) | 🟢 | Implemented on client and server |
| Reliability in the field | 🟡 | Disconnect, screen-off and stale-GPS fixes are on this branch, **not yet field-tested** |
| Security / anti-cheat | 🟢 | RLS everywhere, RPC-only writes, server-side bounds and distance checks; one open item (catch cooldown) |
| Privacy | 🟢 | Location only during a match, deleted at the end, notification while tracking |
| Database deployment | 🔴 | Migration `20261210000000_finalize_mvp_hardening.sql` must be applied manually; until then the new client calls `end_game`, which won't exist |
| Release readiness | 🔴 | `com.example.nexus` app id, debug-key signing, no privacy policy |
| Documentation | 🟢 | This report folder + blueprint + status docs |

## Feature status vs. the blueprint MVP

| Feature | Status |
|---|---|
| Anonymous identity + nickname | ✅ Done |
| Create lobby, choose mode and settings | ✅ Done |
| Satellite map editor (play area + restricted zones) | ✅ Done |
| Join by code | ✅ Done |
| Join by QR | ✅ Done (this branch) |
| Live lobby, edit settings, manual seeker, kick | ✅ Done |
| Start match, server-assigned roles | ✅ Done |
| Hiding phase → hunt, timers | ✅ Done |
| Periodic reveal windows | ✅ Done |
| Catch (Hide & Seek) / infection (Infected) | ✅ Done (manual 5 s hold, server-validated) |
| Host ends match manually | ✅ Done (this branch) |
| Results screen | ✅ Done (no scores) |
| Tracking with screen off | ✅ Done (this branch, Android foreground service) |
| Disconnect handling | ✅ Done (this branch) |
| Restricted-zone / boundary enforcement (warning, grace, disqualify) | ❌ Not built: zones are drawn and stored but not enforced |
| Taunts | ❌ Not built (`just_audio` dependency present, no feature) |
| Pause system | ❌ Not built |
| Scoring and ranking | ❌ Not built (`score` column unused) |
| Ready check | ❌ Not built (`set_player_ready` RPC exists, no UI) |
| Deep links | ❌ Not built |
| iOS | ⏸ Out of scope for MVP |

## Known open issues (ranked)

1. **Apply the new migration** to the live DB. Until then *End match* errors out.
2. **Field test** (QA report §7), especially the 120 s disconnect timing and screen-off tracking on different Android vendors (aggressive battery savers on Xiaomi, Huawei and Samsung can still kill the service).
3. **Catch cooldown** only applies after a successful catch (QA F-11).
4. **Release admin:** app id, keystore, Mapbox token restrictions, privacy policy, Play foreground-service declaration.
5. **Test gaps:** `match_screen.dart` (≈1,900 lines) has no tests; extract a `MatchController`.
6. **No SQL behavior tests:** pgTAP on a local Supabase is recommended.
7. **Realtime publication** on the live project may still be empty; the app works through polling but is slower to update.
8. **Join-code rate limiting** and cleanup of abandoned lobbies (needs a scheduled job).
9. **Compass heading:** markers point the way you're *moving*, not the way the phone faces.

## Roadmap to "done"

| Milestone | Contents | Effort |
|---|---|---|
| **M1 Demo-ready** | Apply migration, 2–3 phone field test, fix what the test finds | 1–2 days |
| **M2 Release-ready** | App id, signing, Mapbox restrictions, privacy policy, CI (analyze + test) | 1–2 days |
| **M3 Blueprint MVP complete** | Boundary warnings → scoring → taunts → pause → ready check | 1–2 weeks |
| **M4 Quality** | `MatchController` extraction + tests, pgTAP suite, error codes instead of string matching, durable cooldown | ~1 week |
