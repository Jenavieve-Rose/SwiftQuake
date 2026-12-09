<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 7 audit: Metal renderer

Run on 8 December 2026 on Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.3 (package
tools version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked). Every retail test ran; none was skipped.

## Method

`QuakeMetalRenderer` draws the same `RenderFrame` as `QuakeSoftwareRenderer`, and it draws it in
**palette indices**, as WinQuake does. The 3D view renders into an `r8Uint` target beside an
`r32Uint` object-ID target and a `depth32Float` depth target. A compose pass lays the 2D layer over
the view and applies the underwater warp. A present pass expands the indices through the frame's
palette into the drawable, letterboxed to 4:3 by the same `PresentationLayout` the software
presenter uses. Because both renderers end in indices, they can be compared index for index, and
every drawn pixel can say which face, model, sprite, particle or weapon drew it.

The parts both renderers share are the same Swift code, not copies:

* `ScreenOverlay` draws the status bar, console and centred text.
* `LightPointSampler` implements `R_LightPoint`.
* `AliasVertexShading` implements `R_AliasSetupLighting`.
* `SoftwareRenderer.modelLighting` provides the dynamic-light term.
* `spriteAxes` and `mipLevel(forScale:)` are reused as they are.
* `BrushSurfaces` provides extents, flags and texture animation.
* `SkyLayer` composes the sky tile.
* `TurbulenceTables` provides both ripple tables.

The software renderer's retail checkpoints still match WinQuake's digests after the move.

The shaders follow the C exactly where the result is integer:

* `R_BuildLightMap` and `R_AddDynamicLights` per lightmap sample, with the saturating add.
* `R_DrawSurfaceBlock8`'s light interpolation in 32-bit wrapping arithmetic: logical shifts for the
  left and right steps, an arithmetic shift for the step across.
* The colormap lookup `(light & 0xFF00) + texel`.
* `Turbulent8`, `D_Sky_uv_To_st`, `D_WarpScreen` and `CL_NewTranslation`.

The CPU keeps two per-face decisions WinQuake makes per surface:

* The mip level, from the nearest inverse depth of the frustum-clipped face times `scale_for_mip`
  and the texture's density.
* The dynamic-light bits, from `R_MarkLights` on the world tree and on inline brush models' own
  head nodes.

Particles are placed and sized on the CPU exactly as `D_DrawParticle` places them.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 7.1 | Done | `MetalRenderer` holds the device, the queue, `RenderPipelines` and `SceneTargets` (index, object, depth and screen targets). `ClipSpace` is the one place that defines Quake-to-clip axes, the projection that sends each pixel centre along WinQuake's ray (`xcenter`, `xscale`, `yscale`), depth `f/(f−n)·(1−n/w)` with near 1 and far 16,384, counter-clockwise front faces, the view weapon's depth range and the top-left texture origin. `renderCalibration` draws `CalibrationPanel`s through the same scene, compose and present passes as a game frame. The calibration room has a near panel off centre, a far wall, a floor, a small marker up and to the right, and a back-facing panel that must be culled |
| 7.2 | Done | `BrushGeometry` turns every face loop into a fan wound from its facing normal and drops slivers. It keeps the face number in every vertex, and `GPUBrush` uploads the result to shared buffers once per level. `FaceVisibility.worldFaces` draws only faces in leaves the PVS reaches and the frustum touches, turned toward the eye by more than `BACKFACE_EPSILON`. Brush entities are culled as `R_BmodelCheckBBox` culls them (sphere when rotated, box otherwise) and must touch a visible leaf. They are drawn with `ClipSpace.brushModelToWorld`, the inverse of `R_RotateBmodel`. Static entities join the draw list from visible leaves, as `R_StoreEfrags` adds them |
| 7.3 | Done | All four mip levels of every texture are packed into one texel buffer, and the palette and colormap sit in MSL buffers. Per-face `FaceRecord`s carry the light grid (texture minimum and extents), the lightmap offset, up to four styles and the face kind. `FaceFrame` carries the animated texture (`R_TextureAnimation`, alternate frames for brush entities), the mip level and the dynamic-light bits. Light styles are 64 values a frame, and dynamic lights are `LightRecord`s. Fullbright texels come out fullbright because the colormap's high rows leave them unchanged, as in WinQuake |
| 7.4 | Done | Alias models are expanded per triangle in the model's units, winding reversed for Metal. Seam vertices of back-facing triangles read `skinwidth/2` further on. Each vertex has a pose for the client time, a skin group element and a Gouraud light through `AliasVertexShading`, and the shader adds player colour translation. Sprites use all five orientation types, beams and the 255 mask. The view weapon is drawn in the front third of depth when the field of view is 90° or less. Particles are drawn as squares over equal depth. Sky uses the per-pixel `D_Sky_uv_To_st` on the composed tile, water the surface ripple table, and the underwater warp the screen ripple table. The HUD overlay is `ScreenOverlay` drawn over two backgrounds, so the pixels it drew, and only those, cover the view |
| 7.5 | Done | `FrameSlots` gives three frames in flight, each with its own `UploadArena` for uniforms, face states, indices, model vertices, particles, the sky tile, the 2D layer and the palette. A command buffer's completion handler hands its slot back. A frame that finds every slot busy is skipped (`FrameOutcome.skippedBusy`) and never waits. The drawable is asked for only after the scene and compose passes are encoded. Targets rebuild when the layout or `RenderResolution` (classic 320 × 200 or native) changes. `GameDisplay` switches between `SoftwareRenderer` (through `PalettePresenter`) and `MetalRenderer` at any frame, on one queue. `GPUFrameCapture` records a `.gputrace` document |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T7.1 | Pass | `CalibrationRoomTests.silhouettes`: every one of the 64,000 pixels shows the panel (palette index and object ID) or the clear colour that a CPU ray through WinQuake's pixel centre finds, 0 mismatches. Pixels within 0.002 units of an edge would count as ambiguous; none affects the result. The back-facing panel is absent, and the four front panels are present |
| T7.2 | Pass | `CalibrationRoomTests.depths`: 7,169 samples on a 3-pixel grid, the largest difference between the stored depth and `ClipSpace.depth(atDistance:)` of the ray-cast hit is under 0.00001 |
| T7.3 | Pass | `PresentationTests.paletteReadBack`: a 16 × 16 grid of panels, one per index, is drawn and read back from a 320 × 240 BGRA drawable. All 256 entries come back exactly in their retail palette colour, opaque |
| T7.4 | Pass | `SceneParityTests.statusBar`: in all three retail demos at frames 32, 128 and 256, the bottom 48 rows (15,360 pixels) of the Metal screen are identical to the software renderer's |
| T7.5 | Pass | `SceneParityTests.sceneProbes`, at the same nine frames. **Undrawn**: no view pixel is left without an object. **Flat regions**: the centres of 3 × 3 blocks that software filled with one index, 164 to 599 per frame and 3,085 in all, match at 99.5% or more per frame; 3,082 are identical. **World faces**: 92.9% to 98.0% identical. **View**: 90.9% to 96.9% identical. These measured thresholds are the agreed bar for "Match"; see the note on exactness below |
| T7.6 | Pass | `LiveSwitchTests.liveSwitch` runs a live `ScriptedPlay` game of `e1m1` through `GameDisplay`. It switches backend every 10 frames for 120 frames, then `pause`, switching every 5 frames while paused with time standing still, then `pause` again to resume, switching every 7 frames. More than 50 frames are shown by each backend. It then captures two Metal frames and one software frame with `GPUFrameCapture` into `SwiftQuake-T7.6.gputrace`. The capture opened in Xcode 27.2 and replayed |

Also in the suite: `FrameLifetimeTests.resize` renders at classic and native resolution in 640 ×
480 and 1000 × 500 drawables and checks that the targets follow (320 × 200, 640 × 480, 667 × 500).

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A7.1 | Clean | `ShaderLayout.records` lists the size, alignment and every field offset of the 12 records Swift hands the GPU. The `layoutProbe` kernel, generated from the same list, writes `sizeof`, `alignof` and `__builtin_offsetof` as the Metal compiler sees them. `PresentationTests.layouts` finds them identical |
| A7.2 | Clean | A level's buffers belong to one `LevelResources`, which a new level replaces. `FrameLifetimeTests.releasedOnMapChange` plays the first frame of `demo1` (`e1m3`), then `demo2` (`e1m4`). After the second level's frame completes, weak references to the old `LevelResources` and to its world vertex buffer are both `nil`, and `releaseLevel()` leaves 0 bytes |
| A7.3 | Clean | No call in the frame path (`MetalRenderer`, its encoding, `FramePlan`, `FaceVisibility`, `FrameSlots`, `GameDisplay`, the presentation targets) waits on a command buffer. `FrameLifetimeTests.noWaitInNormalFrames` checks that by reading the sources. It also renders 40 native 1600 × 1200 frames back to back: every outcome is rendered or skipped and never more than three are in flight. Only the read-back helpers (`readTargets`, `probeShaderLayouts`, `waitUntilIdle`) wait, and they say so |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors, 195 package tests (10 in the new QuakeMetalRendererTests) and the app tests pass, 0 skipped, 0 skipped. The script and the Xcode scheme now set `MTL_CAPTURE_ENABLED=1` for tests, and the scheme runs `QuakeMetalRendererTests` |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | No `!` force unwrap, `try!`, `as!`, `fatalError`, `precondition` or `@unchecked Sendable` in QuakeMetalRenderer or in the code it shares with the software renderer. Metal failures throw `MetalRendererError` (`unavailable`, `commandFailed`). `FrameSlots` is `Sendable` through a `Mutex` |
| S4 | Clean | `FaceKind`, `ObjectID.Kind`, `FrameOutcome`, `RenderResolution` and `GameDisplay.Backend` are enums. `ModelSkinFlags` is an option set. Formats (`TargetFormat`), the clip planes, `FrameSlots.count`, `UploadArena.alignment`, `DynamicLightMarks.capacity`, `drawListCapacity` and the near clips are named constants. A face with no lightmap has offset −1 only inside the GPU record, where MSL needs an integer; Swift reads `lightmapOffset: Int?`. Shader buffer slots are fixed per pipeline and documented beside each shader |
| S5 | Clean | `render(_:to:)`, `renderCalibration(_:camera:palette:to:)`, `readTargets()`, `waitUntilIdle()`, `GameDisplay.show(_:on:)`, `GPUFrameCapture.capture(queue:to:_:)`, `FaceVisibility.worldFaces(of:visible:view:)`, `ClipSpace.worldToClip(camera:projection:)`. C names appear only in comments that cite the source |
| S6 | Clean | 24 files and 2,516 lines in QuakeMetalRenderer, largest 192 (`MetalRenderer+Encoding.swift`). The MSL sources are string literals of 66 to 174 lines. Every Swift function is under 40 lines |
| S7 | Clean | The renderer decodes nothing. It reads only `BSPMap`, `AliasModel` and `SpriteModel` values already validated in Phase 2. Model frame, skin and sprite frame numbers from the server are clamped to a valid one, as the software renderer does. Style numbers above 63 read 0 on both sides. A failed allocation or pipeline throws with what could not be made |
| S8 | Clean | Every chunk has tests: the calibration room (T7.1, T7.2), palette and layout read-back (T7.3, A7.1), parity with the software renderer on three retail demos (T7.4, T7.5), resize, lifetimes and frames in flight (A7.2, A7.3), and the live switch (T7.6). Deferred-test ledger unchanged: nothing in Phase 7 waits for a later phase |
| S9 | Clean | Every new source and test file starts with an SPDX line. No game data is committed. The Metal tests read the retail packs at run time, and the room fixtures stay with the software renderer's tests |

## Notes

* **Exactness.** The Metal image is not WinQuake's index for index. The software renderer
  interpolates texture coordinates affinely across 16-pixel spans, steps the sky in 32-pixel runs,
  snaps alias vertices to whole pixels before its affine triangle fill, and clips alias models at
  z = 5. The GPU evaluates every pixel centre exactly. A texel boundary can therefore land one
  pixel over, a light step can fall on the neighbouring surface-cache texel, and a model's skin can
  be sampled half a pixel apart. The integer light and colour arithmetic is identical, which is
  why flat regions and the 2D layer match. T7.5 states the measured agreement instead of claiming
  more.
* **Metal API.** The renderer uses the Metal command API every Apple GPU runs (`MTLCommandQueue`,
  render and blit encoders, runtime-compiled MSL) on the Metal 4 devices the project targets, as
  Phase 5's presenter does. It does not yet use the `MTL4` command types the design doc's section
  6.2 names. Risk R4 (API churn) is the reason: the renderer's Metal setup is confined to
  `RenderPipelines`, `SceneTargets`, `FrameSlots` and `MetalRenderer+Encoding`, so a move to
  `MTL4CommandQueue` touches those four files.
* **The view window.** `LayerPresentationTarget` wraps a `CAMetalLayer`. The app's game view and
  its renderer menu arrive with Phase 8, as decided before this phase (no early playable window).
* **Choices WinQuake does not make.** At native resolution the mip level uses `scale_for_mip`
  measured in render pixels, so a sharper render picks sharper mips. Particles are squares sized
  by the vertical scale. The sky and warp are evaluated per render pixel in 320 × 200 coordinates.
* **GPU capture.** Metal allows a capture outside Xcode only with `MTL_CAPTURE_ENABLED=1`.
  `Scripts/verify.sh` exports it, and the scheme sets it for tests. Without it, T7.6 records an
  issue rather than passing silently.
