<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# C reference harness

The behavioural oracle for SwiftQuake's parity tests: id Software's *WinQuake* built as a scalar
arm64 executable, with small capture hooks. The 2.0 extended profile's oracle, vkQuake 1.37, lives in
`vkquake/` and has its own README.

| File | Purpose |
| --- | --- |
| `build.py` | Exports `Quake/WinQuake` at the pinned Git revision `bf4ac42`, applies `patches/`, and compiles with `-ffp-contract=off` into `Reference/build/quake-reference` (links only `libSystem`); with `network=True`, `quake-netpeer` swaps `net_none.c` for id's UDP drivers (`net_bsd.c`, `net_dgrm.c`, `net_udp.c`) |
| `reproduce.py` | Builds, runs the `host` and `room` capture modes in a private directory, and checks the nine pinned fixtures byte for byte |
| `capture.c`, `asset_probe.c`, `reference.h` | Capture modes, the injected clock and the seeded random generator |
| `patches/` | arm64 fixes (pointer-width offsets, a restored prototype), capture hooks, and `udp-macos.patch` (BSD socket address layout for `net_udp.c` and `net_dgrm.c`) |
| `Fixtures/` | Pinned outputs whose Swift consumers arrive later: `room.idx`/`.pal`, `ramp.idx`/`.pal` (Phase 5) and `room.traces.tsv` (Phase 6) |
| `verify_spawn.py`, `verify_replay.py`, `verify_software.py`, `verify_encounter.py` | Run a capture mode in C and the matching `quaketool` command, and compare: level spawns (Phase 3), demo playback (Phase 4), software-rendered images (Phase 5), and local play on `e1m1` (Phase 6) |
| `verify_network.py` | Runs `quake-netpeer` and `quaketool netpeer` in real time against each other over UDP, Swift client to C server and C client to Swift server, on the loopback and the LAN address: both sign on, chat, survive `changelevel e1m2` and leave (Phase 9) |

The other three pinned fixtures live in the test targets that use them: `room.bsp`
(`QuakeAssetsTests`), `commands.txt` (`QuakeCommandsTests`) and `host-time.tsv` (`QuakeHostTests`).

The `encounter` mode starts a game with `+map e1m1` and plays it at 60 host frames a second: 120
frames running and firing, or, with `QUAKE_ROUTE` naming a waypoint table, a walk to the exit that
records every button and the exit on first touch. Its input `e1m1-route.tsv` and its three captures
(`e1m1-encounter.tsv`, `e1m1-route-trace.tsv`, `e1m1-contacts.tsv`) are pinned in
`QuakeHostTests/Fixtures`; `verify_encounter.py` checks that C still reproduces them and that
`quaketool encounter` and `quaketool route` match.

Run it with `Scripts/parity.sh`. The original `Host_Init` reads `gfx.wad` and `default.cfg`, so
the retail packs are required (`SWIFTQUAKE_DATA` or `Game Files/id1`); they are hash-checked and
linked read-only, never modified.
