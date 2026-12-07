<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 1 audit: core runtime

Run on 7 December 2026 on Apple Silicon (arm64), macOS 27.2, Xcode 27.2, Swift 6.4.3 (package tools
version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs, SHA-256 checked).
No Phase 1 test reads retail data.

## Method

The existing Phase 1 code was read line by line against `cmd.c`, `common.c`, `cvar.c`, `keys.c`,
`cl_input.c` and `host.c`. The differences found were fixed:

- **Numbers:** console numbers now parse with `Q_atof` (`QuakeNumber.value(of:)`): hexadecimal, `'c'`
  character values, a repeated decimal point, no leading space and no `+`. Before, the C library's
  `atof` rules were used.
- **Tokenizer:** a signed `char` makes bytes 128–255 separators outside quotes.
- **Messages:** `exec`, `echo`, `alias`, `bind`, `unbind` and `stuffcmds` print WinQuake's exact
  messages, including the usage lines. Unknown names print `Unknown command "x"`. `echo` and `alias`
  keep a trailing space after each word.
- **Lookup order:** commands come first, then aliases (newest first, case-insensitive), then
  case-sensitive variables. Commands the caller owns must be registered, as `Cmd_AddCommand` requires.
- **Keys and bindings:** keys are typed `Key` numbers 0–255 with the `keys.c` name table. A single
  character is case-sensitive, so `W` and `w` are different keys. `bind` takes exactly one command
  argument. Bindings are a `[256 of String?]`, which keeps never-bound and unbound keys apart.
  `config.cfg` holds bindings in key order, then archived variables newest first, with no `unbindall`.
- **Buttons:** `+`/`-` commands are a typed `ButtonAction`, and `ButtonState` is a port of `kbutton_t`:
  two key slots, the held, pressed and released flags, "Three keys down for a button!", and the
  `atoi`-zero quirk.
- **Key events:** they follow `Key_Event`. Auto-repeat counts only for backspace and pause. A release
  also ends the shifted key's button. Unbound mouse and joystick buttons print the "hit F4" reminder.
- **`stuffcmds`:** it reads the launch arguments with WinQuake's `+`/`-` splitting.
- **Wire strings:** they are 8-bit, mapping each byte to the Unicode scalar with the same number. They
  end at 0 or 255 and are cut at 2047 bytes.

A new C capture, the **console trace**, replays `Engine/Tests/QuakeHostTests/Fixtures/console-steps.txt`
(17 frames of text, key events and a launch command line) through the real WinQuake console, key and
button code. It records every `Con_Printf`, every non-idle button and four variables.
`Reference/patches/console-trace.patch` adds the one-line hook. The Swift host reproduces
`console.txt` byte for byte.

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T1.1 | Pass | `HostClockTests.matchesCTrace`: all seven rows of the C `Host_FilterTime` trace (`host-time.tsv`) match accept, `realtime` and `host_frametime` exactly |
| T1.2 | Pass | `CommandInterpreterTests.matchesCTrace` (alias, quoted semicolon, `wait`; `commands.txt`) and `ConsoleTraceTests.matchesCTrace` (`console.txt`, the full console trace) both equal the C captures |
| T1.3 | Pass | `CommandTextTests.tokenizer`: 8 cases covering quotes, `//`, single-character words, an unterminated quote, an empty quoted word, and bytes above 127 inside and outside quotes; the 80-word cap; the trace's 90-word line keeps 79 arguments, as in C |
| T1.4 | Pass | `NetworkMessageTests`: round trip of every field type, a failed read leaves the cursor, coordinate and angle wraparound, nonfinite values rejected, 8-bit text round trip, byte 255 ends a string, 2047-byte cut |
| T1.5 | Pass | `GameHostTests.focusLossAndSleep` and `replayAtTwoDisplayRates`: losing focus releases held keys through their bindings, drops queued input, and a late key-up finds nothing to release |
| T1.6 | Pass | `GameHostTests.stageOrder`: local, remote and disconnected stage orders match `_Host_Frame`, and the stage handler sees them in order |
| T1.7 | Pass | `CommandInterpreterTests.configurationRoundTrip` and `GameProfileTests.configurationRoundTrip`: the saved file reloads to the same bindings and archived variables, and `host_framerate` is not archived |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A1.1 | Clean | Variables are `ConsoleVariable` values (`.hostFrameRate`, `.sensitivity`, …) read through `number(_:)` with `Q_atof`. Actions are the `ButtonAction` enum, held state is `ButtonState.Phases` (an `OptionSet`), and keys are `Key`. No button or key is identified by a string after parsing |
| A1.2 | Clean | `CommandBuffer.capacity` is 8192 and text is refused when `count + length >= capacity` (`Cbuf_AddText`). `MAX_ARGS` is 80 (`CommandTokenizer.maximumWordCount`) and `MAX_ALIAS_NAME` is 32 (names of 31 bytes or fewer). The one deliberate difference: when inserted text fits alone but the pending text then overflows, WinQuake stops with a fatal `SZ_GetSpace` error. Here the insert is dropped with `Cbuf_AddText: overflow` (`CommandInterpreterTests.insertOverflow`) |
| A1.3 | Clean | No `static var`, global `var`, class or actor in QuakeFoundation, QuakeCommands or QuakeHost. All state is in value types owned by `GameHost`; key tables are `static let` |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors, 88 package tests and the app tests pass, 0 skipped |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | No `try!`, `fatalError`, `@unchecked Sendable`, `nonisolated(unsafe)` or force unwrap in `Engine/Sources` (QuakeVM aside, untracked) or `App` |
| S4 | Clean | Empty key slots are `nil`, not 0. Key numbers, button flags and the console key (-1) are named. Wrapping arithmetic appears only in the wire codec, which documents the C casts |
| S5 | Clean | Call sites read as sentences: `QuakeNumber.value(of:)`, `buttons[.forward].press(byKey:)`, `Key(name:)`, `launchCommands(fromArguments:)`, `registerCommand(_:)` |
| S6 | Clean | Largest Phase 1 file is 171 lines (`GameHost.swift`); no Phase 1 function is over 40 lines. Four QuakeAssets initializers and validators are longer; they are Phase 2 code and go to its audit |
| S7 | Clean | Wire reads throw `NetworkMessageError` and leave the cursor in place; `BinaryReader` errors carry file, section and offset (Phase 0 tests still pass) |
| S8 | Clean | Every changed suite covers success, bad input (invalid keys, usage errors, overflow, truncated strings) and boundaries (80 words, 31/32-byte alias names, 2047-byte strings, a third key on a button). Deferred-test ledger: no entries |
| S9 | Clean | New sources, the patch and the fixtures carry SPDX lines (`console.txt` is captured output and holds none). No retail bytes are committed; `Scripts/parity.sh` reproduces all 9 pinned fixtures |

## Notes

- **Deliberate differences from WinQuake, all tested:**
  - Losing focus releases held keys. `Key_ClearStates` forgot them, which left buttons stuck.
  - The command loop stops after 4096 alias and script expansions in one frame. WinQuake hangs on
    `alias loop loop`.
  - `config.cfg` is saved to a per-game folder in Application Support, not to the game directory.
- **Faithful quirks the tests now pin:**
  - Unbinding a default key does not survive a restart, because `default.cfg` binds it again.
  - `bgmvolume '7` sets 0, because `'` is a word of its own.
  - `+jump abc` is ignored: `atoi` reads 0, which matches an empty slot.
- **Deferred to later phases:**
  - The `cmd` command (forward to server), `impulse` and the clearing of button flags by `CL_KeyState`
    arrive with the client (Phase 4).
  - The escape key's menu toggle and console-mode key routing arrive in Phase 8.
- The InlineArray conversion from the start of this phase (BSP leaves, faces, textures, submodels,
  palette) is covered by the BSP and palette tests, with the retail asset tests run with data present.
