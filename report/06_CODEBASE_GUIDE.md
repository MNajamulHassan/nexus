# 06 — Codebase Guide

## `lib/` file map

### App shell — `lib/app/`
| File | Responsibility |
|---|---|
| `main.dart` (in `lib/`) | Sets the Mapbox token, checks the Supabase config, `Supabase.initialize`, runs `NexusApp` in a `ProviderScope` |
| `app.dart` | `MaterialApp.router` with the theme and router |
| `router.dart` | All routes + redirects (no identity → `/boot`, placeholder name → `/choose-name`) |
| `theme.dart` | Design tokens: navy/cyan palette, glass cards, Rajdhani (headings) + Exo 2 (body) fonts |
| `debug_config.dart` | `showGpsDebug` overlay flag for field tests |

### Core services — `lib/core/`
| Folder / file | Responsibility |
|---|---|
| `auth/auth_service.dart` | Anonymous sign-in, session reuse, auth error mapping |
| `auth/profile_repository.dart` | Load/create a profile, update the display name |
| `auth/identity_providers.dart` | `supabaseClientProvider`, `playerIdentityProvider` (the app's "who am I") |
| `auth/auth_models.dart` | `PlayerIdentity`, `PlayerProfile`, `ProfileRules` (2–24 characters) |
| `constants/env.dart` | Reads `--dart-define` values |
| `game/game_repository.dart` | **Every** game RPC, lobby realtime channel, error mapping |
| `game/lobby_service.dart` | Create (with rollback), join, leave, cancel, load snapshot |
| `game/lobby_controller.dart` | Riverpod controller: realtime + debounce + 4 s poll |
| `game/join_code.dart` | Code normalize/validate; `JoinQr` encode/decode |
| `game/game_providers.dart` | Providers for the repository/service + Home notice |
| `location/location_service.dart` | Permission flow, one-shot fix, **match stream** (Android foreground service, 3 s) |
| `location/location_models.dart` | `AppLocation`, `LocationFix`/`LocationError` |
| `location/distance.dart` | Haversine helper (Zombie Mode) |
| `maps/polygon_service.dart` | Polygon validation (turf), GeoJSON conversion |
| `maps/map_style_service.dart` | Which Mapbox style each screen uses |
| `widgets/` | Shared `AppCard`, `AppBusyButton`, `AppErrorState`, `SectionHeader` |

### Models — `lib/models/`
| File | Contents |
|---|---|
| `game.dart` | `GameRecord`, `GamePlayerRecord` (`isSeeker`, `isHider`, `isEliminated`, `isDisconnected`), sightings, `CatchCandidate`, lobby view types, `LobbyException` |
| `game_config.dart` | `GameMode`, `GameConfig`, **validation bounds** mirrored from the DB |

### Screens — `lib/features/`
| Folder | Screen(s) |
|---|---|
| `onboarding/` | Boot (sign-in progress/error), Choose name |
| `home/` | Home menu, debug menu (debug builds) |
| `game_create/` | Create Game form + shared `GameSettingsForm` |
| `map_editor/` | Satellite polygon drawing |
| `join_game/` | Join by code, **QR scanner** (`qr_scan_screen.dart`) |
| `lobby/` | Lobby list, host controls, edit-settings sheet, **QR dialog** |
| `match/` | Live match: tactical map, HUD, legend, hold-to-catch, host End-match (≈1,900 lines) |
| `results/` | Winner + per-player outcomes |
| `zombie/` | Solo Zombie Mode (models + screen) |
| `gps_test/`, `map/` | Debug screens |

## `test/`
| File | What it proves |
|---|---|
| `join_code_test.dart` | Code normalization/validation, QR payload |
| `game_config_test.dart` | Every settings bound |
| `location_settings_test.dart` | Android tracking config (foreground service, 3 s, no distance filter) |
| `widget_test.dart`, `screens_smoke_test.dart` | Home/Join/Create render |
| `lobby_layout_test.dart`, `mode_cards_layout_test.dart`, `map_editor_layout_test.dart` | Layouts fit 360×640 |

## Conventions (from `.cursor/rules/project.mdc`)
1. The server is authoritative for roles, catches, infections, score, state, reveals and timers.
2. Never expose hidden precise locations to clients that shouldn't see them.
3. Generic players/roles/states; don't hard-wire seeker/hider everywhere.
4. Android first.
5. No secrets in code.
6. Run `flutter analyze` after every change, and `flutter build apk --debug` after Android changes.
7. Every migration is idempotent, re-applies grants with full signatures, and gets a verification script.

## Where to make common changes
| Change | Touch |
|---|---|
| New game setting | Migration (column + bounds) → `create_game`/`update_game_settings` → `GameConfig` → `GameSettingsForm` → `GameRecord.fromRow` |
| New catch rule | `attempt_catch` **and** `fetch_catch_candidates` (keep them consistent) |
| New game mode | `games_mode_check` constraint, `attempt_catch` branch, `GameMode` enum, results screen |
| New screen | `lib/features/<name>/`, a route in `router.dart` |
