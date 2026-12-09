<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 10 audit: Mission packs and release

Run on 8 December 2026 on a MacBook Pro (Mac16,7: Apple M4 Pro, 14-core CPU, 20-core GPU, 48 GB), macOS
27.2.1, Xcode 27.2, Swift 6.4.3 (package tools version 6.4), swift-format 6.4.3, XcodeGen 2.49.0. Retail
data: `Game Files/id1` (registered 1.06 packs, SHA-256 checked), `Game Files/hipnotic` and `Game Files/rogue`
(the mission packs' `pak0.pak` from the 2021 re-release, SHA-256 pinned in `verify_spawn.py` and
`RetailData`). Every retail test ran; none was skipped.

## Method

Phase 10 finishes the mission packs and checks the release. The work was ported from these C files:

* `sbar.c`: the MED (*Hipnotic*) and PGM (*Rogue*) blocks of `Sbar_DrawInventory`, `Sbar_DrawFace`,
  `Sbar_Draw` and `Sbar_Init`. The modern HUD follows vkQuake's `Sbar_DrawModern` for the same items.
* `host_cmd.c`: `Host_Give_f`, with *Hipnotic*'s weapons and *Rogue*'s separate ammunition fields.
* `sv_main.c` and `cl_parse.c`: outside `standard_quake`, the weapon in hand is sent as a bit number.
* `pr_edict.c`: `ED_ParseEpair`'s vector loop, which reads past a short value into the stack buffer.

As in Quakespasm, the pack rules follow the game folder (`-game hipnotic`, `-game rogue`), not WinQuake's
separate `-hipnotic` and `-rogue` switches. The C reference runs the packs with `-hipnotic` and `-rogue`, which
both load the folder and set the flags.

The checks against C:

1. **Spawn traces** (`verify_spawn.py`): every id1 level and every level of both packs, full traces
   (builtin calls, pointer stores, globals, edict fields, sign-on bytes, light styles). 75 traces match byte
   for byte.
2. **Campaign checkpoints** (`verify_campaign.py`, new). The harness's new `campaign` mode and
   `quaketool campaign` start each level with `+map`, turn on god mode, then put the player in every
   `trigger_secret`, every `item_sigil` and the first `trigger_changelevel`, 20 frames apiece, and press fire
   twice through the intermission that follows. A row after each step records the secrets found, the server
   flags (runes), the intermission kind and the next level. All 73 levels match. The C tables are pinned as
   the versioned fixture `QuakeHostTests/Fixtures/campaign-v1.tsv`, so the Swift suite replays them without C.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 10.1 | Done | `verify_campaign.py`: 38 id1, 18 *Hipnotic* and 17 *Rogue* levels match C row for row. The checkpoints reach every secret and rune, the scoreboard intermission, the finales of e1m7, e2m6, e3m6, e4m7, hip1m4 and hip2m5, and the next level. `CampaignTests` replays every level against `campaign-v1.tsv`; `CampaignRenderTests` draws every checkpoint of every level in Metal and in software |
| 10.2 | Done | `MissionPack` from the game folder. The classic status bar has the packs' inventory bars, weapons, armour, ammunition, items, keys and *Rogue*'s team border; the modern HUD shows the same. `give`, the weapon bit number and the vector quirk are ported. The re-release's `svc_achievement` is read and ignored (see Notes). `MissionPackHUDTests`, `MissionPackPlayTests`, `VectorParseTests`, `MissionPackTests` |
| 10.3 | Done | `quaketool benchmark` (see Performance). A sampling profile found the top cost and it was fixed. The renderer tests and `parity.sh` were run again afterwards |
| 10.4 | Done | See the distribution audit below |
| 10.5 | Done | A fresh export of the source tree builds and passes `Scripts/verify.sh` (see T10.4). Without data the launcher asks for the folder (T10.3). No Developer ID signing or notarization: the app is ad-hoc signed (`CODE_SIGN_IDENTITY "-"`) |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T10.1 | Pass | `Scripts/verify.sh` (the full suite): 281 package tests and the SwiftQuake scheme pass, 0 failed. Every level of id1, *Hipnotic* and *Rogue* loads from its checkpoints: `CampaignTests` (73 levels against C's pinned rows) and `CampaignRenderTests` (every checkpoint of all 73 levels drawn in Metal and software, none blank) |
| T10.2 | Pass | `verify_spawn.py`: "All 75 spawn traces match the C reference": the 3 Phase 3 cases, the 37 other id1 levels, 18 *Hipnotic* levels and 17 *Rogue* levels |
| T10.3 | Pass | Started with an empty data folder, the Release app's launcher opens with "Choose your Quake folder to play", the reason (no game data comes with SwiftQuake), the files it looks for, and the Choose… button; Play is disabled. Screenshot: `Docs/release/first-launch-without-data.jpg`. `LaunchSettingsTests.emptyFolderIsNotChosen` checks that an empty remembered folder means none is chosen |
| T10.4 | Pass | The tracked files and the new ones (452, no build products) were exported to an empty folder outside the project, and `Scripts/verify.sh` ran there with `SWIFTQUAKE_DATA` set: lint, the project check (XcodeGen output matches the committed project), Debug and Release builds of the package and the app, 281 package tests and the scheme's tests all pass (`Docs/release/verify.log`). The scheme's retail tests skip in that folder, because Xcode's test runner does not pass `SWIFTQUAKE_DATA` on and there is no `Game Files` above it; the same tests ran with data under `swift test`, and the 12 app tests pass with data in the project folder (0 skipped). The built app starts and shows the launcher without data (T10.3) and plays with it (`CampaignRenderTests`, `LiveSwitchTests`) |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A10.1 | Clean | `Docs/release/` holds the release record, committed with the source revision it describes: `RELEASE.md` (release settings, tool versions, hardware, frame-time summary), `timedemo-m4pro.tsv` (frame times), `verify.log` and `parity.log` (test reports), and the first-launch screenshot |
| A10.2 | Clean | Every chunk, test and audit row of Phases 0–10 has evidence in its phase's audit record (`Docs/audit-phase0.md` to `audit-phase10.md`), and every row is ticked in the design doc |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors. 281 package tests (30 new this phase) and 12 app tests pass, 0 skipped. `Scripts/parity.sh` is green end to end (`Docs/release/parity.log`), including the new `verify_campaign.py`, and the ten pinned fixtures reproduce |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | The new code has no force unwrap, `try!`, `as!`, `fatalError`, `precondition` or `@unchecked Sendable`. Unknown QuakeC fields (*Rogue*'s ammunition) are looked up with `try?` and skipped when missing, as `GetEdictFieldValue` returns null. The benchmark's `MainActor.assumeIsolated` runs from `main.swift`'s top level, which is on the main actor |
| S4 | Clean | Enums: `MissionPack`, `PackBit`. Named constants: the pack weapon bits, *Rogue*'s powered-weapon base (`lavaNailgun`), the armour bits, the campaign's sign-on frame budget and target limit |
| S5 | Clean | Names read as sentences: `files.missionPack`, `server.move(_:toCentreOf:)`, `server.entities(classNamed:)`, `server.globalNumber(named:)`, `session.changeServer(_:)`, `ScriptedPlay.campaign(assets:map:observe:)`, `StatusBar.drawHipnoticWeapons(into:)`. C names appear only in comments that cite the source |
| S6 | Clean | No new or changed Swift file is over 300 lines; the largest is `MetalRenderer+Encoding.swift` (259). The two functions that passed 40 lines were split: `give` into a weapon-bits table and `giveAmmunition`, and `ScriptedPlay.campaign` into `CampaignRun` |
| S7 | Clean | `svc_achievement` reads its string with the same bounds-checked reader as every message; message 53 and above are still refused. `give` takes its numbers through `QuakeNumber.leadingInteger`, as `atoi` does. The data folder is still only read |
| S8 | Clean | Every chunk has tests (see the Chunks table). Deferred-test ledger unchanged |
| S9 | Clean | Every new source, test, script and patch file starts with an SPDX line. No game data is committed: the campaign fixture holds only rows of numbers, class names and level names, as the Phase 3 spawn fixtures do |

## Distribution audit (10.4)

The Release app built by `xcodebuild -configuration Release`:

* `lipo -archs SwiftQuake.app/Contents/MacOS/SwiftQuake` prints `arm64`.
* `otool -L` lists only `/System/Library/Frameworks` (Foundation, AppKit, AVFAudio, CoreFoundation,
  CoreGraphics, CryptoKit, GameController, Metal, Network, QuartzCore, SwiftUI) and `/usr/lib`
  (`libobjc`, `libSystem`, and the OS's Swift runtime in `/usr/lib/swift`). There are no embedded frameworks
  and no third-party libraries.
* The bundle holds `Info.plist`, the executable, the icon, the asset catalog, `COPYING` (the GPL, version 2)
  and `NOTICE` (id Software's copyright, the licence, the source address, and that no game data is included).
  Both text files are new this phase, added through `project.yml`. The copyright string in `Info.plist` names
  id Software and the GPL.
* No retail data: no `.pak`, `.bsp`, `.mdl`, `.spr`, `.lmp`, `.wad`, `.dem`, `.sav`, `.wav`, `.ogg` or
  `progs.dat` is tracked except the synthetic `room.bsp` and `changelevel.dem` fixtures that earlier phases
  audited. `.gitignore` excludes `id1/`, `hipnotic/`, `rogue/` and `music/`.
* The source is the release: the repository holds everything needed to build, including the C reference's
  patches and scripts.

## Performance (10.3)

`quaketool benchmark` (new) plays demo1, demo2 and demo3 as timedemos through each renderer: software at
320×200, 640×480 and 1280×1024, and Metal in a 1920×1080 window at classic and native resolution and in a
3024×1964 window (a 14-inch MacBook Pro's display) at native resolution. Each frame is timed from reading the
demo to the GPU finishing it. Results on this Mac are in `Docs/release/RELEASE.md` and
`timedemo-m4pro.tsv`.

**Profile.** A sampling profile of the Release `quaketool` over the whole benchmark found that the top cost
was not drawing at all. `MetalRenderer.drawLayer` merged the 2D layer with a `map` closure once per pixel.
Made inside a main-actor class, the closure checked its executor on every call (`swift_task_isCurrentExecutor`
and its helpers): 9,492 samples, more than the software renderer's span drawer (3,661). The merge is now a
`nonisolated static` function with plain loops (`MetalRenderer.composeValues`).

| demo1, Metal | p50 before | p50 after | p99 before | p99 after |
| --- | --- | --- | --- | --- |
| 1920×1080, classic | 2.253 ms | 0.457 ms | 2.568 ms | 0.712 ms |
| 1920×1080, native | 2.413 ms | 0.593 ms | 3.044 ms | 1.633 ms |
| 3024×1964, native | 2.728 ms | 0.997 ms | 3.285 ms | 2.166 ms |

After the fix the top items are the span drawer, the palette upload and Swift's exclusivity checks, all
expected for a CPU renderer. The Metal tests and `parity.sh` passed again afterwards, so the images are
unchanged.

The design doc's row named a base M1 with 8 GB. The project has no M1, so the row was changed to this Mac at
the owner's request.

## Notes

* **The re-release's mission packs.** The `pak0.pak` files here are the 2021 re-release's. Their progs send a
  message WinQuake never had, number 52 (`svc_achievement`, a string), when a secret is found. WinQuake 1.09
  stops with "Illegible server message", and so did SwiftQuake: the first secret of `hip1m1` ended the game.
  SwiftQuake now reads and ignores it, as Quakespasm does. The C reference gets the same few lines
  (`Reference/patches/zz-rerelease-achievement.patch`) so the campaign checkpoints can compare the packs past
  their first secret. The id1 progs in the registered 1.06 packs never send it.
* **`give` did not work.** The console never forwarded `give` to the server, in any game; the server's
  handler was unreachable. It is now a forwarded command, as in `Host_Give_f`.
* **`r1m4`'s short vector.** *Rogue*'s r1m4 has `"mangle" "20"`. WinQuake reads the 20 and then whatever the
  previous vector left in `ED_ParseEpair`'s stack buffer; the spawn traces caught the difference. SwiftQuake
  keeps a 128-byte buffer on the `VirtualMachine` to read it the same way.
* **Multiplayer level lists.** `menu.c`'s Game Options menu lists the packs' levels and episodes. SwiftQuake
  has no Game Options menu yet (Phase 9 left hosting to the console), so those lists are not ported.
* **macOS 26.** The deployment target is macOS 26.0, and the release settings are unchanged. The gate machine
  runs macOS 27.2.1; no macOS 26 system was available, so the clean build ran on 27.2.1.
* **Metal 4 (after the Phase 10 commit, before the 1.0 release).** Phase 7 drew with the classic command API
  (`MTLCommandQueue`, render and blit encoders), which the audit of that phase recorded. For 1.0 the renderer
  moved to the Metal 4 types that section 6.2 of the design doc names. `GPUCommands` owns an
  `MTL4CommandQueue`, one `MTL4CommandAllocator` per frame slot and a shared event; commits carry a feedback
  handler that hands the slot back, and each slot holds what its frame read (Metal 4 command buffers retain
  nothing) until the slot is taken again. Bindings go through two `MTL4ArgumentTable`s; the renderer, each
  level, the scene targets and each presentation target keep a residency set; barriers order the scene,
  compose and present passes; read-backs copy in a compute encoder; pipelines come from `MTL4Compiler`;
  drawables are shown with `waitForDrawable`/`signalDrawable`. The software presenter draws on the same queue.
  A slot is free again once the GPU signals the queue's progress event past its commit; waiting on Metal's
  feedback handlers instead added about 2 ms to every waited-for frame in the benchmark. The frame times in
  `Docs/release/RELEASE.md` were measured again after the move and match or beat the earlier ones (Metal at
  1080p native: p99 0.76–0.87 ms, was 1.24–2.79 ms).
  Every Metal test passes, also under Metal API validation and shader validation (only the GPU capture is
  skipped there, since Xcode cannot capture with shader validation on), and `verify.sh` is green.
* **Instruments.** `xctrace record` waited on an authorization that cannot be given from a script, so the
  profile was taken with `sample` (the same sampling profiler, 1 ms interval) on the Release `quaketool`.
