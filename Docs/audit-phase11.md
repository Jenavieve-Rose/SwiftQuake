<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 11 audit: Foundation and vkQuake oracle

Run on 10 December 2026 on a MacBook Pro (Mac16,7: Apple M4 Pro, 14-core CPU, 20-core GPU, 48 GB), macOS
27.2.1, Xcode 27.2, Swift 6.4.3 (package tools version 6.4), swift-format 6.4.3. Reference harness tools: Meson
1.12.1, Ninja 1.13.2, Homebrew SDL3 3.4.22 and MoltenVK 1.4.2. Retail data: `Game Files/id1`, `hipnotic` and
`rogue`, hash-checked as in 1.x. Mods: `Game Files/dopa`, `immortal`, `ad` and `copper`, hash-checked by
`ModData`. Every retail and mod test ran; none was skipped.

## Method

Phase 11 builds the second oracle and the profile mechanism. No extended behaviour exists yet, so the phase's
proof is in three parts:

1. **vkQuake is a usable oracle.** `Reference/vkquake/build.py` builds vkQuake 1.37.0 from a pinned,
   hash-checked tarball. The build adds an injected clock, the WinQuake harness's seeded generator, one task
   worker and one server tick per host frame. `verify_spawn.py` shows that two dedicated spawns are identical and
   that dedicated mode creates no Vulkan instance.
2. **Every difference between the engines is known.** `calibrate.py` runs all 38 id1 spawns, the e1m1 encounter
   and 36 campaign checkpoints in both engines. Pristine vkQuake differs from WinQuake in 20 places.
   `Docs/divergence-ledger.md` lists each one with both C locations, and `Reference/vkquake/ledger/` holds one
   revert patch for each. With the reverts applied, all 75 captures equal WinQuake's byte for byte.
3. **Classic did not move.** `EngineProfile`, `EngineLimits` and `Divergence` now feed every hard cap and the two
   behaviours that already have both sides in Swift (L01 and L19). `parity.sh`, the wire golden and the benchmark
   show that nothing a classic player sees changed.

The ledger was found by bisection on the first differing line. Each candidate was checked by applying its revert
and re-running the capture. The order was:

- always-run;
- the double-precision plane distance (the e1m1 ramp, tick 63);
- autoaim;
- the per-frame random draw, which turned out to be in both engines, so the harness keeps it;
- the FTE handshake, which delays the sign-on by a frame, so the harness turns it off;
- the scripted particle system's random draws;
- auto-pitch;
- 16-bit loopback angles;
- `MSG_WriteAngle` rounding;
- last, the entity free list, which three campaign levels exposed.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 11.1 | Done | Branch `v2`, the 2.0 design document and its snapshot, and the 2.0 gate rules in the local instructions (earlier in the phase) |
| 11.2 | Done | `Reference/classic.manifest` (57 files). The `Scripts/verify.sh` step fails on a changed byte (T11.1) |
| 11.3 | Done | `QuakeHostTests/Fixtures/wire-golden.tsv` from `Scripts/wire-golden.sh`, checked by `WireGoldenTests` |
| 11.4 | Done | `Reference/vkquake/build.py`: the tarball is checked against its SHA-256 every run; Meson builds `vkquake-reference` and `vkquake-calibrated` with `-ffp-contract=off` and SIMD off; a build is redone only when an input's hash changes |
| 11.5 | Done | `patches/determinism.patch` and `capture-hooks.patch`, and `capture_vk.c` with the `spawn`, `encounter` and `campaign` modes. The rulings are recorded as D-23: the per-frame `COM_Rand` is kept, there is one FIFO worker, and the protocol is 15 with no FTE extensions |
| 11.6 | Done | `calibrate.py`: "Every capture matches WinQuake." for 38 spawns, the encounter and 36 campaign levels, with `ledger/L01`–`L20` applied. `Docs/divergence-ledger.md` lists the 20 entries and the harness settings H1–H6 |
| 11.7 | Done | `EngineProfile`, `EngineLimits` (18 limits, each with an `Overflow` kind) and `Divergence` (20 cases, each with a value per profile and both C sources) in `QuakeFoundation`. Every cap site reads `EngineProfile.classic.limits`: edicts, models, sounds, call depth, local stack, datagram, reliable message, sign-on (newly checked, with `SZ_GetSpace`'s host error), client entities, static and visible entities, particles, dynamic lights, beams, sound channels, and edges, surfaces and spans. `Divergence.affectsModsRunning` carries the owner's ruling (D-28): extended takes vkQuake's side only for the 12 entries mods need, so no vkQuake-only code exists yet for the 8 kept entries |
| 11.8 | Done | `quaketool profile --map <name> [--game] [--protocol]` prints the profile, the protocol and the reasons (`ProfileSelection`). `Reference/vkquake/verify_spawn.py` checks T11.2 and T11.5. `Scripts/parity2.sh` runs `calibrate.py` and then `verify_spawn.py` |
| 11.9 | Done | The `.modData` tag and `ModData`, which pins 3 files of `ad`, 6 of `immortal`, 3 of `copper` and 1 of `dopa`. `ModData.skipReason` names the mod and the missing or changed file |
| 11.10 | Done | `Docs/scale-spike.md`. The Immortal Lock's lumps decode in 1.50 s with the engine's reader. Player-hull traces run at 12.1 million a second on `immortal`. Each server tick copies the entity store once, which would be 19.8 MB a tick at Immortal Lock scale. vkQuake loads and spawns `immortal` in 0.35 s with a peak resident size of 1.53 GB. The budgets are in the Phase 12, 15 and 18 cards |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T11.1 | Pass | Checked earlier in the phase: the manifest step passes at the branch point and fails when one fixture byte changes |
| T11.2 | Pass | `verify_spawn.py`: two dedicated `spawn e1m1` runs of `vkquake-extended`, the extended oracle after the owner's ruling, are identical (869,980 bytes). With `vulkan_probe.dylib` inserted, the dedicated spawn creates 0 Vulkan instances. The windowed control run of the same binary creates 1, so the probe works |
| T11.3 | Pass | `calibrate.py` with the ledger applied: 75 of 75 captures match WinQuake, and nothing is left unexplained. During the bisection each entry was confirmed by applying its revert and re-running the capture that showed it (see Method) |
| T11.4 | Pass | `parity.sh` exits 0 with the refactor in place. `WireGoldenTests` passes against the pinned `wire-golden.tsv` (see `verify.sh`). Benchmark: the 1.x baseline (`Docs/release/timedemo-m4pro.tsv`) was taken on 8 December. A same-day comparison on 10 December showed the machine itself running 4–8% slower in software, so the release builds of HEAD and of the working tree were run interleaved, demo by demo, with 3 repeats each. The mean frame time over all 18 configurations is +0.12%, and the worst configuration is +2.4% (demo1, software, 640×480), within 3% |
| T11.5 | Pass | `parity2.sh` spawn step: every id1 map's full spawn trace from `quaketool spawn --fields` equals `vkquake-calibrated`'s, 38 of 38 |
| T11.6 | Pass | With `SWIFTQUAKE_DATA` pointing at an `id1` with no mods beside it, the four mod tests in `ProfileSelectionTests` are reported as skipped. Each skip line gives its reason, for example "needs ad beside id1: ad/pak0.pak is missing", and the run counts them. With the mods present, all four run and pass |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A11.1 | Clean | `Reference/vkquake/README.md` records the commit `749b4fd…`, the tarball URL and its SHA-256, and the versions of macOS, Xcode and clang, Meson, Ninja, SDL3, MoltenVK and Python |
| A11.2 | Clean | `git check-ignore` confirms `Reference/build/` (the tarball, both work trees and both binaries) is ignored. `Reference/vkquake/` holds only this project's own files: build scripts, the capture C file and header, the probe, and patches against vkQuake. No vkQuake file is copied in whole |
| A11.3 | Clean | The owner approved the ledger on 10 December 2026 with a dogmatic rule (D-28): make no change unless it affects a mod running, and ask about every such change. Extended takes vkQuake's side for the 12 entries the owner ruled mods need (L02–L06, L09–L11, L13, L14, L16, L20) and keeps WinQuake's for the other 8. `vkquake-extended` reverts those 8 and is the extended oracle; `DivergenceTests` checks that `build.py`'s list and `Divergence.affectsModsRunning` agree. Before ruling, the owner asked for L13 to be tested alone: with the other 19 reverts applied, the 38 spawns and 36 campaign levels still match WinQuake, and only the e1m1 encounter differs, by at most 0.0014 units in position, with health, ammo, items and map identical. Every entry names both C locations: `DivergenceTests` checks that the ledger document, the `Divergence` cases and the revert patches agree, and that every case names a `WinQuake/` and a `vkQuake/Quake/` source. The classic side of every entry is pinned by the parity suites. For the 8 kept entries the classic tests pin both profiles. For the 12 others, the extended side is pinned by the `Divergence` value until the phase that builds the feature adds its test (D-24) |
| A11.4 | Clean | T12.2, T15.3, T15.5, T18.1, T18.2 and T18.3 now state their budgets (decision D-27) |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh` exits 0: the engine package builds in Debug and Release and the app in Debug and Release, in Swift 6 mode with warnings as errors, so there are no warnings. 331 package tests in 11 test runs pass, and so do the app and package tests through the SwiftQuake scheme. No test is skipped: the summary's "Skipped package tests: 2" counts the start and pass lines of the test named "A skipped mod test says which mod and why" |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | The new code has no force unwrap, `try!`, `fatalError`, `precondition`, unsafe pointer or `@unchecked Sendable`. `ProfileSelection` turns a progs that fails to load into a reason, and does not trap |
| S4 | Clean | Enums: `EngineProfile`, `Divergence` (with `Value`), `EngineLimits.Overflow`, `ProfileSelection.Reason`, `ModData.Mod`. No profile check is scattered through the code: the two behaviours with both sides switch on `profile.value(of:)` |
| S5 | Clean | Names read as intent: `EngineProfile.classic.limits.entities.capacity`, `profile.follows(.angleRounding)`, `QuakeRandomGenerator.unitInterval(_:in:)`, `ProfileSelection.select(level:mapData:programData:resources:)`. C names appear only in comments and source strings |
| S6 | Clean | No new or changed Swift file is over 300 lines. The largest is `ToolCommand.swift` (264), whose `run` switch was already long and gained one case. Every new function is under 40 lines |
| S7 | Clean | `ProfileSelection` reads the map's version through a 4-byte prefix and decodes through `BSPMap`'s checked reader. A pack slice's indices are never assumed to start at 0: the test copies before editing, after a trap showed the hazard |
| S8 | Clean | Every chunk has tests: `DivergenceTests` (6), `EngineLimitsTests` (3), `ProfileSelectionTests` (8, 4 of them for mods), `ModDataTests` (2), `WireGoldenTests` and `ClassicManifestTests`. Deferred-test ledger unchanged |
| S9 | Clean | Every new source, test, script, patch and document starts with an SPDX line. No game or mod bytes are committed: `ModData` holds only SHA-256 strings |
| S10 | Clean | `Reference/classic.manifest` is unchanged (the `verify.sh` step and `ClassicManifestTests` pass). The wire golden is unchanged (`WireGoldenTests` pass against the pinned `wire-golden.tsv`). `Scripts/parity.sh` exits 0. The benchmark is within 3% of 1.x (T11.4: mean +0.12%, worst configuration +2.4%) |

## Notes

* **The mission packs' pinned `pak0.pak` files are the 2021 re-release's.** Their progs declare the
  `checkextension` builtin (#99) and call it only behind `cvar("pr_checkextension")`, so
  `ProfileSelection` does not treat it as a reason. Both packs select classic, which is the design's promise.
* **Copper selects extended** because it calls `clientstat` (#232). **Arcane Dimensions** selects extended
  because its maps are BSP2 and it calls 53 extension builtins. **Dimension of the Past** and **The Immortal
  Lock** select extended because WinQuake's loader refuses their progs: an unknown type 14 for dopa, and a
  statement reading past the globals for Quoth.
* **The sign-on limit is newly enforced.** WinQuake's 8,192-byte sign-on buffer was not checked in 1.x. It is
  now checked once all baselines are written, with WinQuake's host error. No retail level comes close:
  `parity.sh` and the campaign are unchanged.
