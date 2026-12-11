# 🛰️ MANHUNT: real-world GPS hide-and-seek

**Your neighbourhood is the map.** MANHUNT is a multiplayer game you play by physically moving. The host draws a play area on a satellite map, everyone joins with a code, and the match runs on a dark tactical HUD. The **server decides every catch** from GPS positions, so nobody can fake their location in the app.

<p align="center">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-Dart-22E4FF?style=for-the-badge&logo=flutter&logoColor=white&labelColor=07131F">
  &nbsp;
  <img alt="Supabase" src="https://img.shields.io/badge/Supabase-Realtime%20%2B%20RLS-22E4FF?style=for-the-badge&logo=supabase&logoColor=white&labelColor=07131F">
  &nbsp;
  <img alt="PostGIS" src="https://img.shields.io/badge/PostGIS-geofencing-22E4FF?style=for-the-badge&logo=postgresql&logoColor=white&labelColor=07131F">
  &nbsp;
  <img alt="Mapbox" src="https://img.shields.io/badge/Mapbox-maps-22E4FF?style=for-the-badge&logo=mapbox&logoColor=white&labelColor=07131F">
  &nbsp;
  <img alt="Android" src="https://img.shields.io/badge/platform-Android-E6F1FF?style=for-the-badge&logo=android&logoColor=white&labelColor=07131F">
</p>

<p align="center"><a href="https://mnajamulhassan.github.io/portfolio/img/work/video/manhunt.mp4"><img src="docs/screenshots/trailer-poster.jpg" alt="MANHUNT trailer: real places, real hide and seek" width="720"></a><br><a href="https://mnajamulhassan.github.io/portfolio/img/work/video/manhunt.mp4"><b>▶ Watch the 20-second trailer</b></a></p>

| Home | Create game | Join | Lobby |
|---|---|---|---|
| <img src="docs/screenshots/home.jpg" alt="Home screen with the MANHUNT wordmark, Create Game and Join Game"> | <img src="docs/screenshots/create.jpg" alt="Create Game: mode, timing, catch radius and reveal windows"> | <img src="docs/screenshots/join.jpg" alt="Join Game with a six-character code entered"> | <img src="docs/screenshots/lobby.jpg" alt="Lobby showing the join code, match settings and four players"> |

<sub>Rendered from the app's own Flutter widgets at 390×844. Player names are placeholders.</sub>

## Why MANHUNT

| | |
|---|---|
| 🗺️ **Draw your own arena** | The host sketches the play-area polygon on a satellite map, stored as PostGIS geometry |
| 🎯 **Server-authoritative catches** | Catches are validated by the `attempt_catch` RPC using PostGIS distance against the host's catch radius, not decided by the phone |
| 🧟 **Two modes** | **Hide & Seek** (caught hiders are out) and **Infected** (caught hiders join the seekers) |
| 📡 **Reveal windows** | Hiders' positions flash to seekers at intervals the host sets, which keeps the chase fair and tense |
| 👥 **Lobby with control** | 6-character join codes, live player list, host-only settings, manual or random seeker, kick |
| 🔒 **Secure by default** | Anonymous auth per device, Row-Level Security on every table, all game logic in Postgres RPCs |
| 🌙 **Tactical HUD** | Navy and cyan match screen with glass cards and a hold-to-catch button, set in Rajdhani and Exo 2 |

## 🕹️ How a match flows

```mermaid
flowchart LR
  A[Host creates lobby<br/>mode · timing · radius] --> B[Draws play area<br/>on satellite map]
  B --> C[Players join<br/>with 6-char code]
  C --> D{Start match}
  D --> E[Hiders scatter<br/>seeker waits]
  E --> F[Reveal windows<br/>ping hider positions]
  F --> G[Seeker holds to catch<br/>server validates distance]
  G -->|Hide & Seek| H[Hider eliminated]
  G -->|Infected| I[Hider becomes seeker]
  H & I --> J{Hiders left<br/>and time left?}
  J -->|yes| F
  J -->|no| K[Results screen]
```

## 🏗️ Architecture

```mermaid
flowchart TB
  subgraph Phone[Flutter app]
    UI[Screens<br/>lobby · map editor · match · results]
    RP[Riverpod controllers]
    LOC[Location service<br/>geolocator]
    MAP[Mapbox maps]
  end
  subgraph SB[Supabase]
    AUTH[Anonymous auth]
    RT[Realtime channels]
    RPC[Authoritative RPCs<br/>join_game · start_game · attempt_catch]
    PG[(Postgres + PostGIS<br/>RLS on every table)]
  end
  UI --> RP --> RPC --> PG
  LOC --> RPC
  RT -- lobby & match updates --> RP
  PG --> RT
  AUTH --> RPC
```

## 🚀 Run it

Mapbox and Supabase keys live in `env/dev.json` (not committed). Pass them with `--dart-define-from-file`:

```bash
flutter pub get
flutter run -d <deviceId> --dart-define-from-file=env/dev.json
```

Release APK for demo devices:

```bash
flutter build apk --release --dart-define-from-file=env/dev.json
```

**Database:** apply `supabase/migrations/*.sql` in order through the Supabase SQL editor. The migrations enable PostGIS, create the tables and RLS policies, and add the authoritative RPCs and the Infected mode.

**Tests:** `flutter test` runs the join-code, layout and smoke tests in `test/`.

## 📚 Docs

| Doc | What's in it |
|---|---|
| [`PROJECT_BLUEPRINT.md`](docs/PROJECT_BLUEPRINT.md) | The original product and technical spec |
| [`CURRENT_STATE.md`](docs/CURRENT_STATE.md) | What is actually built today, verified against the code |
| [`TARGET_STATE.md`](docs/TARGET_STATE.md) | Demo checklist and roadmap phases |

## 🗺️ Roadmap

- **Phase 1 (now):** clean core, a full UI overhaul, and pinging rebuilt with the server as the source of truth
- **Phase 2:** task zones for hiders
- **Phase 3:** red zones, taunts with reveals, and Bluetooth catches for short-range reliability
- **Phase 4:** group mode and a beta

## Team

Built by [Muhammad Najam-ul-Hassan](https://github.com/MNajamulHassan), [Alrayyan Umar](https://github.com/Alrayyanumar56) and [Shaheer Muzaffar](https://github.com/shaheermuzaffar56).
