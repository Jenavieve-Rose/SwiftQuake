<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 8 audit: Player experience

Run on 8 December 2026 on Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.3 (package
tools version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked), plus `Game Files/hipnotic` and `Game Files/rogue` for the launcher's game choice.
Every retail test ran; none was skipped.

## Method

Phase 8 turns the engine into a game a player can launch. The work was ported from these C files:

* `keys.c` (`Key_Event`, `Key_Console`, `Key_Message`) and `console.c`.
* `menu.c`: every menu but the network ones.
* `snd_dma.c`, `snd_mix.c` and `snd_win.c`.
* `cd_win.c`, `in_win.c`, `view.c` (`BuildGammaTable`) and `host_cmd.c` (`Host_Savegame_f`,
  `Host_Loadgame_f`).
* `pr_edict.c` (`ED_Write`, `ED_ParseGlobals`).
* `common.c` (`COM_AddGameDirectory`).

The checks against C are byte comparisons with the reference harness: the 512-frame mix and the save
round trip (`Scripts/parity.sh`). Everything else is checked by tests in Swift.

The app is new. Here is how it is put together:

1. **Launcher.** A SwiftUI window picks the data folder, the game (`id1`, or `hipnotic` or `rogue`
   when their `pak0.pak` is present), the renderer and full screen. The choices are remembered in
   `UserDefaults`.
2. **Game window.** Play opens an AppKit `GameView` hosting a `CAMetalLayer`. A `CADisplayLink`
   calls `GameController.tick` once per refresh.
3. **Each tick:**
   1. Poll the game controller.
   2. Advance the `GameSession` by the elapsed wall time.
   3. Draw the level frame or, before a level is shown, the console and menus alone. Either
      renderer can draw.
   4. Mix sound into the `AudioRing`.
   5. Keep the level's CD track playing.
4. **Bindings and volumes** live in each game's `config.cfg` in Application Support, written as
   the game quits, as `Host_WriteConfiguration` writes it.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 8.1 | Done | **Keys:** `KeyMapping` turns Mac key codes into Quake key numbers by position, with the key left of 1 as the console key. Shift, control and option are `shift`, `ctrl` and `alt`. `KeyboardState.handle` follows `Key_Event`: escape is never bindable, console keys type at the console, function keys keep their bindings in menus, releases always end `+button` commands, and autorepeat is ignored except backspace and pause. **Mouse:** `IN_MouseMove` is in `GameClient.makeMove`, with `sensitivity`, `m_yaw`, `m_pitch`, `m_forward`, `m_side`, `+mlook`, `lookstrafe` and `lookspring` (`IN_MLookUp` starts pitch drift). `GameView` hides and holds the pointer only while the game has the keys and the window is in front. **Bindings:** the options menu's keys page binds and unbinds through `bindnames`. **Game controllers:** `ControllerInput` reports pad buttons as `JOY1`–`JOY4` and `AUX1`–`AUX16`, and the d-pad as `AUX29`–`AUX32` (the POV hat of `in_win.c`). Nothing is bound by default (D-2). Tests: `HostScreenTests` (9 cases) |
| 8.2 | Done | `SoundMixer` (T8.1). `AudioOutput` connects an 11,025 Hz stereo `AVAudioSourceNode` to `AVAudioEngine`'s main mixer, which resamples for the device. On `AVAudioEngineConfigurationChange` (a device change) and after wake, the engine is rebuilt. `GameAudio.paint(into:)` paints from the ring's played position, as `S_Update_` paints from the DMA position. Menu sounds go through `S_LocalSound`. `AudioRingTests` |
| 8.3 | Done | **Status bar, intermission and finale:** from Phase 6, drawn by `ScreenOverlay`. **Console:** half height while open, full until sign-on, sliding at `scr_conspeed`, with the input line, 32 lines of history, tab completion (commands, then variables, newest first), page up and down, home and end, and the chat line. **Menus:** `MenuSystem` ports main, single player (with "start a new game?"), load, save (12 slots read from save headers), multiplayer ("No Communications Available" until Phase 9), options (all 12 lines, `M_AdjustSliders`), keys, the six help pages and quit (the eight messages). Each menu emits `MenuDrawing` steps that `ScreenOverlay` draws, so both renderers show the same layer, over the game or the console. `gamma` is applied through `BuildGammaTable`. `sizeup`, `sizedown`, `disconnect` and `maxplayers` were added |
| 8.4 | Done | Ticked earlier in the phase: `SavedGame`, `SaveDirectory`, `CLocaleNumbers`, `GameServer.restore`; see T8.2 and A8.2 |
| 8.5 | Done | `MusicPlayer` plays `svc_cdtrack`'s track, looped, from `music/trackNN.wav`, else `.ogg`, searching the mission pack's folder before `id1`. Tracks 0 and 1 (the CD's data track), a missing file or an unreadable one leave the music silent and the game unaffected. `bgmvolume` 0 pauses the track, as `CDAudio_Update` pauses the CD. `MusicPlayerTests` (5 cases) |
| 8.6 | Done | **Launcher:** `LaunchView` and `LaunchSettings`. **Game choice:** `GameFileSystem(directory:game:)` puts the chosen folder over `id1` as `COM_AddGameDirectory` does, and `GameFileSystem.games(in:)` lists the folders that hold a pack (`MissionPackTests`). **Integer scaling:** `PresentationLayout.Scaling.integer` gives software mode the largest whole multiple of 320 × 200 with square pixels, centred (`IntegerScalingTests`), and the window resizes in whole steps of the screen. **Full screen:** the Mac's own borderless full screen, from the launcher or the window's controls. **Retina:** the layer follows the window's backing scale. **Focus loss:** releases keys, pointer, sound and music. **Sleep and wake:** wake resets the wall clock and the audio engine. **Persistence:** folder, game, renderer and full screen in `UserDefaults` (`LaunchSettingsTests`); bindings and volumes in `config.cfg` |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T8.1 | Pass | `Reference/verify_mix.py`: the scripted `e1m1` scene's 512 frames of 16-bit stereo from `quaketool mix` equal WinQuake's `snd_dma.c`/`snd_mix.c` output byte for byte, and its pinned digest |
| T8.2 | Pass | `Reference/verify_save.py`: the C engine's save of the encounter loads in Swift, which re-saves it identically but for the comment line (3,300 lines). C then loads the Swift save and writes it back byte for byte |
| T8.3 | Pass | Engine: `SaveAndResumeTests` plays `e1m1`, saves, starts a new session, loads, checks the player's origin, health, shells and items, moves on and changes to `e1m2`. App: `GameLoopTests.fullLoop`, once per renderer. The real `GameController`, drawing into a 960 × 600 Metal layer, starts a new game through the main and single-player menus, saves through the save menu, quits through the quit menu (which writes `config.cfg`), starts again, loads through the load menu and changes map from the console |
| T8.4 | Pass | `GameLoopTests.refocusReleasesKeys`: `+forward` held by its bound key is released when the window loses focus, stays released when focus returns, and works again on the next press |
| T8.5 | Pass | `GameLoopTests.fullLoop` with the software and the Metal renderer on Apple Silicon. It starts from a `LaunchChoice`, the value the launcher's Play button hands the game window. The launcher window itself was started from the built app with the retail folder and showed no errors. `GameLoopTests.missionPacks` starts a new game in `hipnotic` and `rogue` and plays 300 frames without an error |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A8.1 | Clean | The `AVAudioSourceNode` block captures only the `AudioRing`. It reads the two buffer pointers from the buffer list and calls `AudioRing.render`. `render` takes the lock with `withLockIfAvailable`: if the game is painting at that moment it plays silence for that buffer and never waits. It copies into the device's buffers from samples allocated once in `init`, and zeroes what it played. There is no allocation, logging, I/O or call into the game. `AudioRingTests.renderPathIsRealTimeSafe` reads `render`'s source and fails on any blocking lock, allocation, printing, file or queue use |
| A8.2 | Clean | `SavedGameTests` writes and reads a save under the `de_DE` locale (decimal comma). Numbers go through `CLocaleNumbers`, which parses the C locale's form itself, and the file is unchanged |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors. 229 package tests (34 new this phase) and 10 app tests pass, 0 skipped. `Scripts/parity.sh` is green end to end. The app target now links the engine products it uses, and the test target those its tests import |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | No force unwrap, `try!`, `as!`, `fatalError`, `precondition` or `@unchecked Sendable` in the new code. `GameView`'s unused `init?(coder:)` returns `nil`. `AudioRing` is `Sendable` through a `Mutex`. Window and workspace notifications reach the main actor carrying only an `ObjectIdentifier` |
| S4 | Clean | `KeyDestination`, `MenuSystem.Page`, `PresentationLayout.Scaling` and `GameDisplay.Backend` are enums. Key numbers, the ring size, the history size, the 31-character chat limit, the 12 save slots and the 6 help pages are named constants |
| S5 | Clean | Names read as sentences: `session.openMainMenu()`, `controller.loseFocus()`, `ring.render(frameCount:left:right:)`, `music.play(track:volume:)`, `GameFileSystem(directory:game:)`, `files.looseFileURL(_:)`. C names appear only in comments that cite the source |
| S6 | Clean | No new or changed file is over 300 lines: the largest are `GameHost.swift` (258) and `MenuSystem.swift` (217), and the app's 11 files hold 959 lines. Every function written or grown in this phase is under 40 lines. `QuakeProgram.init(data:file:)` was already 41 lines and is unchanged |
| S7 | Clean | Saves are parsed as untrusted text (`SavedGame.init(bytes:file:)` throws `MalformedDataError`), and save names may not contain `..`, start at the root or be empty. `-game` names must be a plain folder beside `id1`. Music and save paths stay inside their folders. `progs.dat` now accepts parameter widths 0 to 3, the range `PR_EnterFunction` can copy, so the 2021 re-release progs in the test data load |
| S8 | Clean | Every chunk has tests: host screen and menus, the audio ring, music, mission packs, integer scaling, launch settings, saves, and the app's game loop in both renderers. Deferred-test ledger unchanged |
| S9 | Clean | Every new source and test file starts with an SPDX line. No game data is committed. Save and mix fixtures pin SHA-256 digests only |

## Notes

* **Mission packs.** The launcher offers `hipnotic` and `rogue`, and both start and play. Their
  engine changes (status bar items, extra QuakeC behaviour) and the spawn traces stay in Phase 10
  (10.2, T10.2). The packs in the test data are the 2021 re-release. Their `progs.dat` declares
  engine extensions (`ex_bprint`, `ex_draw_*` and others) with first statement 0 and parameter
  widths 0. WinQuake 1.09 runs such a call as an immediate return, and so does SwiftQuake. D-7
  still applies: no re-release-only feature is implemented.
* **Start-up.** WinQuake plays `demo1` to `demo3` behind the console at start-up. SwiftQuake opens
  the main menu instead; `startdemos` and `stopdemo` are accepted and do nothing.
* **Full screen.** "Borderless full screen" uses the Mac's own full-screen Space: no title bar, the
  menu bar and Dock hidden, no display mode change.
* **Controllers.** Thumbsticks act as eight bindable direction keys rather than analogue axes,
  because binding is the only layout a player sets up (D-2). Analogue look is left for when a
  layout is decided.
* **Play-testing.** The automated loop drives the real controller, menus and renderers. Feel
  (mouse speed, sound levels, window behaviour) is for the player to judge, as agreed for this
  phase.
