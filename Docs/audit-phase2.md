<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 2 audit: game data

Run on 7 December 2026 on Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.3 (package
tools version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked). Every retail test ran; none was skipped.

## Method

The QuakeAssets module, drafted before Phase 0, was read against `common.c` (search path and packs),
`wad.h`/`wad.c`, `snd_mem.c`, `bspfile.h`, `model.c`, `modelgen.h` and `spritegn.h`, and against the
chunk wording in the design doc. It already decoded every retail asset. The changes in this phase
bring it to the standards in section 5:

- **Typed codes:** `WADLumpKind` now follows `wad.h` (`TYP_NONE` to `TYP_MIPTEX`), and an unknown type
  byte is a decode error. The draft kept the raw byte and had a `consolePicture = 69` case with no C
  counterpart; the retail `conchars` lump is type 68. `PlaneKind` is a top-level enum.
- **Named values:** alias vertices and bounds are `PackedVertex` (`position`, `normalIndex`) instead of
  `SIMD4<UInt8>`. Skin, frame and sprite groups are `AnimationSequence` (was `AnimationGroup`).
- **Query names from the doc:** `leafIndex(containing:)`, `potentiallyVisibleSet(fromLeaf:)` returning
  `PotentiallyVisibleSet`, and `vertexIndices(ofFace:)`. The doc's `vertexIndices(of:)` was given the
  `ofFace:` label because the argument is a face index, not a face.
- **Error offsets:** a lump range outside the file is reported at its header entry, and a bad texture
  offset at its directory slot. Before, both pointed past the value that was wrong.
- **Structure:** `BSPMap.init` (106 lines) became `readLumps` plus one decoder per record type in
  `BSPMap+Records.swift`. `validateReferences` (73 lines) became three checks. The extension files
  follow the `BSPMap+Validation.swift` naming. Tree walks end in a `switch` rather than a
  `preconditionFailure`.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 2.1 | Done | `GameFileSystem`: accepts the install or `id1`, mounts `pak0`, `pak1`… case-insensitively until a gap, searches the highest pack first, then loose files, and rejects `..`, `.`, empty, backslash and NUL components and symlinks that leave the folder |
| 2.2 | Done | `Palette`, `Colormap`, `IndexedImage`, `WADArchive` with `WADLumpKind` |
| 2.3 | Done | `SoundEffect`: mono 8- and 16-bit PCM, `cue `/`mark` loops, the trailing `LIST`/`INFO` chunk with a bad length |
| 2.4 | Done | `BSPMap` + `BSPMap+Records`: all 15 lumps into `Plane`/`PlaneKind`, `Node`/`BSPChild`, `ClipNode`/`ClipChild`, `Leaf`, `Face`, `TextureInfo`, `Texture`, `Submodel`, `Entity`; light and visibility offsets are `Int?` |
| 2.5 | Done | `BSPMap+Validation` (indices, cycles, light ranges, every visibility row) and `BSPMap+Queries` (`leafIndex(containing:)`, `contents(at:model:hull:)`, `potentiallyVisibleSet(fromLeaf:)`, `vertexIndices(ofFace:)`, `lightLevel(at:styleValues:)`) |
| 2.6 | Done | `AliasModel`, `SpriteModel`, `AnimationSequence`, `PackedVertex`, seam flags in `TextureCoordinate` |
| 2.7 | Done | `GameAssets` facade; `RetailAssetTests` decodes every BSP, MDL, SPR, WAV, LMP picture and WAD picture |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T2.1 | Pass | `GameFileSystemTests.searchOrder`: `PAk1.pAk` over `PAK0.PAK` over loose files, the first duplicate in a pack wins, a gap at `pak2` stops the search, `../outside` is rejected. `corruptPack` names the entry |
| T2.2 | Pass | `PictureTests.palette`, `colormap`, `wadPictures`: RGB lookup, 64 light levels, a case-insensitive picture lump, unknown type byte and compressed lump rejected with their offsets, a truncated `.lmp` |
| T2.3 | Pass | `SoundEffectTests.loopingSound`, `retailQuirks`, `loopPastEnd` |
| T2.4 | Pass | `ModelTests.aliasGroups` (skin group, seam, pose group, normal index, triangle out of range, truncation) and `spriteGroups` |
| T2.5 | Pass | `BSPMapTests.roomGeometry` and `visibilityRows` on the pinned `room.bsp` |
| T2.6 | Pass | `BSPMapTests.corruptLumps`: six corruptions, each fails with file, lump and the exact byte offset of the bad value. `visibilityRows` covers zero runs of 0, too long, and a truncated row; `emptyFile` |
| T2.7 | Pass | `retailEntryCounts`: `PAK0` 339 entries, `PAK1` 85. `retailLevel`: `e1m1` 5,516 faces, 1,531 leaves, 58 models (and `start`, `e3m5`, `end`) |
| T2.8 | Pass | `RetailAssetTests`: 51 BSPs, 79 MDLs, 3 SPRs, 225 WAVs, 53 LMP pictures and 162 WAD pictures decode with no errors |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A2.1 | Clean | `BinaryReader` keeps the file's own indices (`window`, `cursor`) and every read offsets from `storage.startIndex`. The one direct `Data` subscript in QuakeAssets (`PackFile.contents(of:)`) uses ranges taken from a subreader's `bytes`, which share the file's indices. Other byte access goes through `Array(...)`, `prefix` or `dropFirst`, which count elements |
| A2.2 | Clean | Counts pass `validatedCount` or `validatedPixelCount` before `map` or allocation: texture directory, WAD lumps (by subreader length), skins, skin and frame intervals, poses, texture coordinates, triangles, sprite frames. Lump record counts come from lump length. Visibility rows are sized by the validated world leaf count, and sound sample counts are checked against the data chunk |
| A2.3 | Clean | `SendableAssetTests.assetsAreSendable` only compiles while all 19 public asset types are `Sendable`. All are structs or enums; no class, no `@unchecked` |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors, 89 package tests and the app tests pass, 0 skipped |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | No `!` force unwrap, `try!`, `fatalError`, `preconditionFailure` or `@unchecked Sendable` in QuakeAssets. One `precondition` remains in the memberwise `IndexedImage(width:height:pixels:)`: a caller that builds an image with the wrong pixel count has a programming error, and decoders validate first |
| S4 | Clean | Type bytes are `WADLumpKind`, `PlaneKind`, `BSPContents`, `SpriteModel.Orientation`, `AliasModel.SyncType`; flags are `OptionSet`s. `-1` offsets become `nil`, and leaf children are `BSPChild.leaf`. Record sizes and limits are named constants |
| S5 | Clean | `file(_:)`, `map(named:)`, `picture(named:)`, `potentiallyVisibleSet(fromLeaf:)`, `leafIndex(containing:)`, `shade(_:lightLevel:)` |
| S6 | Clean | Largest file 251 lines (`BSPTypes.swift`). One function is 41 lines (`SoundEffect.init`), within "about 40"; all others are 40 or fewer |
| S7 | Clean | Every decoder reads through `BinaryReader` or a subreader; `MalformedDataError` carries file, section and offset, which T2.6 checks exactly |
| S8 | Clean | Each format has success, malformed and boundary cases (empty file, partial records, zero-length runs, loop past end, gaps in pack numbering). Deferred-test ledger: no entries |
| S9 | Clean | Every source and test file starts with an SPDX line. `git ls-files` lists no retail asset; the only binary fixture, `room.bsp`, is synthetic: the pinned input to the reference's room capture, checked by `Reference/reproduce.py` |

## Notes

- `gfx/palette.lmp`, `gfx/colormap.lmp`, `gfx/vidmodes.lmp` and `gfx/pop.lmp` are tables, not
  pictures, so the picture scan skips them. Palette and colormap are decoded by `GameAssets` itself.
- `conchars` is a type 68 lump holding 128 × 128 raw pixels with no size header. It is listed but not
  decoded here; the 2D layer reads it in Phase 5 (chunk 5.6).
- `Engine/Sources/QuakeVM/` is an untracked early draft for Phase 3. It is not in `Package.swift`, is
  not built, and is not part of this audit.
