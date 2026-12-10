<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Scale spike (Phase 11, chunk 11.10)

This was measurement only: no engine code changed. The spike asked how far Swift, with no unsafe code, is from
playing The Immortal Lock, and it sets the budgets that become test rows in Phases 12, 15 and 18 (design risk R6).

All figures come from the audit machine: Mac16,7 (Apple M4 Pro, 10 performance and 4 efficiency cores, 48 GB),
macOS 27.2.1, Swift 6.4.3, release builds, measured on 2026-12-10.

## What was measured

The spike harness was a throwaway Swift package outside the repository, built on the engine's `QuakeFoundation`
and `QuakeAssets`. For each map it:

- read the file;
- decoded every lump of the BSP2 or BSP29 layout into Swift arrays with the engine's `BinaryReader`;
- built the player clip hull of model 0;
- timed one million `SV_RecursiveHullCheck` traces, using the engine's `HullTrace` algorithm copied line for line.
  Each trace was a random 256-unit segment starting from open space.

For comparison, it also timed the engine's own `BSPMap` decoder on the retail maps.

VM copies were counted with an allocation-counting dylib inserted into `quaketool`. It records every heap
allocation of 64 KiB or more. A `spawn` run and an `encounter` run (spawn, then 120 ticks of play) were compared,
so the allocations that come only from ticking are visible.

vkQuake 1.37 (`Reference/build/vkquake/vkquake-reference`) loaded and spawned `immortal` with `-dedicated 1`. This
was timed with `/usr/bin/time -l`.

## Results

| Map | Size | Read | Lump decode | Hull build | Clip nodes | Faces | Player-hull traces per second |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `e1m1` | 1.3 MB | 0 ms | 4 ms | 0 ms | 5,408 | 5,516 | 5.6 million |
| `e4m7` | 1.4 MB | 0 ms | 4 ms | 0 ms | 7,640 | 6,722 | 4.5 million |
| `ad_sepulcher` | 40.3 MB | 3 ms | 155 ms | 1 ms | 175,760 | 197,573 | 2.8 million |
| `ad_tears` | 80.7 MB | 8 ms | 229 ms | 3 ms | 411,627 | 194,802 | 6.4 million |
| `immortal` | 480.0 MB | 43 ms | 1,497 ms | 18 ms | 2,188,772 | 1,741,275 | 12.1 million |

- **Engine decoder against the spike:** on `e1m1` and `e4m7`, `BSPMap` takes 7 and 8 ms, against the spike's 4 ms.
  At that ratio of about 1.8, the current decoder's approach would take about 2.7 s for `immortal`.
- **vkQuake:** it loads and spawns `immortal` in 0.35 s wall time, with a peak resident size of 1.53 GB. Its spawn
  trace lists 15,355 spawned entities. It maps the file and does not copy its lumps.
- **VM copies:** each server tick copies the whole entity store once. The encounter made 122 allocations of 128,732
  bytes in 120 ticks, the size of `e1m1`'s entity words, and spawn alone made none. The Immortal Lock's Quoth progs
  use 309 words per entity, so at 16,018 entities that copy is 19.8 MB a tick, or 1.4 GB a second at 72 ticks a
  second.
- **Hull traces:** the per-trace cost depends on the shape of the tree more than its size, and the 2.2 million clip
  nodes of `immortal` trace as fast as `e1m1`. Tracing is not where the scale problem lies.

## Budgets

These budgets are test rows in the phase cards (A11.4). A miss of more than 2× after Phase 15 goes to the owner as a
rule-change question (risk R6). It is never worked around with unsafe code.

| Phase | Test | Budget | Basis |
| --- | --- | --- | --- |
| 12 | T12.2 | `immortal.bsp` read and decoded into engine types in at most **2.0 s** | Spike 1.54 s; the current decoder style would take about 2.7 s |
| 15 | T15.3 | 95th-percentile server tick on `immortal` at most **7 ms** | Half of a 72 Hz frame (13.9 ms), leaving the rest for client and render |
| 15 | T15.3 | Player-hull traces on `immortal` at least **10 million a second** (the spike's method) | Spike 12.1 million; packing must not make tracing slower |
| 15 | T15.3 | **No** entity-store copy in a steady-state tick (allocation count) | Today one copy a tick, which would be 19.8 MB on `immortal` |
| 15 | T15.5 | Peak resident size during the `immortal` spawn at most **3.0 GB** | 2× vkQuake's 1.53 GB |
| 18 | T18.1 | `immortal` from `map immortal` to the first drawn frame in at most **3.0 s** | The Phase 12 decode budget plus 1 s for the client and GPU upload |
| 18 | T18.2 | A recorded `immortal` demo in `timedemo` at **60 fps or more** at 2560×1440 | The display rate the owner plays at |
| 18 | T18.3 | Peak resident size while playing `immortal` at most **4.0 GB** | The spawn budget plus 1 GB for client and render resources |
