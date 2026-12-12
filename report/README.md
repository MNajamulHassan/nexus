# MANHUNT (Nexus) — Project Report

This folder is the complete reference for the project: what it is, how it
works, how to run it, how the code is organized, and where it stands today.
Read it in order the first time; after that use it as a lookup.

| # | Document | Read it when you want to… |
|---|---|---|
| 01 | [Project overview](01_PROJECT_OVERVIEW.md) | understand what the game is and who it's for |
| 02 | [Architecture](02_ARCHITECTURE.md) | see how client, server, maps and realtime fit together |
| 03 | [Setup, build & deployment](03_SETUP_AND_DEPLOYMENT.md) | run the app, apply database migrations, build an APK |
| 04 | [How the game works (end to end)](04_HOW_THE_GAME_WORKS.md) | follow a match from "Create Game" to "Results" |
| 05 | [Database & API reference](05_DATABASE_AND_API.md) | look up a table, an RPC, or a security rule |
| 06 | [Codebase guide](06_CODEBASE_GUIDE.md) | find which file does what |
| 07 | [**Current state of the project**](07_CURRENT_STATE.md) | know what works, what's missing, what's risky |
| 08 | [Software Requirements Specification](08_SRS.md) | see every requirement, its status and its acceptance test |
| 09 | [QA & engineering audit](09_QA_AUDIT_REPORT.md) | see the bugs found, the fixes, and the manual test plan |
| 10 | [Change log for branch `Alrayyan`](10_CHANGELOG_ALRAYYAN.md) | see exactly what this branch changed and why |

Older docs that are still valid live in [`../docs/`](../docs/):
`PROJECT_BLUEPRINT.md` (the original 1,800-line product spec),
`CURRENT_STATE.md` and `TARGET_STATE.md` (the previous status snapshot and
roadmap).

## The project in 30 seconds

* **What:** a real-world multiplayer hide-and-seek game. Players move
  around outside, and their phones' GPS positions drive the game.
* **Stack:** Flutter (Android) + Supabase (Postgres/PostGIS, Auth,
  Realtime) + Mapbox.
* **Modes:** Hide & Seek, Infected (multiplayer); Zombie Mode (solo, local).
* **Design rule:** the server decides everything that matters (roles,
  catches, reveals, timers, who won). Phones only report GPS and ask to
  catch someone.
* **Status:** the core loop is feature-complete for an Android demo. It
  still needs the new database migration applied, a multi-phone field test,
  and release signing before it can go to the Play Store. Taunts, boundary
  penalties, pause and scoring are not built. Full detail in
  [07](07_CURRENT_STATE.md).
