# What's left to finalise MANHUNT

Written 2026-12-15 (night before the presentation). Ordered by what matters
most. "Done tonight" lists what changed so you can say it confidently.

## Done tonight (uncommitted in `nexus/`, not pushed)

- **Task minigames:** task zones now come in three kinds, hold 20 s, connect
  the wires, sort the colours, mixed in every match. Server migration
  `20261214223314_task_minigames.sql` is applied on the dev database.
- **Results fix:** "Survived the whole match" only when time ran out; an early
  end says "host ended it at 2m 52s".
- **How to play cards** per mode, first time automatically, `?` to reopen.
- **Sound effects** (12, our own) with an on/off switch on Home.
- **Animated logo at startup**, cream launch screen, white halo removed from
  the logo and every app icon.
- **Teammate's main (PR #8: pause, scoring, out-of-bounds warning, cleanup,
  rate limits) merged** into this working copy.
- **Review fixes:** the minigame closes if you leave the zone, pause cancels a
  running task, a fresh GPS fix is sent before starting a task, friendly
  error text instead of raw exceptions, start sound no longer replays.
- **Release APKs 1.3.0** in `presentation/apks/` (arm64 55 MB; universal 148 MB).
- **Checked on the emulator:** hider tasks and both minigames, seeker
  catches to a seeker win, host ending early, results. 37 tests pass.

## Must do before or right after the presentation

1. **Commit and push tonight's work.** Nothing is committed (commits need your
   OK). Main's changes are already in the files, but git doesn't know that, so
   PR #7 will still need `git merge origin/main`. Expect one conflict:
   `supabase/migrations/20261214201144_red_green_task_zones.sql`. Keep this
   branch's version, which matches the live database.
2. **Install the arm64 APK on the demo phones and play one match outdoors**
   with 2+ real phones. Emulators can't test real GPS drift.
3. **Release signing.** The APKs are signed with the debug key (fine for
   sideloading, not for the Play Store). Create an upload keystore before
   any store release.
4. **App id** is still `com.example.nexus`. Rename to your own
   (e.g. `com.manhunt.app`) before any store release; it changes the install
   identity, so do it once.

## Should do next (game quality)

- **Real-world GPS tuning:** catch radius and task-zone check use phone
  accuracy (capped at 20 m). Test outdoors and adjust.
- **Catching by Bluetooth** (planned Phase 3) to fix GPS error at short range.
- **Hold tasks during pause:** a pause cancels a running task (the server's
  hold clock doesn't pause). Make the server clock pause-aware if it annoys
  players.
- **Map camera:** the match map centres on your first GPS fix. Add "fit the
  play area" on open so everyone sees the whole area.
- **More minigames** (the system takes a new `kind` easily: add it to
  `task_minigames.dart`, the `start_game` kind list and `task_hold_seconds`).
- **Docs:** `CURRENT_STATE.md` is out of date (it says task zones don't exist,
  mentions the old navy HUD). Use `PRESENTER_GUIDE.md` instead and refresh it.

## Nice to have

- Split `match_screen.dart` (about 2,700 lines) into smaller widgets.
- Flutter's `material.dart` deprecation warning (only info level; upgrade
  path is `material_ui`).
- iOS build and test (only Android has been tested).
- Rename the code package from `nexus` to `manhunt`.
