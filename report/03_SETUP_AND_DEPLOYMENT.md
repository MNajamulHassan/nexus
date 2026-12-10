# 03 — Setup, Build & Deployment

## 1. Prerequisites

| Tool | Version used | Notes |
|---|---|---|
| Flutter | 3.47.x stable (Dart ^3.13) | `flutter doctor` must show the Android toolchain OK |
| Android SDK | compileSdk 36 | `permission_handler` is pinned to 12.x because 13.x needs SDK 37 |
| JDK | 17+ | Gradle uses 8 GB heap (`android/gradle.properties`) |
| Supabase project | any plan | **Anonymous sign-ins enabled** (Auth → Providers) and the **PostGIS** extension available |
| Mapbox account | — | A public access token (`pk.…`) |

## 2. Configuration (secrets are never committed)

Create `env/dev.json` (the `env/` folder is git-ignored):

```json
{
  "SUPABASE_URL": "https://<project-ref>.supabase.co",
  "SUPABASE_PUBLISHABLE_KEY": "<publishable/anon key>",
  "MAPBOX_ACCESS_TOKEN": "pk.<your token>"
}
```

The app reads these through `--dart-define-from-file` (`lib/core/constants/env.dart`).
Without the Supabase values the app stops at startup with a clear error.

## 3. Database setup

There is no linked Supabase CLI project yet. Apply migrations by hand, **in
filename order**, in the Supabase dashboard's SQL editor:

```
supabase/migrations/
  20261004150000_enable_postgis.sql
  20261004150100_create_core_tables.sql
  20261004150200_rls_helpers_and_policies.sql
  20261004150300_authoritative_rpcs.sql
  20261004183000_cancel_lobby.sql
  20261004190000_lobby_realtime.sql
  20261020000000_match_lifecycle.sql
  20261020010000_manual_catch.sql
  20261020020000_seeker_visibility_and_catch_radius.sql
  20261020030000_fix_seeker_view_ambiguity.sql
  20261021000000_catch_candidate_locations.sql
  20261021010000_security_hardening.sql
  20261021020000_lobby_management.sql
  20261021030000_kick_is_remove_only.sql
  20261021040000_infected_mode.sql
  20261210000000_finalize_mvp_hardening.sql   ← NEW on branch Alrayyan
```

After a migration that has a matching file in `supabase/verification/`,
run that file too. It is read-only and tells you whether grants,
constraints and triggers landed.

Then confirm realtime is published (it was found empty on the live
project before):

```sql
select tablename from pg_publication_tables where pubname = 'supabase_realtime';
-- expect: games, game_players
```

## 4. Run, test, build

```bash
flutter pub get
```

```bash
flutter analyze
```

```bash
flutter test
```

```bash
flutter run -d <deviceId> --dart-define-from-file=env/dev.json
```

```bash
flutter build apk --release --dart-define-from-file=env/dev.json
```

The APK lands in `build/app/outputs/flutter-apk/`. Install it on test
phones with `adb install -r <apk>`.

## 5. Before a real (Play Store) release

| Item | Where | Status |
|---|---|---|
| Unique application id (not `com.example.nexus`) | `android/app/build.gradle.kts` (`namespace`, `applicationId`) and the Kotlin package of `MainActivity` | **To do** |
| Release keystore + `signingConfigs.release` | `android/app/build.gradle.kts` (it currently signs release with the debug key) | **To do** |
| Mapbox token restricted to the package and SHA-1 | Mapbox dashboard | **To do** |
| Privacy policy (location use, deletion at match end) | Play Console | **To do** |
| Foreground-service declaration (location) | Play Console → App content | **To do** (needed because the app now uses one) |
| Version bump | `pubspec.yaml` `version:` | Per release |

## 6. Debug tools

In **debug builds only**, Home has a menu with *GPS Test*, *Map Test* and
*Map Editor*. In any build, `lib/app/debug_config.dart`'s `showGpsDebug`
flag shows a GPS/report overlay on the match screen for field testing.
