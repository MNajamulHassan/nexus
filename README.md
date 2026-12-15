# 🛰️ MANHUNT: real-world GPS hide-and-seek

**Your neighbourhood is the map.** MANHUNT is a multiplayer game you play by physically moving. The host draws a play area on the map, everyone joins with a code, and the hiders run while the seeker hunts them with live GPS. Hiders can win as a team by finishing **minigame tasks** inside task zones. The **server decides every catch and every task** from GPS positions, so nobody can fake their way to a win.

<p align="center">
  <a href="https://github.com/MNajamulHassan/nexus/releases/latest"><img alt="Download the APK" src="https://img.shields.io/github/v/release/MNajamulHassan/nexus?style=for-the-badge&label=Download%20APK&color=FF5A36&labelColor=1E2140&logo=android&logoColor=white"></a>
  &nbsp;
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-Dart-FF5A36?style=for-the-badge&logo=flutter&logoColor=white&labelColor=1E2140">
  &nbsp;
  <img alt="Supabase" src="https://img.shields.io/badge/Supabase-Realtime%20%2B%20RLS-FF5A36?style=for-the-badge&logo=supabase&logoColor=white&labelColor=1E2140">
  &nbsp;
  <img alt="PostGIS" src="https://img.shields.io/badge/PostGIS-geofencing-FF5A36?style=for-the-badge&logo=postgresql&logoColor=white&labelColor=1E2140">
  &nbsp;
  <img alt="Mapbox" src="https://img.shields.io/badge/Mapbox-maps-FF5A36?style=for-the-badge&logo=mapbox&logoColor=white&labelColor=1E2140">
</p>

<p align="center"><a href="docs/trailer.mp4"><img src="docs/screenshots/trailer-poster.jpg" alt="MANHUNT v1.3.2 trailer: catch radar and hider warning" width="720"></a><br><a href="docs/trailer.mp4"><b>▶ Watch the 24-second trailer</b></a></p>

<p align="center">
  <img src="docs/screenshots/home.jpg" width="160" alt="Home screen">
  <img src="docs/screenshots/lobby.jpg" width="160" alt="Lobby with four players">
  <img src="docs/screenshots/match.jpg" width="160" alt="Live match map with task zones">
  <img src="docs/screenshots/wires.jpg" width="160" alt="Fix the wiring minigame">
  <img src="docs/screenshots/sort.jpg" width="160" alt="Sort the colours minigame">
  <img src="docs/screenshots/results.jpg" width="160" alt="Results: hiders win">
</p>

<sub>Screenshots from the v1.3.0 release build, in a test match at Bagh-e-Jinnah, Lahore. The other players are test bots.</sub>

## 📲 Download

Get the APK from the [latest release](https://github.com/MNajamulHassan/nexus/releases/latest) (Android 7.0+, allow "Install unknown apps"):

| File | For |
|---|---|
| `manhunt-1.3.0-arm64.apk` | Most phones from the last five years. Start here. |
| `manhunt-1.3.0-older-phones.apk` | Older 32-bit phones, if the arm64 one won't install |
| `manhunt-1.3.0-universal.apk` | Any Android phone (bigger download) |

## Why MANHUNT

| | |
|---|---|
| 🗺️ **Draw your own arena** | The host outlines the play area (and any no-go zones) on the map, stored as PostGIS geometry |
| 🎯 **Server-authoritative catches** | The `attempt_catch` RPC checks PostGIS distance against the host's catch radius; the phone never decides |
| 🧩 **Minigame tasks** *(new in 1.3)* | Task zones come in three kinds: stay inside for 20 s, **fix the wiring**, or **sort the colours**. Each colour also has a shape, for colour-blind players |
| 🟥🟩 **Red and green zones** | Green zones are hidden from the seeker; red ones are visible to them. Hiders win as a team once enough tasks are done, including a red one |
| 🧟 **Three modes** | **Hide & Seek** (caught hiders are out), **Infected** (caught hiders join the seekers) and **Zombie** solo practice |
| 📡 **Reveal windows** | Hiders' positions flash to the seeker at intervals the host sets, which keeps the chase fair and tense |
| ⏸️ **Host controls** | Pause and resume the match, kick players, pick the seeker or let it be random |
| 🏆 **Scores** | +1 every 10 s a hider stays free, +50 per task, +100 per catch, shown on the results screen |
| 🔊 **Sound and feel** | Sound effects for match events, an animated radar logo, and How to play cards |
| 🔒 **Secure by default** | Anonymous auth per device, Row-Level Security on every table, rate limits, all game logic in Postgres RPCs |

## 🕹️ How a match flows

```mermaid
flowchart LR
  A[Host creates lobby<br/>mode · timing · radius] --> B[Draws play area<br/>on the map]
  B --> C[Players join<br/>with 6-char code]
  C --> D{Start match}
  D --> E[Hiders scatter<br/>seeker waits]
  E --> F[Reveal windows<br/>ping hider positions]
  E --> T[Hiders play minigames<br/>in task zones]
  T -->|enough tasks done| W[Hiders win]
  F --> G[Seeker holds to catch<br/>server validates distance]
  G -->|Hide & Seek| H[Hider eliminated]
  G -->|Infected| I[Hider becomes seeker]
  H & I --> J{Hiders left<br/>and time left?}
  J -->|yes| F
  J -->|no| K[Results screen]
  W --> K
```

## 🏗️ Architecture

```mermaid
flowchart TB
  subgraph Phone[Flutter app]
    UI[Screens<br/>lobby · map editor · match · minigames · results]
    RP[Riverpod controllers]
    LOC[Location service<br/>geolocator]
    MAP[Mapbox maps]
  end
  subgraph SB[Supabase]
    AUTH[Anonymous auth]
    RT[Realtime channels]
    RPC[Authoritative RPCs<br/>join_game · start_game · attempt_catch · complete_task]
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

Smaller per-phone APKs (about a third of the size each; install the
`arm64-v8a` one on almost any modern phone):

```bash
flutter build apk --release --split-per-abi --dart-define-from-file=env/dev.json
```

Database changes go in `supabase/migrations/` and are applied with the
Supabase CLI (`supabase link --project-ref xfbtsxpgkxcpkmarppnt`, then
`supabase db push`); the live migration history matches this folder.


