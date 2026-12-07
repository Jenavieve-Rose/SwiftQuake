<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# C reference harness

The behavioural oracle for SwiftQuake's parity tests: id Software's *WinQuake* built as a scalar
arm64 executable, with small capture hooks.

| File | Purpose |
| --- | --- |
| `build.py` | Exports `Quake/WinQuake` at the pinned Git revision `bf4ac42`, applies `patches/`, and compiles with `-ffp-contract=off` into `Reference/build/quake-reference` (links only `libSystem`) |
| `reproduce.py` | Builds, runs the `host` and `room` capture modes in a private directory, and checks the eight pinned fixtures byte for byte |
| `capture.c`, `asset_probe.c`, `reference.h` | Capture modes, the injected clock and the seeded random generator |
| `patches/` | arm64 fixes (pointer-width offsets, a restored prototype) and capture hooks |
| `Fixtures/` | Pinned outputs whose Swift consumers arrive later: `room.idx`/`.pal`, `ramp.idx`/`.pal` (Phase 5) and `room.traces.tsv` (Phase 6) |

The other three pinned fixtures live in the test targets that use them: `room.bsp`
(`QuakeAssetsTests`), `commands.txt` (`QuakeCommandsTests`) and `host-time.tsv` (`QuakeHostTests`).

Run it with `Scripts/parity.sh`. The original `Host_Init` reads `gfx.wad` and `default.cfg`, so
the retail packs are required (`SWIFTQUAKE_DATA` or `Game Files/id1`); they are hash-checked and
linked read-only, never modified.
