<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Release record: Phase 10

The record of the release build at the Phase 10 commit (A10.1). The source revision is the commit that holds
this file, "Phase 10: Mission packs and release".

## Hardware and tools

| | |
| --- | --- |
| Machine | MacBook Pro (Mac16,7), Apple M4 Pro: 14-core CPU (10 performance, 4 efficiency), 20-core GPU, 48 GB |
| System | macOS 27.2.1 (26B131) |
| Tools | Xcode 27.2 (27B52), Swift 6.4.3, swift-format 6.4.3, XcodeGen 2.49.0 |
| Data | Registered Quake 1.06 `id1` packs; the 2021 re-release's `hipnotic` and `rogue` `pak0.pak` (SHA-256 pinned) |

## Release settings (`project.yml`)

* `arm64` only (`ARCHS arm64`, `ONLY_ACTIVE_ARCH NO`), deployment target macOS 26.0.
* Swift 6 language mode, complete strict concurrency, warnings as errors; upcoming features `ExistentialAny`,
  `MemberImportVisibility`, `InferIsolatedConformances`, `NonisolatedNonsendingByDefault`.
* Release: `-O`, whole-module optimization. Hardened runtime on; App Sandbox off (the data folder is chosen
  by the player).
* Ad-hoc signed (`CODE_SIGN_IDENTITY "-"`); no Developer ID signing or notarization. Players build from
  source.
* The app carries `COPYING` and `NOTICE`. It links only system frameworks and contains no game data.

## Test reports

* `verify.log`: `Scripts/verify.sh` in a fresh export of the source tree (every tracked file, no build
  products), with `SWIFTQUAKE_DATA` set: lint, project check, Debug and Release builds, 281 package tests and
  the app scheme. All passed.
* `parity.log`: `Scripts/parity.sh` in the working tree: the 10 pinned fixtures, 75 spawn traces, 6 demo
  replays, 54 software images, local play on e1m1, 73 campaign checkpoints, the sound mix, saves and the
  UDP sessions with WinQuake. All match.
* `first-launch-without-data.jpg`: the launcher started with no data folder (T10.3).

## Performance

`timedemo-m4pro.tsv`, from `quaketool benchmark --demo demo1,demo2,demo3 --repeats 3` on the idle machine.
Each demo plays as a timedemo (one demo message per frame). Each frame is timed from reading the demo to the
GPU finishing the picture, so it includes the CPU work, the upload and the GPU. Three timed passes follow one
warm-up pass. Percentiles are in milliseconds; `max` is the frame that loads the level.

| Renderer | Size | p50 (ms) | p95 (ms) | p99 (ms) |
| --- | --- | --- | --- | --- |
| Software | 320×200 | 0.71–0.82 | 1.18–1.22 | 1.33–1.48 |
| Software | 640×480 | 1.69–2.04 | 2.92–3.13 | 3.24–3.55 |
| Software | 1280×1024 | 4.86–5.32 | 7.11–8.36 | 7.93–12.80 |
| Metal | 1920×1080, classic | 0.40–0.67 | 0.58–0.86 | 0.67–1.49 |
| Metal | 1920×1080, native | 0.55–1.36 | 0.78–2.22 | 1.24–2.79 |
| Metal | 3024×1964, native | 0.98–1.53 | 1.23–2.23 | 1.36–2.56 |

Ranges run across demo1, demo2 and demo3. Every configuration is far below a 120 Hz display's 8.3 ms, except
the software renderer's 1280×1024 mode, whose p99 on demo3 is 12.8 ms.
