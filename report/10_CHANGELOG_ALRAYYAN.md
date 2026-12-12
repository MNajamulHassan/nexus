# 10 — Change Log: branch `Alrayyan`

Base: `main` @ `84048c9` ("docs: update current state, target state and migrations").
Finding numbers (F-n) refer to [09_QA_AUDIT_REPORT.md](09_QA_AUDIT_REPORT.md).

## Database — `supabase/migrations/20261210000000_finalize_mvp_hardening.sql`
* DB-enforced settings bounds and display-name length (F-12)
* Join codes from a 31-character unambiguous alphabet (F-15); `join_game` row lock (F-16)
* `upsert_player_location`: live-match only, rejects eliminated players, no teleport window, reconnects DISCONNECTED players (F-8, F-10, F-14)
* `effective_catch_radius` used by both `fetch_catch_candidates` and `attempt_catch`, replacing the flat 100 m backstop (F-9)
* `sync_match_state`: 120 s disconnect handling, `no_seekers` end, mode-aware finish reason (F-1, F-17)
* New `end_game` RPC (F-4)
* Trigger to purge locations at match end, plus cleanup of old rows (F-14)
* Verification script: `supabase/verification/20261210000000_finalize_mvp_hardening_checks.sql`

## Client
* `location_service.dart`: Android foreground-service stream every 3 s; stream errors and approximate-only location surfaced (F-3, F-6, F-7)
* `match_screen.dart`: single in-flight tick (F-5); heartbeat never re-sends fixes older than 20 s (F-2); weak-GPS warning (F-7); no reporting when eliminated (F-8); host *End match* button (F-4)
* `game_repository.dart`: `endGame`; sends heading; realtime broadcasts treated as hints only (F-13)
* `game_config.dart`: bounds mirrored from the DB, reveal duration must be shorter than the interval (F-12)
* QR join: `JoinQr` helper, lobby QR dialog, `qr_scan_screen.dart` (F-20)
* Results show "Disconnected"; model gains `isDisconnected`

## Android
* `AndroidManifest.xml`: `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `WAKE_LOCK`, `POST_NOTIFICATIONS`

## Tests
* New `game_config_test.dart`, `location_settings_test.dart`; QR cases in `join_code_test.dart`. 7 → 15 tests.

## Repo hygiene
* Untracked the committed Gradle report; `**/build/` ignored (F-19)
* pubspec description fixed

## Docs
* New `report/` folder (this documentation set); README and `docs/CURRENT_STATE.md` point to it

## Not changed (needs your decision)
* `applicationId`/namespace `com.example.nexus` and release signing (F-18)
* Untracked empty `package-lock.json` in the repo root: safe to delete
