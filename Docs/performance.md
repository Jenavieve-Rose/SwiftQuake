<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# The parallel software renderer

The software renderer draws on every performance core, and its pictures are byte for byte the same as the
single-threaded renderer's. The work was first done in SwiftHeXen2, whose renderer is a fork of this one, and
was then ported back here.

Measured on 11 December 2026 on a MacBook Pro 16-inch, 2024 (`Mac16,7`, Apple M4 Pro: 10 performance and
4 efficiency cores, 48 GB) running macOS 27.2.1, with `quaketool` built in SwiftPM's release configuration. The
Mac was not idle (load average 3 to 5).

## What changed

1. **The scan state is a value.** `edges`, `surfaces`, `spans` and the per-row edge lists moved from the
   renderer class into `ScanState`, a struct the edge scanner owns for a frame (`ScanState.swift`,
   `ScanState+Spans.swift`). A class's stored properties are checked for exclusive access at run time on every
   read and write; inside one mutating call on a struct the compiler checks them instead. In SwiftHeXen2 these
   checks were about 16% of a software frame.
2. **Brushes are shared.** `PreparedBrush` is a class, so emitting a face no longer copies the level's
   `BSPMap`, whose many arrays were each retained and released (about 3% of a frame).
3. **Inner loops on buffer pointers.** The span, sky, palette and band loops check bounds and exclusivity once
   per span, not once per pixel.
4. **Row bands.** A frame's rows are cut into three bands per performance core, each at least 16 rows
   (`ScreenBand.swift`), and drawn with `DispatchQueue.concurrentPerform`. Each band writes only its own rows,
   so the order the bands run in cannot change a pixel.
   - Opaque, sky and turbulent surfaces (`SurfaceFill.swift`): the span lists are made on one thread, then
     every band draws its rows of every surface.
   - Lit surfaces that miss the cache are built on every core at once, then stored in the order WinQuake builds
     them (`SurfaceBuild`, `ProcessorCores.map`).
   - Models, sprites and particles are recorded (`BandDrawRecorder.swift`). Each triangle row and point, each
     sprite span and each particle row is filed under its band, and each band replays its own in the order they
     were made, so every pixel sees the same writes in the same order. They are drawn before the stage that
     follows (after the entities, after the weapon, after the particles), so `quaketool render`'s stage images
     are unchanged too.
   - The palette upload and the underwater warp.
5. **A larger span pool.** WinQuake's `MAXSPANS` is 3,000. A large screen fills it many times a frame, and
   each time the surfaces are drawn and the pool starts again, which stops and restarts the bands. Opaque spans
   never overlap and each row is drawn once, so emptying the pool earlier or later changes no pixel. At 65,536 a
   frame is drawn in one pass. This is a departure from WinQuake's limit, approved by the owner on
   11 December 2026; it changes no picture and nothing a mod can see.

## How it was checked

`quaketool render --size <W>x<H>` (new) writes every stage of the 3D view (world, models, weapon, particles,
screen and the depth buffer) at chosen frames. The three retail demos were rendered as timedemos at frames 20
to 900 in steps of 20, at 320 × 200, 640 × 480, 1280 × 1024 and 2040 × 1530, by `main` before the work and by
the parallel renderer: 4,320 files, all identical. The check was run after each step of the port (the scan
state, bands, lightmaps and warp first; then the band recorder; then after formatting).

## Results

`quaketool benchmark --demo demo1,demo2,demo3 --repeats 2 --sizes 320x200,640x480,1280x1024,1920x1080,2040x1530`,
software renderer only, before (`main` at `eaab9c4`) and after. Frame times in ms; fps is frames over the summed
wall time. 2040 is the widest software screen.

| Demo | Size | Before fps | Before p50 / p99 | After fps | After p50 / p99 |
| --- | --- | ---: | --- | ---: | --- |
| demo1 | 320×200 | 1315.5 | 0.699 / 1.225 | 1543.5 | 0.598 / 1.040 |
| demo1 | 640×480 | 556.7 | 1.605 / 3.031 | 926.4 | 1.021 / 1.961 |
| demo1 | 1280×1024 | 203.2 | 4.764 / 7.477 | 529.5 | 1.692 / 2.985 |
| demo1 | 1920×1080 | 147.2 | 6.487 / 11.265 | 440.6 | 2.323 / 3.520 |
| demo1 | 2040×1530 | 102.0 | 9.373 / 15.747 | 341.1 | 2.926 / 4.705 |
| demo2 | 320×200 | 1318.6 | 0.697 / 1.295 | 1593.9 | 0.579 / 1.015 |
| demo2 | 640×480 | 533.2 | 1.613 / 3.410 | 934.8 | 1.002 / 1.714 |
| demo2 | 1280×1024 | 188.9 | 4.804 / 9.364 | 520.7 | 1.683 / 3.206 |
| demo2 | 1920×1080 | 137.0 | 6.525 / 13.362 | 433.3 | 2.290 / 3.774 |
| demo2 | 2040×1530 | 94.6 | 9.385 / 19.796 | 335.7 | 2.867 / 4.956 |
| demo3 | 320×200 | 1209.7 | 0.810 / 1.304 | 1414.4 | 0.685 / 1.127 |
| demo3 | 640×480 | 499.5 | 2.068 / 3.182 | 861.6 | 1.129 / 2.155 |
| demo3 | 1280×1024 | 189.5 | 5.195 / 7.956 | 492.0 | 2.110 / 3.244 |
| demo3 | 1920×1080 | 137.8 | 6.974 / 11.157 | 418.4 | 2.495 / 3.863 |
| demo3 | 2040×1530 | 96.3 | 9.984 / 15.899 | 333.8 | 3.041 / 5.201 |

Every size's p99 is now under 5.3 ms, so the software renderer holds 120 fps on its slowest 1% of frames at
every resolution, up to 3.4 times the frame rate it had at 2040 × 1530.

### On the `v2` branch

The figures above were measured on `main`. On `v2` the work sits on top of Phase 12, and the same demos were run
five times each, alternating with the Phase 12 build (median frame time in ms):

| Demo | Size | Phase 12 | With this work |
| --- | --- | ---: | ---: |
| demo1 | 320×200 | 0.740 | 0.607 |
| demo1 | 640×480 | 1.700 | 1.006 |
| demo1 | 1280×1024 | 4.896 | 1.714 |
| demo2 | 320×200 | 0.721 | 0.568 |
| demo2 | 640×480 | 1.710 | 0.973 |
| demo2 | 1280×1024 | 4.903 | 1.654 |
| demo3 | 320×200 | 0.818 | 0.691 |
| demo3 | 640×480 | 2.137 | 1.129 |
| demo3 | 1280×1024 | 5.346 | 2.117 |

## What is still on one thread

The edge scan itself (`scanRow`, `generateSpans`), model setup before the triangles are recorded, building the
span lists and band starts, and the demo and client. The edge scan is the next candidate if more is wanted.

## Watching it in the app

`timedemo demo1` in the console plays a demo as fast as the Mac can draw it, with the display's frame sync off,
and prints frames, seconds and fps when it ends (WinQuake's `CL_TimeDemo_f`); `playdemo` and `stopdemo` work
as in WinQuake. `scr_showfps 1` (saved in the config) draws the frame rate in the top right corner at any time.
It is a Mac addition from later engines, not a WinQuake cvar, approved by the owner on 11 December 2026; it is
off by default, so the retail screen is unchanged.

# The Metal renderer

Reworked on 11 December 2026, on the same Mac. The picture is unchanged: every frame of the three demos was
hashed before and after at six settings (classic, 4:3 and filled 1080p, 600 render rows, and both alternative
HUDs), about 18,300 frames, all identical.

## What changed

1. **The world shader.** The four lightmap samples around a pixel are read together, so each light style is
   looked up once instead of four times; faces and textures are read in place instead of copied; and textures
   whose sides are powers of two wrap with a mask instead of three divisions. This is most of the gain at 4K.
2. **One screen pass.** The compose and present passes are one (`composePresentFragment`), and the depth and
   object-ID targets stay in the GPU's tile memory. `MetalRenderer.keepsTargets` brings the separate passes and
   stored targets back for `readTargets`, which the tests use.
3. **The 2D layer.** Tiles are copied a row at a time at scale 1, and comparing the two drawings of the layer
   has no branches, so the compiler vectorises it. It was about half the renderer's CPU time.
4. **Brush faces and the sky.** Choosing a face's mip level and composing the sky tile allocate no arrays.

## Results

`quaketool benchmark --demo demo1,demo2,demo3 --repeats 2`, before (`main` at `c5d0a4c`) and after, each run
twice in turn; the slower of the two runs is shown. The benchmark waits for the GPU after every frame. Frame
times in ms.

| Demo | Target | Before fps | Before p50 / p99 | After fps | After p50 / p99 |
| --- | --- | ---: | --- | ---: | --- |
| demo1 | 1920×1080 classic | 2081.5 | 0.440 / 0.705 | 2638.8 | 0.342 / 0.481 |
| demo1 | 1920×1080 native | 1628.9 | 0.579 / 0.810 | 2184.6 | 0.420 / 0.574 |
| demo1 | 3024×1964 native | 936.3 | 1.032 / 1.483 | 1406.9 | 0.666 / 0.984 |
| demo2 | 1920×1080 classic | 2251.6 | 0.399 / 0.666 | 2887.4 | 0.316 / 0.463 |
| demo2 | 1920×1080 native | 1725.1 | 0.535 / 0.842 | 2355.1 | 0.391 / 0.505 |
| demo2 | 3024×1964 native | 971.9 | 0.981 / 1.315 | 1484.0 | 0.629 / 0.860 |
| demo3 | 1920×1080 classic | 2083.5 | 0.447 / 0.701 | 2647.6 | 0.344 / 0.569 |
| demo3 | 1920×1080 native | 1480.6 | 0.634 / 1.291 | 2179.2 | 0.431 / 0.574 |
| demo3 | 3024×1964 native | 830.9 | 1.153 / 1.814 | 1275.0 | 0.704 / 2.015 |

demo3's 2.015 ms p99 at 3024 × 1964 is from a run that shared the Mac with other work; the other run's was 1.069 ms.
