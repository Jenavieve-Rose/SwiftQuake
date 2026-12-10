<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# vkQuake reference harness

This harness is the oracle for SwiftQuake 2.0's extended profile. It is Novum's vkQuake 1.37.0, built with the same
injected clock, seeded random generator and capture formats as the WinQuake harness in `Reference/`. Classic
behaviour stays checked against WinQuake (`Scripts/parity.sh`). This harness checks the extended profile, through
`Scripts/parity2.sh`.

## Pinned source

| | |
| --- | --- |
| Project | vkQuake, https://github.com/Novum/vkQuake |
| Tag | 1.37.0 |
| Commit | `749b4fd43fe8b8554b34163dc9469c4a08a4def1` |
| Tarball | `https://github.com/Novum/vkQuake/archive/749b4fd43fe8b8554b34163dc9469c4a08a4def1.tar.gz` |
| Tarball SHA-256 | `ae937ca7e9b49483ab3a3586346a91db408effe48a6c5f49f9df16af7549576c` |

`build.py` downloads the tarball once into `Reference/build/vkquake/` and checks its hash every time. It never builds
from a working tree. No vkQuake source or binary is committed: `Reference/build/` is ignored, and this folder holds
only the harness's own files and patches (design doc 2.0, A11.2).

## Tools

These are the versions the Phase 11 builds and calibration were made with. `build.py` records its inputs' hashes,
not the tool versions, so record any change of these tools here.

| Tool | Version |
| --- | --- |
| macOS | 27.2.1 on Apple M4 Pro (Mac16,7) |
| Xcode | 27.2 (27B52), Apple clang 21.0.0 |
| Meson | 1.12.1 |
| Ninja | 1.13.2 |
| SDL3 (Homebrew `sdl3`) | 3.4.22 |
| MoltenVK (Homebrew `molten-vk`) | 1.4.2 |
| Python | 3.9.6 |

Meson builds with `-Dbuildtype=release`, all music codecs off, SDL3 on and `-ffp-contract=off`. `reference_vk.h` is
force-included in every file.

## Files

| File | Purpose |
| --- | --- |
| `build.py` | Fetches and checks the tarball, applies `patches/`, adds `capture_vk.c`, and builds one of three variants into `Reference/build/vkquake/`: `vkquake-reference` (no reverts, for finding divergences), `vkquake-extended` (the reverts of the 8 entries the extended profile keeps from WinQuake, decision D-28: the extended profile's oracle) or `vkquake-calibrated` (every revert in `ledger/`). It rebuilds only when an input's hash changes. |
| `patches/determinism.patch` | The injected clock and the harness's seeded generator in place of `COM_Rand`, one server tick per host frame (`host_netinterval 0`), one task worker, and the scalar maths path. |
| `patches/capture-hooks.patch` | Calls into the capture modes at the points `Reference/capture.c` uses in WinQuake. |
| `capture_vk.c`, `reference_vk.h` | Replace `main_sdl.c`. The `spawn`, `encounter` and `campaign` capture modes write the same formats as WinQuake's harness. The harness runs protocol 15 with FTE extensions off and `sv_autosave 0`. |
| `ledger/Lxx-*.patch` | One patch for each entry of `Docs/divergence-ledger.md`. Each reverts one vkQuake behaviour to WinQuake's. |
| `calibrate.py` | Runs every id1 spawn, the e1m1 encounter and every id1 campaign checkpoint in WinQuake and in `vkquake-calibrated`, and requires them to be equal byte for byte (T11.3). `--raw` runs the pristine reference instead and lists the differences: this is how the ledger was found. |
| `verify_spawn.py` | Checks the oracle (T11.2): two dedicated `spawn e1m1` runs must be identical, and dedicated mode must create no Vulkan instance. Then it compares Swift classic's spawn of every id1 map with `vkquake-calibrated` (T11.5). |
| `vulkan_probe.c` | Built into a dylib and inserted with `DYLD_INSERT_LIBRARIES`. It records each call to `vkCreateInstance`, for T11.2's no-Vulkan check and its windowed positive control. |

## Running

```
Scripts/parity2.sh
```

This needs the retail packs (`SWIFTQUAKE_DATA` or `Game Files/id1`), and Homebrew `meson`, `ninja`, `sdl3` and
`molten-vk`. The first run downloads the tarball and builds both binaries, which takes a few minutes. Later runs
reuse them.
