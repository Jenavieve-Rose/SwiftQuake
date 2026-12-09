<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Developer tools

Everything here needs the retail data in place (see [Building](../README.md#building)). Run the commands from the repository root.

## Parity with the C reference

Build the scalar C reference from `../Quake/WinQuake` and check that it reproduces every pinned fixture, that `quaketool`'s level spawn traces match it byte for byte, that the three retail demos replay identically in both engines, at normal pace and in `timedemo`, that the software renderer draws the same palette indices as *WinQuake* at every checkpoint frame and stage, that local play on `e1m1` follows the same path, presses the same buttons and leaves for `e1m2` on the same frame, that every level of *Quake* and both mission packs reaches the same secrets, runes, exits and intermissions, that the mixer and saves match, and that Swift and C peers join each other's games over UDP:

```bash
Scripts/parity.sh
```

## `quaketool`

The engine's headless command-line tool. Add `-c release` for speed.

Inspect the retail program, or spawn a map and print the trace the C reference also writes (`--fields` adds every global and field):

```bash
swift run --package-path Engine quaketool program --data "../Game Files/id1"
```

```bash
swift run --package-path Engine quaketool spawn --data "../Game Files/id1" --map start
```

Play a retail demo headlessly to its disconnect, writing its message trace and the full client state at chosen frames (add `--timedemo` for one record per frame):

```bash
swift run --package-path Engine quaketool replay --data "../Game Files/id1" --demo demo1 --frames 32,128,256 --out /tmp/demo1
```

Play a demo through the software renderer and write, at each chosen frame, the 3D view after every raster stage (world, models, weapon, particles), its depth buffer, and the finished 320 × 200 screen with status bar and console, in the C reference's `.idx`, `.z16` and `.pal` formats:

```bash
swift run --package-path Engine quaketool render --data "../Game Files/id1" --demo demo1 --frames 32,128,256 --out /tmp/demo1-render
```

Start a local game on `e1m1` and play it headlessly: 120 frames running and firing as a table, or a waypoint route walked to the exit, writing every frame's position, health, shells and items and every button touched:

```bash
swift run --package-path Engine quaketool encounter --data "../Game Files/id1"
```

```bash
swift run --package-path Engine quaketool route --data "../Game Files/id1" --route Engine/Tests/QuakeHostTests/Fixtures/e1m1-route.tsv --out /tmp/e1m1-route
```

Run a game in real time with no window, driven by console commands on standard input. It prints the console and an `@state <sign-on> <level>` line at each sign-on stage, and it is what `Reference/verify_network.py` plays against the C engine:

```bash
swift run --package-path Engine quaketool netpeer --data "../Game Files/id1"
```

Walk a level's checkpoints headlessly: every secret, every rune, then the exit and through the intermission, printing the table `Reference/verify_campaign.py` compares with the C engine (add `--game hipnotic` or `--game rogue` for the mission packs):

```bash
swift run --package-path Engine quaketool campaign --data "../Game Files/id1" --map e1m1
```

Time every frame of the retail demos as a timedemo in both renderers at several sizes, and print p50, p95, p99 and the worst frame:

```bash
swift run -c release --package-path Engine quaketool benchmark --data "../Game Files/id1" --demo demo1,demo2,demo3 --repeats 3
```
