# 01 — Project Overview

## What MANHUNT is

MANHUNT (repository name **nexus**, early working title *Hideout*) is a
**real-world GPS multiplayer game** for Android. It turns a park, a campus
or a neighbourhood into a game board:

1. A **host** opens a satellite map and draws the **play area** (and
   optional **restricted zones**, such as a road or a pond, that players
   should stay out of).
2. Friends **join the lobby** by typing a 6-character code or scanning a
   QR code.
3. The host starts the match. The **server** picks the seeker(s). Everyone
   else is a hider.
4. During the **hiding phase** hiders run off. Then the **hunt** starts:
   the map switches to a dark tactical view, seekers periodically get a
   **reveal** of where hiders are, and a seeker who gets physically close
   to a hider can **hold the catch button for 5 seconds** to catch them.
5. The match ends when everyone is caught, time runs out, or the host ends
   it. Everyone sees the **results**.

## Game modes

| Mode | Roles | What a catch does | Who wins |
|---|---|---|---|
| **Hide & Seek** | 1 seeker, rest hiders | Hider is **eliminated** | Seeker if every hider is caught; hiders if anyone survives until the time limit |
| **Infected** | 1 starting seeker, rest hiders | Hider **becomes a seeker** (the seeking team grows) | Seekers if everyone is infected; survivors if anyone lasts until the time limit |
| **Zombie Mode (solo)** | Just you vs AI zombies | Local, offline, no server | Reach the destination without being caught |

## Who uses it

| User | Needs |
|---|---|
| Host | Create a match quickly, draw a safe area, control settings, start and end |
| Player | Join instantly, understand role and timer, trust that catches are fair |
| Developer/operator | Apply migrations, build APKs, debug field tests |

## Core principles (from the blueprint)

1. **Server-authoritative.** Phones send observations (GPS); the server
   decides outcomes. A client can never declare someone caught.
2. **Privacy by default.** Location is collected only during a live match,
   only shown to players allowed to see it, and deleted when the match
   ends.
3. **Real-world safety.** The host defines where play is allowed, and GPS
   error is allowed for before anyone is penalized.
4. **Game first, map second.** Satellite imagery is for setup; gameplay
   uses a clean dark map.
5. **One engine, many modes.** Generic players, roles, statuses and events,
   so new modes are cheap to add.

## Technology

| Layer | Technology |
|---|---|
| Mobile client | Flutter 3.47 / Dart 3.13, Riverpod 3 (state), GoRouter 18 (navigation) |
| Backend | Supabase: PostgreSQL 15+ with PostGIS, anonymous Auth, Realtime, Row-Level Security |
| Maps | Mapbox Maps SDK (satellite-streets for the editor, dark style for matches) |
| Device | `geolocator` (GPS with Android foreground service), `wakelock_plus`, `mobile_scanner` (QR), `qr_flutter` |

## Repository at a glance

```
nexus/
├── lib/                 Flutter app (≈ 9,600 lines of Dart)
├── test/                Automated tests (15 tests)
├── supabase/
│   ├── migrations/      16 SQL migrations — the entire backend
│   └── verification/    Read-only SQL checks to run after each migration
├── android/ ios/ …      Platform shells (Android is the target)
├── docs/                Original blueprint + previous status docs
└── report/              This documentation set
```
