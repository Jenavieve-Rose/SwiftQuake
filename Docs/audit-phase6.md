<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 6 audit: Server and playable map

Run on 8 December 2026 on Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.3 (package
tools version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked). Every retail test ran; none was skipped.

## Method

QuakeServer was written against `world.c`, `sv_phys.c`, `sv_move.c`, `sv_user.c`, `sv_main.c`,
`pr_cmds.c` and `host_cmd.c`; QuakeNetworking's loopback against `net_loop.c` and `net_main.c`; the
session against `host.c`, `cl_main.c`, `cl_input.c`, `cmd.c` and `view.c`. The exit gate was checked
against the C engine itself. `Reference/capture.c`'s `encounter` mode starts a retail game with
`+map e1m1` and runs WinQuake at 60 host frames a second with its own server, client and loopback
in one process: either 120 signed-on frames running forward and firing from the 61st, or (with
`QUAKE_ROUTE`) the 92-leg waypoint table `e1m1-route.tsv` walked to the exit, recording every
button and the exit on first touch and stopping once the player is on `e1m2`. `quaketool encounter`
and `quaketool route` drive the Swift `GameSession` the same way, and `Reference/verify_encounter.py`
compares them. `Scripts/parity.sh` now runs it after the fixture, spawn, replay and software checks.

The server follows C's arithmetic exactly: `Float` with `Double` where C promotes (`sv.time`,
`host_frametime`, `0.5` and `1.0` literals), no fused multiply-add, dot products summed left to
right, saturating float-to-int conversions. It also follows C's frame order in full: the per-frame
`rand()`, `Cbuf_Execute` with `map` and `changelevel` spawning inline (and the 0.1-second frame time
`SV_SpawnServer` leaves for the rest of that frame), `CL_SendCmd`, `Host_ServerFrame`,
`CL_ReadFromServer` and `V_DriftPitch`. The host, client and server share one random generator, as
WinQuake's one `rand()`. The result is not merely within tolerance: every row of both tables is
identical to C's.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 6.1 | Done | `ClipHull` and `MapHulls` (hull 0 from the draw tree, hulls 1 and 2 from the clip nodes, box hulls for entities, hull choice by box size), `HullTrace` (`SV_RecursiveHullCheck` with its back-off and `DIST_EPSILON`), `TraceResult`, `CollisionWorld` (`SV_PointContents` with currents as water, `SV_TestEntityPosition`, `SV_Move` with missile boxes and `SV_ClipToLinks`) |
| 6.2 | Done | `AreaTree` (`SV_CreateAreaNode`: 32 nodes, depth 4), solid and trigger lists in C's link order, `ServerRuntime+Links` (`SV_LinkEdict`, `SV_TouchLinks`, `SV_Impact`); the route's contact list matches C's order of first touches |
| 6.3 | Done | `ServerRuntime+Physics` (`SV_Physics`, thinks, gravity, toss, bounce, fly, missiles), `+FlyMove` (`SV_FlyMove`), `+Walk` and `+Movement` (players: stairs, wall friction, unstick, water jump, noclip, step, water transitions), `+Pusher` (`SV_PushMove`), `+PlayerMove` (`SV_ClientThink`: friction, edge friction, acceleration, air and water movement, view roll) |
| 6.4 | Done | `GameServer.runFrame` (`Host_ServerFrame`): new connections, `SV_RunClients` (client messages, `PlayerPreThink`, physics, `PlayerPostThink`), `StartFrame`, thinks and touches. The eight world builtins: `traceline`, `checkclient`, `walkmove`, `droptofloor`, `checkbottom`, `pointcontents`, `aim`, `movetogoal`, with `SV_NewChaseDir`. Also sound, particle, print, `stuffcmd`, `WriteByte` and its kin, `setspawnparms`, `cvar_set`, `localcmd` and `changelevel`; client string commands (`prespawn`, `spawn`, `begin`, `name`, `color`, `kill`, `god`, `notarget`, `noclip`, `fly`, `pause`, `say`) |
| 6.5 | Done | `LoopbackChannel` (`net_loop.c`: one reliable message in flight per end, 8,192-byte queues, unreliable datagrams dropped when full). The protocol 15 writer: server info, model and sound lists, baselines and the sign-on buffer, `svc_time`, client data, entity updates against baselines with the fat PVS, sounds, reliable updates, `reconnect` on level change |
| 6.6 | Done | `GameSession` owns the `GameHost`, the `GameServer`, the `GameClient` and the channel; `HostFrameRunner` lets it run `map`, `changelevel`, `restart`, `reconnect`, forwarded commands and the frame's stages in `_Host_Frame` order. `ButtonStates` is the client's `MoveControls` (`CL_KeyState`). `ScriptedPlay` drives the route to the exit |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T6.1 | Pass | `HullTraceTests`: point-hull traces through `room.bsp` match `room.traces.tsv`, captured from C, bit for bit (fraction, end, normal, start-solid and all-solid); box hulls; point contents |
| T6.2 | Pass | `WorldBuiltinTests` on retail `e1m1`, with a soldier moved in front of the player: `droptofloor` lands it, sets on-ground and the world as ground, and fails without moving in solid; `walkmove` steps exactly 8 units toward the player and refuses a monster in the air; `movetogoal` moves at most its distance and not at all in the air; `checkclient` finds the living player and not a dead one; `aim` bends the pitch toward a soldier 30 units up (within 10⁻⁶ of C's formula) and keeps a clear miss |
| T6.3 | Pass | `PusherTests`: a door carrying two riders moves one unit with both; when a fixed box wedges the second rider, the door, its `ltime` and both riders go back exactly, and `door_blocked` reverses the door |
| T6.4 | Pass | `ScriptedPlayTests.encounterMatchesC` and `verify_encounter.py`: all 120 rows identical to C (largest difference 0 units): the player starts at (480, −352, 88.33), runs to (480, 29.82, 24.03) and fires two shells |
| T6.5 | Pass | The route presses buttons 13, 25, 63, 61 and 62 and touches exit 144 (`trigger_changelevel`), in that order in both engines; `contacts.tsv` is identical |
| T6.6 | Pass | Both engines enter `e1m2` at frame 2,459 with 50 health, 25 shells and item bits 4097 (the changelevel parms raise 9 health and 0 shells to the minimums); all 2,452 route rows are identical |

`ScriptedPlayTests.dieAndRestart` covers the rest of the phase goal: the player takes 500 damage,
dies, waits out the death animation, presses jump, and QuakeC's `respawn` (`localcmd("restart")`)
brings back `e1m1` with the player at 100 health.

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A6.1 | Clean | `ClipHull`, `HullTrace`, `CollisionWorld` and `AreaTree` import only QuakeAssets and QuakeVM. Their inputs are the server's own `BSPMap`, its area tree and the `EntityStore` passed into each call; they hold no global or static state and see no client type |
| A6.2 | Clean | `SV_TouchLinks` walks a copy of the node's trigger list and skips any trigger that a touch removed or moved before its turn; WinQuake followed a saved `next` pointer into freed memory. `TouchRemovalTests`: two triggers in one node, the first's `multi_touch` kills the second through `killtarget`; the walk finishes, the second is free and never ran. `SV_FlyMove` stops when an impact removed its mover, and the pusher skips freed entities |
| A6.3 | Clean | QuakeClient depends on QuakeAssets, QuakeCommands and QuakeFoundation only, so the package graph refuses an import of QuakeServer; no file in QuakeClient, QuakeSoftwareRenderer or QuakeNetworking names the server. The protocol vocabulary both sides need (`ServerCommand`, `ClientCommand`, `QuakeProtocol`, the message flags) moved to QuakeFoundation. Only QuakeHost's `GameSession` sees both, and they talk only through `LoopbackChannel` |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors, 185 package tests (14 in QuakeServerTests, 4 in QuakeNetworkingTests, 3 scripted-play tests) and the app tests pass, 0 skipped. `Scripts/parity.sh`: 9 fixtures, 3 spawn traces, the 3 demos in both replay modes, the 54 software-rendered images, and the e1m1 encounter, route and contacts match |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | No `!` force unwrap, `try!`, `as!`, `fatalError`, `precondition` or `@unchecked Sendable` in QuakeServer, QuakeNetworking, QuakeHost or the QuakeClient changes. QuakeC faults throw `VirtualMachineError`; the session turns them into a console message and stops the level, as `Host_Error` does |
| S4 | Clean | Move types, solids, move kinds, damage kinds, client commands and write destinations are enums; entity flags, client-data bits, sound fields and `SV_FlyMove`'s contacts (`floor`, `wall`, `stuck`, `cornered`, which were C's 1, 2, 3 and 7) are option sets; limits (`stepHeight`, `floorNormal`, `maximumClipPlanes`, `QuakeProtocol.maximumDatagram`, `maximumMessage`) are named constants; a missing trace entity is `nil` |
| S5 | Clean | `GameSession.advance(by:)`, `enqueue(_:)`, `GameServer.runFrame(frameTime:channel:runsWorld:)`, `status(of:)`, `takeHostCommands()`, `LoopbackChannel.sendReliable(_:from:)`, `receive(at:)`, `canSendReliable(from:)`, `HostFrameRunner.run(_:context:)` and `perform(_:controls:)`, `ScriptedPlay.route(_:assets:)`; C names appear only in comments that cite the source |
| S6 | Clean | 32 server files and 1 networking file, largest 245 lines (`CollisionWorld.swift`). Six functions over 45 lines were split: `SV_FlyMove`'s contacts and stops, `SV_PushMove`'s block test and undo, `SV_movestep`'s step-down trace, `SV_WalkMove`'s press-down, `Host_Spawn_f`'s sign-on message, `SV_WriteClientdataToMessage`'s flags, and the host's command stage. `ServerFields.init` (67 lines) is a table, one field lookup per line. Six remain a little over 40 (`HullTrace.check` 46, `GameHost.advance` 45, `newChaseDirection` 44, `flyMove` 43, `aim` 42, `ScriptedPlay.route` 41), each one C routine kept whole |
| S7 | Clean | Client messages are read with `NetworkMessageReader`; a short read or an unknown command drops the client with WinQuake's message (`GameServerTests.badClientMessage`: truncated move, unknown byte, `clc_bad`, disconnect). Entity numbers from QuakeC are validated before use; models and sounds must be precached; a reliable message that would overflow the loopback queue throws `ChannelOverflow` |
| S8 | Clean | Every chunk has tests: the pinned C traces (T6.1), retail builtin and pusher tests (T6.2, T6.3, A6.2), malformed client messages, loopback ordering, window and overflow, and full C parity on the encounter and route (T6.4–T6.6). Deferred-test ledger unchanged: nothing in Phase 6 waits for a later phase |
| S9 | Clean | Every new source, test and script file starts with an SPDX line. The new fixtures are the route table (92 waypoints written for this test) and the C engine's own capture tables (player positions and counters, no game data) |

## Notes

* **Deliberate deviations.** `svc_print`'s server banner reports the `progs.dat` header CRC (5927);
  WinQuake prints the CRC of the whole file. `map` discards a running level without running its
  `ClientDisconnect`, which only prints and plays a sound nobody hears. Commands that need other
  players or later phases (`status`, `tell`, `kick`, `ping`, `give`, `ban`) are ignored by the server
  for now. A forwarded command's arguments are rejoined from words, so quoted spacing is lost.
* **Frame random draw.** `_Host_Frame` calls `rand()` before `Host_FilterTime` can reject a frame;
  the Swift host draws only for frames it runs. At 60 frames a second, as in every test, both draw
  once per frame.
* **C quirks kept.** `SV_WalkMove` sets on-ground after a step only when the *mover* is a BSP
  solid, so a player never does; `SV_CheckWaterTransition` stores the contents, not the level, as
  the water level on leaving water; one `steptrace` is shared by both fly moves of a step.
* **Scripts in parity runs.** The C reference's run folder holds only the packs, so `ScriptedPlay`
  reads `quake.rc` and `default.cfg` from the packs alone. A player's own `config.cfg` (always run,
  for instance) would otherwise double the run speed and change every row.
