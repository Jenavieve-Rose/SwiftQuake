<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 5 audit: Software renderer

Run on 8 December 2026 on Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.3 (package
tools version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked). Every retail test ran; none was skipped.

## Method

QuakeSoftwareRenderer was written against `r_main.c`, `r_bsp.c`, `r_edge.c`, `r_draw.c`, `r_surf.c`,
`r_light.c`, `r_sky.c`, `r_alias.c`, `r_aclip.c`, `r_sprite.c`, `r_part.c`, `d_scan.c`, `d_edge.c`,
`d_surf.c`, `d_polyse.c`, `d_sprite.c`, `d_part.c`, `d_sky.c`, `d_init.c`, `draw.c`, `sbar.c`,
`console.c` and `screen.c`. The exit gate was checked against the C engine itself:
`Reference/capture.c`'s software mode plays each retail demo in WinQuake and, at frames 32, 128 and
256, saves the 3D view after each raster stage (world, models, weapon, particles, screen), the depth
buffer, and the finished 320 × 200 screen with status bar and console. `quaketool render` writes the
same images from Swift, and `Reference/verify_software.py` compares them index for index.
`Scripts/parity.sh` now runs it after the fixture, spawn and replay checks.

The renderer follows C's arithmetic exactly: `Float` with `Double` where C promotes (a `1.0` or `0.5`
literal, `ceil`), saturating float-to-int conversions, wrapping integer arithmetic, dot products
summed left to right with no fused multiply-add, floor division for the polygon edge steppers, and
C's comparison direction at every depth test.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 5.1 | Done | `IndexedFramebuffer` (palette indices and 16-bit inverse depth); `PalettePresenter` expands the screen through the palette into a shared-storage `MTLBuffer` that a texture views in place, then draws it with nearest sampling into the `PresentationLayout` rectangle (largest centred 4:3 fit at any backing scale) |
| 5.2 | Done | `SoftwareRenderer+World` (front-to-back BSP walk with frustum clip flags), `+Edges` (`R_ClipEdge`, `R_EmitEdge`, cached edges), `+BrushEntities` and `+BrushClipping` (`R_RecursiveClipBPoly`), `+Scan` and `+SurfaceStack` (active-edge list, leading and trailing edges, span emission), `SpanDrawing` and `PerspectiveWalk` |
| 5.3 | Done | `SurfaceCache` (600 KB budget, least-recently-used eviction) and `SurfaceBuilder` (16/8/4/2-texel light blocks per mip), `+Lightmaps` (light styles, `r_ambient`), `+Lights` (`R_MarkLights`, dynamic light falloff), mip selection by scale, colormap shading |
| 5.4 | Done | Alias models: `aliasAcceptance` (`R_AliasCheckBBox`), transforms, lighting, `+AliasVertices`, `+AliasClipping` (`r_aclip.c`), `AliasRasterizer` (spans and recursive subdivision, depth `>=`, index 255 opaque). Sprites: all five orientations, beams, world-space clip, `SpriteRasterizer` (index 255 transparent, depth `<=`). The view weapon (`ziscale × 3`, light at least 24). Particles (shrunk axes, size by depth, `<=`) |
| 5.5 | Done | `SkyLayer` (two scrolling layers, `R_InitSky`), `TurbulentSpans` (`Turbulent8`, sine-rippled 64 × 64 texels), `warpScreen` (`D_WarpScreen` under water) |
| 5.6 | Done | `PictureLibrary` (every `gfx.wad` picture, `conchars`, `.lmp` screens, `conback` stamped with 1.09), `IndexedFramebuffer+Drawing` (characters, strings, opaque, masked and translated pictures, fills, tiles, fade), `StatusBar` (+`Scores`: bar, inventory, face, frags, solo scoreboard, intermission, finale, rankings), `ConsoleText` (`Con_Print` word wrap, notify lines, console drawing), `drawOverlay` in `screen.c` order |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T5.1 | Pass | `DepthRuleTests`: an alias triangle at depth 500 draws over a buffer of 500 and not over 501; a sprite redraws over its own depths and not over depths one nearer; a particle likewise |
| T5.2 | Pass | `DepthRuleTests.aliasIndex255IsOpaque`: a skin of all 255 draws index 255 over the whole triangle. `spriteMaskAndTies`: an 8 × 8 checker of 9 and 255 draws only 9s; the 255 texels leave the background and depth untouched |
| T5.3 | Pass | `PresentationTests`: five window shapes at backing scales 1, 1.5, 2 and 3 give the largest centred 4:3 rectangle with pixel pitch down 1.2 times pitch across; resizing a 640 × 480 window at 2× equals 1280 × 960 at 1×. On the GPU, at 400 × 300 @1×, 500 × 250 @2× and 333 × 260 @3×, the centre of every one of the 64,000 screen pixels shows its palette colour and the bars are black |
| T5.4 | Pass | `RoomTests`: `room.bsp` drawn as `capture.c`'s room mode draws it (identity colormap, full 320 × 200 view, origin (−72, −48, 48), angles (10, 18, 0)) matches `room.idx` in all 64,000 indices; the `Draw_Pic` ramp matches `ramp.idx` and the palette loads as `ramp.pal` |
| T5.5 | Pass | `RetailCheckpointTests` (retail data): the finished screens of `demo1`, `demo2` and `demo3` at frames 32, 128 and 256 have the SHA-256 digests of WinQuake's own screens, so 0 indices differ |
| T5.6 | Pass | `verify_software.py` against a fresh C run: 9 screens and 45 stage images, 54 in all, 0 differing indices; the 3 palettes match. Of 192,000 depth values compared, 1 differs (see notes) |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A5.1 | Clean | Measured, not assumed: the Debug `quaketool render` played `demo1` (4,458 frames) under `MallocStackLogging=malloc`, and `malloc_history -allEvents` listed every allocation's stack. Of 18.3 million events, 35 have a span loop on the stack (`SpanDrawing`, `TurbulentSpans`, `PerspectiveWalk`, `SkyLayer.drawSpans`, `AliasRasterizer`, `SpriteRasterizer`, particles, surface blocks, the warp), and every one is one-time: the Swift runtime's witness-table and metadata caches and the two span buffers made in `init`. The measurement found 729,411 per-particle allocations from iterating `[Particle]` in unoptimised code and one copy-on-write of the screen shared with the warp buffer; both were fixed before this record |
| A5.2 | Clean | `SurfaceCache.byteBudget` is WinQuake's 600 KB; `store` evicts least-recently-used surfaces first. `SurfaceCacheTests.bounded` stores 40 × 64 KB and stays within budget with exact byte accounting; `releasedOnLevelChange` renders the room, loads it again in a second client and finds no surface from the old level. This test found a real bug: level changes were keyed on the client's per-client level count, so a second client's first level looked like the first's. `ClientWorld.identity` (a UUID per load) now keys them |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors, 164 package tests (13 in QuakeSoftwareRendererTests) and the app tests pass, 0 skipped. `Scripts/parity.sh`: 9 fixtures, 3 spawn traces, the 3 demos in both replay modes and the 54 software-rendered images match |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | No `!` force unwrap, `try!`, `as!`, `fatalError`, `precondition` or `@unchecked Sendable` in QuakeSoftwareRenderer, the render tool or the QuakeClient changes. The presenter's one unsafe use is a typed buffer view of its own shared `MTLBuffer`, indexed within its length |
| S4 | Clean | Stages, orientations, clip sides, acceptance and clip flags are enums and option sets; limits (`ScanLimits`, `SurfaceCache.byteBudget`, 202 span packages, `aliasNearPlane`, `particleNearClip`) are named constants; absent links are `nil`. Two list-end markers stay as named constants, `AliasRasterizer.endMarker` (−999,999) and `SpriteRasterizer.listEnd` (−128), because C's loops stop on them |
| S5 | Clean | `renderView(_:)`, `drawOverlay(_:lineAdjust:)`, `level(seenFrom:)`, `upload(_:palette:)`, `encode(into:target:layout:)`, `pixelPitch`, `screenPixel(atDrawableX:y:)`; C names appear only in comments that cite the source |
| S6 | Clean | 46 files, largest 209 lines (`SoftwareRenderer+Alias.swift`). Seven functions over 50 lines were split: the three perspective span loops share `PerspectiveWalk`; `aliasAcceptance` builds an `AliasViewBox`; `clipBrushPolygon`, `emitEdge` and `SurfaceBuilder.build` hand their inner steps to helpers. Three remain a little over 40 (`SkyLayer.drawSpans` 44, `AliasRasterizer.scanLeftEdge` 43, `clipEdge` 41), each one C loop kept whole |
| S7 | Clean | The renderer reads only decoded, validated assets. `PictureLibrary` throws `MalformedDataError` naming `gfx.wad`, `conchars` and the offset when the character sheet is missing or short. Every texel, skin, colormap and picture read is range-checked and draws a fixed index on overflow instead of reading out of bounds |
| S8 | Clean | Every chunk has tests: synthetic rules (T5.1–T5.3, A5.2), the pinned C room (T5.4), retail digests (T5.5) and stage-by-stage C parity (T5.6). Deferred-test ledger unchanged: nothing in Phase 5 waits for a later phase |
| S9 | Clean | Every new source, test and script file starts with an SPDX line. The new fixtures are synthetic (`room.bsp`, `room.idx`/`.pal`, `ramp.idx`/`.pal` from Phase 0's reference build); retail checkpoints are compared by digest, so no game pixels are committed |

## Notes

* **One depth value.** In `demo1` frame 128 the depth buffer at (144, 148) holds 9,531 in Swift and
  9,532 in C; every palette index matches. The pixel is the view weapon's, on a triangle clipped at the
  bottom of the view. The start depth of that span is within one float ulp of C's (64 in 6.2 × 10⁸).
  Flipping the near-clip interpolation direction does not change it. No later stage reads the
  value, so the finished frame is identical. `verify_software.py` reports depth differences but does
  not fail on them.
* **Stale corners in near clipping.** C's `R_Alias_clip_z` chooses its interpolation direction from
  the screen y of a vertex behind the near plane, which C never projects and so reads from
  uninitialised stack memory. Swift keeps those values in a persistent buffer, which gives the same
  choice whenever C's stack holds the previous frame's values.
* **Status bar.** WinQuake redraws the bar only when something changes; Swift draws it every frame.
  The pixels are the same.
* **Console.** The console is fed from the client's printed text. Engine start-up lines that C prints
  before the first `svc_serverinfo` are not in it. They do not reach the screen at any checkpoint.
