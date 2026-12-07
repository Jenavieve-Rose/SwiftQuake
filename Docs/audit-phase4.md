<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 4 audit: Client and demos

Run on 7 December 2026 on Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.3 (package
tools version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked). Every retail test ran; none was skipped.

## Method

QuakeClient was written against `cl_parse.c`, `cl_main.c`, `cl_demo.c`, `cl_tent.c`, `view.c`,
`r_part.c`, `r_efrag.c` and `anorms.h`. The exit gate was checked against the C engine itself:
`Reference/capture.c`'s replay mode plays each retail demo in WinQuake and writes the opcode trace,
per-frame view and clock rows, and full client state at frames 32, 128 and 256. `quaketool replay`
writes the same from Swift, and `Reference/verify_replay.py` compares the two for all three demos in
both `playdemo` and `timedemo` pacing. `Scripts/parity.sh` now runs it after the fixture and spawn
checks.

The client follows C's numeric behaviour: positions and angles are `Float` with `Double`
intermediates where C promotes, `anglemod` is done in double precision, and particle and light die
times are stored as `Float` as in `particle_t` and `dlight_t`. Effects draw from the shared
`QuakeRandomGenerator`, one sequence per host frame, so particle positions match C's `Ref_Rand`.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 4.1 | Done | `ServerCommand` (svc 0–34), `ServerMessage`, `EntityUpdate`, `ClientData`, `SoundStart`, `TemporaryEntity`; option sets `UpdateFlags`, `ClientDataFlags`, `SoundFieldFlags`, `EntityEffects`; `ServerMessageParser` (+`Fields`, +`Records`) decodes through `NetworkMessageReader` with typed throws of `ProtocolViolation` |
| 4.2 | Done | `ClientState`, `ClientWorld` (precached models and sounds, generation per level), `ClientStats` and `ItemFlags`, baselines, statics with their leaves, light styles, scores, sign-on stages in `GameClient` |
| 4.3 | Done | `ViewCalculator` (+`Motion`): entity and view interpolation, bob, roll, punch, damage kick, stair smoothing, the intermission idle sway, view weapon and its bob, `PaletteBlender` for damage, bonus, contents and powerup shifts; `Camera` |
| 4.4 | Done | `EffectsSystem` (+`Particles`, +`Entities`, +`Temporary`): all 14 temporary entity kinds, beams, rocket and other trails, muzzle flashes and dynamic lights, particle physics with C's ramps, all driven by the seeded generator |
| 4.5 | Done | `DemoRecording` (CD track line, records, offsets) and `DemoPlayer`: `CL_GetMessage` pacing for `playdemo` and `timedemo`, level changes inside a recording, and failures wrapped as `MalformedDataError` with file, `record N, svc_x` and the file offset of the message |
| 4.6 | Done | `RenderFrame` and `HUDState`: camera, view leaf and PVS, entity poses, visible entities (256 cap), statics, view weapon, lights, particles, light style values, blended palette, interpolation fraction, sounds and CD tracks |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T4.1 | Pass | `DemoRecordingTests.brokenRecord` (short header, negative and oversized lengths, truncated payload, NaN angle; each names file, `record 1` and exact offset), `ServerMessageParserTests` truncation at every byte and invalid values, `DemoPlaybackTests.badMessageInRecord` (`bad.dem`, `record 2, svc_lightstyle`, offset of the command byte; player ends `.failed` and returns `nil` afterwards). `BinaryReader.readFloat` now reports a nonfinite float at its first byte |
| T4.2 | Pass | `DemoPlaybackTests.interpolationAndTeleports`: a 16-unit move is interpolated, a 484-unit move snaps with no in-between pose, and yaw 348.75° → 9.84° turns through 0°, never the long way |
| T4.3 | Pass | `DemoPlaybackTests.timedemoPacing`: records are read on frames [1, 1, 2, 3, 4] (the level start and first signed-on record share frame 1, as in `CL_GetMessage`), every frame has fraction 1 and client time equal to server time; normal pace spreads the same records over more than 20 frames |
| T4.4 | Pass | `DemoPlaybackTests.effectsExpire`: an explosion makes 1,024 particles and a light of radius 350 decaying at 300/s; the light is gone after 0.5 s and every particle after 5 s |
| T4.5 | Pass | `DemoPlaybackTests.missingMap` stops with an error naming `maps/absent.bsp`; `missingSound` lists `absent.wav` in `ClientWorld.missingSounds` and plays on to the end of the file |
| T4.6 | Pass | `DemoPlaybackTests.secondMap` on the `changelevel.dem` fixture: two levels (`first`, `second`) with distinct world generations, light style 0 `abc` then `m`, health 75 then 50, ends by disconnect |
| T4.7 | Pass | `RetailDemoTests` (retail data): `demo1` 975 records on `e1m3`, `demo2` 991 on `e1m4`, `demo3` 1,096 on `e1m6`; each ends by its own disconnect after 4,458 / 4,196 / 4,940 host frames (971 / 987 / 1,092 in `timedemo`), the counts WinQuake reaches |
| T4.8 | Pass | `verify_replay.py`: 80,232 opcode boundaries in `playdemo` and 80,232 in `timedemo` identical to C (26,135 / 18,186 / 35,911 per demo), 18 checkpoints match. Largest camera difference 0.000050 units and 0.000013°, well inside 1/32 unit and 0.1° |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A4.1 | Clean | The parser reads only through `NetworkMessageReader`, which bounds-checks every read and throws instead of returning C's `-1` past the end. Tests truncate every message at every byte and feed 2,000 random datagrams; each either decodes within the datagram or throws, and the reported offset is inside it |
| A4.2 | Clean | `RenderFrame` and everything it holds are `Sendable` value types (arrays and structs; models are enums over decoded asset values). `DemoPlaybackTests.snapshotsAreIndependent` keeps the first frame of `changelevel.dem`, plays on into the second map, and finds the kept frame's world, entities, HUD and palette unchanged, and a reflection walk of it finds no class instance |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors, 151 package tests (19 in QuakeClientTests) and the app tests pass, 0 skipped. `Scripts/parity.sh`: 9 fixtures, 3 spawn traces and the 3 demos in both modes match |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | No `!` force unwrap, `try!`, `fatalError`, `precondition` or `@unchecked Sendable` in QuakeClient or the replay tool |
| S4 | Clean | Commands, temporary entities, beams, stats and intermission kinds are enums; update, client-data, sound and effect flags are option sets; `nil` instead of C's `-1` for absent models and view weapons; limits (`maximumEntities`, 64 light styles, 256 visible entities, 2,048 particles) are named constants |
| S5 | Clean | `advance(delta:observer:)`, `makeFrame(delta:)`, `receive(_:observer:)`, `runParticleEffect(at:direction:count:color:)`, `potentiallyVisibleSet`, `interpolationFraction`; C names appear only in comments that cite the source |
| S6 | Clean | 31 files, largest 170 lines (`VertexNormals.swift`, generated table). `GameClient.apply(_:)` was 52 lines and now hands stats, sounds and static sounds to helpers (40 lines); the parser's `message(for:)` is a one-line-per-command switch of 42 lines |
| S7 | Clean | Demo records and server messages are bounds-checked before use; errors carry file, `record N, svc_x` and the file offset (T4.1). Indexes from the wire (models, sounds, entities, players, stats, light styles) are validated before they touch state |
| S8 | Clean | Every chunk has synthetic success, malformed and boundary tests, plus retail counts and C parity. Deferred-test ledger unchanged: nothing in Phase 4 waits for a later phase |
| S9 | Clean | Every new source and test file starts with an SPDX line. Test fixtures are synthetic (`room.bsp` from Phase 2, `changelevel.dem` built for the prototype); the retail demos are read from `Game Files/id1` and are not committed |

## Notes

- Kept from C on purpose: the console slide clamps at 0; `signOn` is not reset by `svc_serverinfo`, only
  by `reconnect`; a zero-length demo record ends playback like C's zero-byte read.
- Stricter than C: precache counts, colormaps and entity numbers outside their tables are protocol errors
  instead of out-of-bounds writes. A missing model stops playback (C calls `Host_Error`); a missing sound is
  reported and playback continues, as C's `S_PrecacheSound` returning `NULL` does.
- Left for later phases: static entity draw order and frustum culling belong to the renderers (Phases 5
  and 7), which receive the statics with their leaves; `V_DriftPitch` only matters in live play (Phase 6).
- `QuakeClientTests` depends on QuakeHost so the retail test paces frames with the same `HostClock` the
  tool and C use.
