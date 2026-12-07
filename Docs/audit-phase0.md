<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 0 audit: project foundation

Run on 7 December 2026 on Apple Silicon (arm64), macOS 27.2, Xcode 27.2, Swift 6.4.3,
swift-format 6.4.3, XcodeGen 2.49.0. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked).

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T0.1 | Pass | `Scripts/verify.sh` builds the engine package (debug and release) and the app (Debug and Release) for arm64 with warnings as errors |
| T0.2 | Pass | `RetailDataTests`: retail data found and both pack digests match; a wrong-content `pak0.pak`/`PAK1.PAK` is rejected; missing and unknown packs rejected; `SWIFTQUAKE_DATA` overrides the search and a bad value finds nothing; upward search finds `Game Files/id1` |
| T0.3 | Pass | The staged tree exported with `git checkout-index` into a fresh folder ran `Scripts/verify.sh` to exit 0, with 0 skipped tests |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A0.1 | Clean | All 10 package targets use `strictSwiftSettings` (four upcoming features, warnings as errors) with `swiftLanguageModes: [.v6]`. `xcodebuild -showBuildSettings` for `SwiftQuake` and `SwiftQuakeTests`: `SWIFT_VERSION = 6.0`, `SWIFT_STRICT_CONCURRENCY = complete`, `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`, the four `SWIFT_UPCOMING_FEATURE_*` = YES, `ARCHS = arm64`, `MACOSX_DEPLOYMENT_TARGET = 26.0` |
| A0.2 | Clean | All five package test targets and `SwiftQuakeTests` are in the `SwiftQuake` scheme's test action, and `swift test` runs every package target. No `.disabled` or `withKnownIssue` anywhere; 0 skipped tests with data present |
| A0.3 | Clean | `Reference/build.py` compiles only sources exported by `git archive` of `Quake/` at `bf4ac42` (`WinQuake/`), plus `capture.c` and `asset_probe.c` from `Reference/`. `otool -L` shows only `libSystem`. `Scripts/parity.sh` reproduces all 8 pinned fixtures byte for byte |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh` log: Debug and Release, arm64 only, no compiler warnings (the only "warning" lines are Xcode's internal `IDELaunchSession` assertions during test launch) |
| S2 | Clean | `swift format lint --strict --recursive Engine App AppTests` reports nothing. `.swift-format`: 4-space indent, 120 columns, force-unwrap, force-try and IUO rules on |
| S3 | Clean | No `try!`, `fatalError`, `@unchecked Sendable` or force unwrap in `Engine/Sources` or `App` (search plus the lint rules above) |
| S4 | Clean | Review of the new Phase 0 code (`App/`, `RetailData`, scripts): no sentinels, magic numbers or globals; status is an enum with payloads |
| S5 | Clean | Review: `GameDataLibrary.choose(_:)`, `RetailData.locateDirectory(environment:searchingUpwardFrom:)`, `hasExpectedDigest(_:in:)` read as sentences |
| S6 | Clean | Largest Swift file 263 lines (`BSPMap.swift`); no function over 40 lines |
| S7 | Clean | Malformed-input tests: BSP corrupt lumps (6 cases), pack entry past the end, sound loop past the data, empty BSP; errors carry file, section and offset |
| S8 | Clean | Each new suite covers the success path, bad input and boundaries (empty variable, wrong digest, missing file). Deferred-test ledger: no entries |
| S9 | Clean | Every tracked `.swift`, `.py`, `.sh`, `.c`, `.h`, `.yml` and `.patch` source file carries `SPDX-License-Identifier: GPL-2.0-or-later` (JSON `.swift-format` cannot hold comments). Tracked binaries are only the synthetic fixtures: `room.bsp`, `room.idx`/`.pal`, `ramp.idx`/`.pal`. No retail bytes |

## Notes

- `GameFileSystem` accepts a folder with loose files and no packs (as *WinQuake* does), so the app's
  `GameDataLibrary` itself requires `pak0.pak` before reporting data as usable.
- Five pinned outputs (`room`/`ramp` images and palettes, `room.traces.tsv`) stay in `Reference/Fixtures`
  until their consuming test targets exist (Phases 5 and 6).
- `Engine/Sources/QuakeVM/` (early Phase 3 work, not in any target) is left out of the Phase 0 commit.
