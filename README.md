<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
<div align="center">

# SwiftQuake

**id Software's *WinQuake* 1.09, rebuilt from the ground up in Swift 6 for Apple Silicon Macs.**

[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://swift.org)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Apple Silicon](https://img.shields.io/badge/arm64-Apple%20Silicon%20only-5e5ce6)](#apple-silicon-specifics)
[![Metal 4](https://img.shields.io/badge/Metal-4-8e8e93)](https://developer.apple.com/metal/)
[![Licence: GPL-2.0-or-later](https://img.shields.io/badge/licence-GPL--2.0--or--later-blue)](COPYING)
[![1.x: all 11 phases closed](https://img.shields.io/badge/1.x-all%2011%20phases%20closed-2ea043)](#roadmap)
[![2.0: Phase 12 closed](https://img.shields.io/badge/2.0%20(v2)-Phase%2012%20of%2026%20closed-9a4a1c)](#swiftquake-20)

<img src="https://upload.wikimedia.org/wikipedia/en/4/4c/Quake1cover.jpg" alt="Quake (1996) box art" height="330">&nbsp;&nbsp;<img src="https://upload.wikimedia.org/wikipedia/en/a/a7/Quake_gameplay.png" alt="Quake gameplay in the original software renderer" height="330">

<sub>*Quake* box art (id Software / GT Interactive, 1996) and gameplay in the original software renderer, both via Wikipedia. See [image credits](#image-credits).</sub>

</div>

---

## Contents

- [What SwiftQuake is](#what-swiftquake-is)
- [Goals](#goals)
- [Roadmap](#roadmap) · [SwiftQuake 2.0](#swiftquake-20)
- [Building](#building)
- [Playing](#playing)
- [How the engine works](#how-the-engine-works)
- [History of the engine](#history-of-the-engine)
- [The project in numbers](#the-project-in-numbers)
- [Repository layout](#repository-layout)
- [Image credits](#image-credits)
- [Licence](#licence)

---

## What SwiftQuake is

SwiftQuake is a **ground-up port of *WinQuake* 1.09** (NetQuake, protocol 15) to Swift 6. The original C source, which id Software released under the GPL on 21 December 1999, is the **behavioural oracle**: every phase of the port proves parity against a scalar C build of that source, byte for byte where it can and within a stated tolerance where floating point allows.

It is not a wrapper around the C code and not a line-by-line translation. Each type is rewritten so that its name, its stored properties and its method names say what it does before you open a single method body:

| WinQuake in C | SwiftQuake |
| --- | --- |
| `-1` and `0` sentinels | Optionals: `lightmapOffset: Int?` |
| A negative child index means "leaf" | `enum BSPChild { case node(Int), leaf(Int) }` |
| `#define` bit flags | `OptionSet` types such as `EntityEffects` |
| `memcpy` struct reads and pointer arithmetic | A bounds-checked `BinaryReader` with typed reads |
| `Sys_Error` and `longjmp` | Typed throws that name the file, section and byte offset |
| Global mutable state | State owned by one value or actor and passed explicitly |
| Function-pointer tables | Protocols and `switch` over enums |

You bring your own copy of *Quake*. **No game data is ever bundled or committed.** You point SwiftQuake at your `id1` folder, which it only ever reads.

## Goals

1. Play the single-player campaign, the demos and version 5 saves with retail `id1` data and its unmodified `progs.dat`, exactly as *WinQuake* 1.09 does.
2. Provide the console, the menus, and CD-track music played from files.
3. Play co-op and deathmatch over UDP with classic NetQuake peers, in both directions.
4. Run the *Scourge of Armagon* (Hipnotic) and *Dissolution of Eternity* (Rogue) mission packs through `-game`.
5. Ship **two renderers that can be swapped mid-game**: a faithful 320 × 200 software renderer and a native Metal 4 renderer.
6. Give every phase a test suite and a code audit, and close a phase only when every test passes.

**The contract:** macOS 26 or later, arm64 only (M1 or newer), Swift 6 language mode with strict concurrency and warnings as errors, and Apple frameworks only. The shipping app contains no C, C++ or Objective-C.

**Not in 1.0:** QuakeWorld, the 2021 rerelease formats, other Apple platforms, matchmaking, and signed or notarized downloads. Players build the app from source.

## Roadmap

1.x ran in **eleven gated phases**, all closed. Each phase lists its chunks, tests and audit items in the [1.x design document](Docs/DesignDoc.html). A phase closes, and gets one commit, only when every row is ticked and `Scripts/verify.sh` is green.

```mermaid
flowchart LR
    P0["0 · Foundation"] --> P1["1 · Core runtime"] --> P2["2 · Game data"]
    P2 --> P3["3 · QuakeC VM"]
    P2 --> P4["4 · Client & demos"]
    P4 --> P5["5 · Software renderer"]
    P3 --> P6["6 · Server & playable map"]
    P4 --> P6
    P4 --> P7["7 · Metal renderer"]
    P5 --> P7
    P5 --> P8["8 · Player experience"]
    P6 --> P8
    P6 --> P9["9 · Networking"]
    P8 --> P9
    P7 --> P10["10 · Mission packs & release"]
    P8 --> P10
    P9 --> P10
    classDef done fill:#1f7a4d,stroke:#1f7a4d,color:#ffffff
    class P0,P1,P2,P3,P4,P5,P6,P7,P8,P9,P10 done
```

| Phase | Its exit gate |
| --- | --- |
| 0 · Project foundation | A clean checkout runs `Scripts/verify.sh` green ✅ |
| 1 · Core runtime | The console, commands and host clock match the C traces with no game data ✅ |
| 2 · Game data | 51 BSPs, 79 MDLs, 3 SPRs and 225 WAVs decode with no errors ✅ |
| 3 · QuakeC VM | `quaketool spawn --map start` matches the C trace ✅ |
| 4 · Client and demos | 80,232 opcode boundaries per mode and 18 checkpoints match C ✅ |
| 5 · Software renderer | Nine retail checkpoints and 45 intermediate stages match C exactly ✅ |
| 6 · Server and playable map | Both engines enter `e1m2` with 50 health, 25 shells and item bits 4097 ✅ |
| 7 · Metal renderer | Swap renderers during live `e1m1` and capture a frame that replays in Xcode ✅ |
| 8 · Player experience | From the launcher: new game, save, quit, relaunch, load and change map, in both renderers ✅ |
| 9 · Networking | Swift and C peers join each other's games over UDP, both ways, and survive a level change ✅ |
| 10 · Mission packs and release | Every map of *Quake*, *Hipnotic* and *Rogue* reaches its checkpoints as in C, in both renderers; a clean clone builds and passes every test ✅ |

### SwiftQuake 2.0

On the `v2` branch, 2.0 adds **feature parity with vkQuake 1.37**, so that *Dimension of the Past*, *The Immortal Lock* and *Arcane Dimensions* play. The work runs in sixteen more gated phases, 11 to 26, in the [2.0 design document](Docs/DesignDoc-2.0.html). Classic *Quake* does not change: with retail data, every 1.x parity result stays byte-identical, and every 2.0 gate proves that again. New behaviour is proven against a deterministic vkQuake build, in the same way that 1.x was proven against *WinQuake*. Nothing merges into `main` until Phase 26 closes.

<p align="center"><img src="Docs/images/chart-roadmap.svg" alt="Bar chart: 2.0 roadmap progress. Phase 11 has 21 of 21 rows ticked and Phase 12 has 20 of 20; Phases 13 to 26 have not started." width="860"></p>

| Phase | Its exit gate |
| --- | --- |
| 11 · Foundation and vkQuake oracle | vkQuake is calibrated against *WinQuake* on every id1 capture, with 20 differences ledgered; Swift classic spawns match it; classic output is unchanged ✅ |
| 12 · Formats, file system and limits | All 410 installed maps and every installed image decode as vkQuake decodes them; *Dimension of the Past* and *The Immortal Lock* draw whole in software ✅ |
| 13 · Demos and protocols | Protocols 666, 999 and FTE byte for byte like vkQuake, including netplay |
| 14 · QuakeC extensions | *Dimension of the Past* plays start to finish in software |
| 15 · Server scale | *The Immortal Lock* spawns and soaks headless within budget |
| 16 · True-colour Metal: core | *Dimension of the Past* plays in true colour |
| 17 · True-colour Metal: effects | Fog, skyboxes and translucency match vkQuake's client state |
| 18 · Client and GPU scale | *The Immortal Lock* is playable within the frame and memory budgets |
| 19 · Client-side QuakeC and particles | Copper's and *Arcane Dimensions*' HUDs draw; effect dumps match vkQuake |
| 20 · Audio 2.0 | *Arcane Dimensions* plays with its HUD, particles and music |
| 21 · Models and re-release content | Every content format vkQuake reads loads |
| 22 · Software renderer 2.0 | Modern mods play in the software renderer |
| 23 · Player experience 2.0 | Every vkQuake menu and option has its counterpart |
| 24 · Tracker music | MOD, S3M, XM, IT and UMX meet libxmp |
| 25 · Advanced lighting | Ray-traced shadows and SSAO work, and cost nothing when off |
| 26 · Release 2.0 | The owner has played all three mods in the release build |

## Building

### You need

- An Apple Silicon Mac (M1 or newer) on **macOS 26** or later
- **Xcode 26** or later (Swift 6.4+)
- Xcode's **Metal toolchain**, which compiles the shaders in `Engine/Sources/*/Shaders`. Xcode offers to download it at the first build; from the command line it is `xcodebuild -downloadComponent MetalToolchain`
- Your own copy of *Quake*: the registered 1.06 `PAK0.PAK` and `PAK1.PAK`
- Only to change `project.yml`: [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- Only for the C parity harness: Python 3 and id's source in `../Quake/WinQuake`

### Build and run

```bash
git clone https://github.com/Jenavieve-Rose/SwiftQuake.git
```

```bash
cd SwiftQuake && open SwiftQuake.xcodeproj
```

Press **⌘R**. The launcher asks for the folder that contains `id1`. The Xcode project is committed, so XcodeGen is not needed to build.

From the command line instead:

```bash
xcodebuild -project SwiftQuake.xcodeproj -scheme SwiftQuake -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
```

```bash
open build/Build/Products/Release/SwiftQuake.app
```

### Test

Put the game data where the tests find it: set `SWIFTQUAKE_DATA` to your `id1` folder, or place it in `Original Files/id1` (or `Game Files/id1`) beside the checkout. The fixtures were recorded from the 1996 release and its mission packs, so the parity checks need those exact files; the game itself also plays the 2021 remaster's files. Without any data, retail-data tests are skipped, never silently passed.

```text
Quake_Mac/
├── Original Files/id1/  PAK0.PAK, PAK1.PAK (never committed)
├── Quake/WinQuake/      id's GPL source (parity harness only)
└── SwiftQuake/          this repository
```

Run the full gate (lint, project check, Debug and Release builds, all tests):

```bash
Scripts/verify.sh
```

Or only the engine package tests:

```bash
MTL_CAPTURE_ENABLED=1 swift test --package-path Engine
```

After editing `project.yml`, regenerate and commit the project (`verify.sh` fails if it is stale):

```bash
xcodegen generate
```

The C parity harness (`Scripts/parity.sh`) and the headless `quaketool` commands are documented in [Docs/TOOLS.md](Docs/TOOLS.md). On `v2`, `Scripts/parity2.sh` runs the vkQuake checks ([Reference/vkquake/README.md](Reference/vkquake/README.md)). It needs Homebrew `meson`, `ninja`, `sdl3` and `molten-vk`, and the mod tests (tag `.modData`) also want `dopa`, `immortal`, `ad` and `copper` beside `id1`. Without them those tests are skipped, and each skip names the missing file.

## Playing

Open `SwiftQuake.xcodeproj` in Xcode and press **⌘R**, or run the app `Scripts/verify.sh` builds. A small launcher opens first:

* **Game data.** Choose the folder that contains `id1`. It is only ever read, and it is remembered.
* **Game.** *Quake*, or a mission pack, *Scourge of Armagon* (`hipnotic`) or *Dissolution of Eternity* (`rogue`), when its folder with a `pak0.pak` sits beside `id1`. The mission pack's files are searched before `id1`'s, as `-game` does in *WinQuake*, and the engine switches on that pack's status bar, weapons and rules. Without a data folder the launcher says so and asks you to choose one.
* **Renderer.** **Software** draws *WinQuake*'s picture at the video mode's size (320 × 200 up to 1280 × 1024, chosen in **Options → Video Options** as in *WinQuake*) and shows it stretched to 4:3, as on a CRT; `vid_integerscale 1` scales by whole numbers instead. The last mode, **native 4:3**, matches the display: it renders 4:3 at the screen's height (up to 2040 × 1530), with black bars at the sides. **H** in the same menu (or `sw_hudscale`) scales the status bar, menus and console by whole numbers at high resolutions; the default, 1x, is *WinQuake*'s. **Metal** draws on the GPU at the window's resolution or a lower one, can fill the window (`vid_fill`), and offers *Classic*, *translucent* and *Modern* status bars (`scr_hudstyle`).
* **Start in full screen.** Borderless full screen on its own Space. **⌃⌘F** switches at any time. A windowed game opens and resizes in whole multiples of the screen's shown size, so the picture fills the window with no black bars; `vid_fill` and **native 4:3** size freely.

**Play** opens the game at *WinQuake*'s main menu. The keyboard and mouse work as they did in 1996: escape opens the menus, the key left of **1** opens the console (from the menus too, and a `map` typed there closes it as the level loads), and the mouse turns while the game has the keys (`+mlook` looks up and down). Saves (`save`/`load`, or the menus), bindings and volumes are kept in a folder for each game, `~/Library/Application Support/SwiftQuake/id1`, `…/hipnotic` and so on, so the retail folder is never written to. Settings from SwiftQuake 1.3 and earlier, which used folders with numbered names, move across the first time each game starts. The game starts with mouse look on (`+mlook`, saved in `config.cfg` as *WinQuake* does); `-mlook` at the console turns it off, and that choice is kept. Saves already in the game folder appear in the load menu. Game controllers work too: every button, the d-pad and each stick direction is a key to bind in **Options → Customize controls**. No layout is bound for you.

**Multiplayer** works from the console, as it did in *WinQuake*, and with *WinQuake* itself. To host, type `maxplayers 4` (deathmatch turns on; add `coop 1` for co-op) and `map e1m1`; other players reach you on UDP port 26000, which `port` changes. To join, type `connect` and the host's address, such as `connect 192.168.1.20`. The port comes from `port`, not from the address, because Quake reads `:` as a separator. `status` lists the players, `say` chats, and `disconnect` leaves. The multiplayer menu still says *No Communications Available*.

**Music** comes from your own copy of the soundtrack, since *Quake*'s music was CD audio and was never in the game's data files. To hear it:

1. Rip the *Quake* CD (the Music app works; choose Apple Lossless or WAV to keep CD quality), or copy the `music` folder of a digital edition.
2. Name each file after its CD track number, two digits: `track02` to `track11`. Track 1 was the game's data, so the first song is `track02`.
3. Put them in a `music` folder inside `id1`, beside `pak0.pak`: `id1/music/track02.m4a`, and so on. Mission packs and mods use their own folder's `music`, then fall back to `id1`'s.

Any format macOS can decode plays: WAV, AIFF, FLAC, Apple Lossless, AAC/M4A, MP3, Ogg Vorbis, Opus and the rest of Core Audio's types, so there is nothing to convert. **Options → CD Music Volume** (`bgmvolume`) sets the level. A missing track is silence and never stops the game. [`Docs/music.md`](Docs/music.md) has the details: every extension, which file wins when a track comes in two formats, and what to check when a level is quiet.

`timedemo demo1` in the console plays a demo as fast as the Mac can draw it and prints the frame rate when it ends, as in *WinQuake*; `playdemo` and `stopdemo` work too. `scr_showfps 1` shows the frame rate in the top right corner (off by default).

The game runs at most 72 times a second, as *WinQuake* does, but on a faster screen the picture moves on every refresh: the view, monsters, doors, shots and particles are drawn part of the way between the last two game frames, and the mouse turns the view at once. A 120 Hz display gets 120 pictures a second while physics and QuakeC keep the pace they always had, so mods play the same. `cl_smoothmotion 0` turns this off.

**Options → Spatial Sound** (`snd_spatial 1`) places each sound in the world around you, for headphones or speakers. It keeps *WinQuake*'s channels, volumes and distance falloff; your own sounds, the ambients and the music stay in the stereo mix. It is off by default, and with it off the mix is *WinQuake*'s, byte for byte.

## How the engine works

### Architecture

SwiftQuake is one Swift package of ten engine modules plus two executables. The layers never depend upward, and the renderers and audio only ever read an immutable snapshot of the frame.

```mermaid
flowchart TB
    subgraph APPS["Apps"]
        APP["SwiftQuake app<br/>SwiftUI shell · AppKit game view · display-linked frame loop"]
        TOOL["quaketool<br/>headless inspection, replay and capture"]
    end
    subgraph RENDER["Rendering"]
        SW["QuakeSoftwareRenderer<br/>edges · spans · surface cache<br/>indexed 320 × 200 + palette"]
        MTL["QuakeMetalRenderer<br/>BSP triangles · lightmaps · MSL<br/>frames in flight on unified memory"]
    end
    subgraph GAME["Game"]
        HOST["QuakeHost<br/>clock · input · stage order"]
        CL["QuakeClient<br/>protocol 15 · demos · effects · mixer"]
        SV["QuakeServer<br/>physics · collision · spawn · saves"]
        NET["QuakeNetworking<br/>datagrams · acks · loopback & UDP"]
    end
    subgraph RUNTIME["Runtime"]
        VM["QuakeVM<br/>progs.dat v6 · 66 opcodes · edicts"]
        CMD["QuakeCommands<br/>tokenizer · buffer · cvars · bindings"]
    end
    subgraph DATA["Data"]
        AST["QuakeAssets<br/>PAK · BSP29 · BSP2 · 2PSB · .lit · .vis · .ent<br/>MDL · SPR · WAD2 · WAD3 · WAV"]
        IMG["QuakeImages<br/>TGA · PCX · LMP · PNG and JPEG via ImageIO"]
        FND["QuakeFoundation<br/>BinaryReader · message codec · errors"]
    end
    APPS --> RENDER --> GAME --> RUNTIME --> DATA
```

### One host frame

*Quake* is a client–server game **even in single player**: your keyboard drives a client, which talks to a server running in the same process over a loopback channel. SwiftQuake keeps that design, because it is what makes demos, saves and multiplayer fall out of one code path.

```mermaid
sequenceDiagram
    autonumber
    participant D as Display link
    participant H as QuakeHost
    participant C as QuakeCommands
    participant S as QuakeServer + QuakeVM
    participant L as Client (QuakeClient)
    participant R as Renderer
    D->>H: tick (wall-clock delta)
    H->>H: HostClock filters the delta<br/>(≥ 1/72 s, clamped 0.001–0.1 s)
    H->>C: run the command buffer (aliases, binds, wait)
    H->>S: server frame: physics, thinks, touches
    S-->>L: protocol 15 messages (loopback or UDP)
    L->>L: parse, interpolate, update view and effects
    L->>R: RenderFrame (immutable, Sendable snapshot)
    R-->>D: pixels (software 320 × 200 or Metal)
```

### The console is the control plane

Every key press, menu choice and config line in *Quake* becomes console text. A key runs its binding, `+forward` holds a button until the matching `-forward`, `exec` splices a script into the command buffer, and `wait` stops the buffer until the next frame. Phase 1 ports this layer exactly, quirks included. Numbers parse with Quake's own `Q_atof`, so `0x1F` is 31 and `'7` is 55. A `'` is a word on its own, so `bgmvolume '7` sets 0. Bytes above 127 split words, because C's `char` is signed. A button remembers at most two keys and complains about a third.

The proof is a **console trace**. A script of 17 frames of typed commands, key presses and a launch command line runs through the original C console. It records every line printed, every button's key slots and flags, and four variables. The Swift host replays the same script and has to produce the same file, byte for byte.

Everything that simulates the game lives on the **main actor**. Only values cross isolation boundaries: frame snapshots, decoded assets and network datagrams. The audio callback only copies from a preallocated ring under a `Mutex`.

### Worlds are BSP trees

A *Quake* level is compiled ahead of time into a **binary space partitioning (BSP)** tree. Each node splits space with a plane, and each leaf is a convex pocket of empty space, water, slime, lava or solid rock. The compiler also stores a **potentially visible set (PVS)** for every leaf: a run-length-encoded bitmap of the leaves that could ever be seen from it. At run time the engine finds the camera's leaf, decompresses that row, and ignores everything else. That is why a 1996 Pentium could draw `e1m1`'s 5,516 faces.

Phase 2 reads all of it. `GameFileSystem` mounts `pak0.pak`, `pak1.pak`… with the highest pack searched first, then loose files, as `common.c` does. `BSPMap` decodes the fifteen lumps into typed records (`BSPChild.leaf(n)` rather than a negative index, `nil` rather than a `-1` offset), then checks every index, every tree for cycles, every lightmap range and every visibility row before the map is used. Models, sprites, sounds, pictures and WAD lumps decode the same way. The result is an immutable `Sendable` value, and a corrupt file fails with its name, the lump and the exact byte offset of the bad value. With retail data present, the tests decode every asset in both packs.

<p align="center">
<img src="https://upload.wikimedia.org/wikipedia/commons/thumb/5/57/Binary_space_partition.svg/960px-Binary_space_partition.svg.png" alt="Binary space partitioning of an irregular polygon into convex pieces" width="560"><br>
<sub>Partitioning a polygon into convex pieces, as a BSP compiler does with a level. Jkwchui, CC BY-SA 3.0.</sub>
</p>

<p align="center">
<img src="https://upload.wikimedia.org/wikipedia/commons/thumb/0/08/Example_of_BSP_tree_traversal.svg/960px-Example_of_BSP_tree_traversal.svg.png" alt="Front-to-back traversal of a BSP tree" width="560"><br>
<sub>Walking a BSP tree front to back from the viewer. Chrisjohnson, CC BY-SA 3.0.</sub>
</p>

In SwiftQuake the C encoding "a negative child index means a leaf" becomes `BSPChild.node(Int)` and `BSPChild.leaf(Int)`. Every index, cycle and light offset is validated when the map loads, and a corrupt file throws an error naming its file, lump and byte offset.

<p align="center">
<img src="https://upload.wikimedia.org/wikipedia/commons/1/11/Quake_Map_Trim_%28numbered%29.png" alt="A Quake map's brushwork, numbered" width="620"><br>
<sub>Brush trim in a <em>Quake</em> map. BenjaminRose1991, CC BY-SA 3.0.</sub>
</p>

### The software renderer

*WinQuake* never draws a pixel twice for the world. It does not use a z-buffer for walls. Instead it:

1. **Walks the BSP front to back** and clips each visible face's edges to the view.
2. **Sorts edges into spans**, so each screen row knows exactly which surface owns each pixel.
3. **Builds lit textures in a surface cache**: each face's texture is combined once with its lightmap at the right mip level, then reused while it stays on screen.
4. **Draws entities afterwards** (monsters, items, the view weapon and particles) against a z-buffer that the world spans filled.
5. Shades everything through a **256-colour palette and a 64-level colormap**, so lighting is just a table lookup.

Phase 5 ports all of it to `QuakeSoftwareRenderer`, with C's arithmetic kept exactly: the same `Float` and `Double` promotions, saturating conversions, wrapping integers and depth-test directions. Alias models draw opaque with ties winning (`>=`); sprites skip index 255 and particles draw over equal depth (`<=`); sky scrolls in two layers, water ripples through `Turbulent8`'s sine table, and the whole view warps under water. The status bar, console and pictures draw from `gfx.wad` and `conchars`. A Metal presenter expands the 320 × 200 indices through the palette into a shared-memory texture and shows it at the largest 4:3 size the window allows, at any Retina scale.

On a Mac it runs on every performance core: the rows of each frame are cut into bands that draw the world's spans, the surface cache's misses, the models, sprites and particles at once, each band only its own rows, so the picture is byte for byte the single-threaded one. At 2040 × 1530 that is up to 3.4 times the frame rate, and every software size holds 120 fps on its slowest 1% of frames. [`Docs/performance.md`](Docs/performance.md) has what changed and the numbers.

The parity harness captures this pipeline stage by stage. `Reference/verify_software.py` plays each retail demo in both engines and compares, at frames 32, 128 and 256, the view after the world, models, weapon and particles and the finished screen: 54 images, 0 differing palette indices. Below is a frame rendered by the original C code, built for arm64 by `Reference/build.py`, of a synthetic test room with generated textures and a 16-unit step. SwiftQuake's renderer draws the same room and matches all 64,000 indices.

<p align="center">
<img src="Docs/images/reference-room.png" alt="The synthetic reference room rendered by the original WinQuake C code" width="640">
&nbsp;
<img src="Docs/images/reference-ramp.png" alt="The 256-entry synthetic test palette" width="192"><br>
<sub>Left: <code>room.idx</code> and <code>room.pal</code>, rendered by <code>R_RenderView</code> in the C reference (320 × 200, shown at 2×). Right: the synthetic 256-entry palette <code>(i, 255 − i, i xor 85)</code> blitted by <code>Draw_Pic</code>.</sub>
</p>

### QuakeC

Game logic isn't in the engine at all. Monsters, weapons, doors and triggers are written in **QuakeC**, compiled to bytecode in `progs.dat` and run on a small virtual machine. The retail program is version 6 with CRC 5927, 20,940 statements, 2,091 functions and 11,471 globals, and each entity ("edict") takes 195 words. SwiftQuake's `QuakeVM` gives the 66 opcodes an `Opcode` enum and replaces raw word offsets with typed field access: `EntityField<Float>` and `GlobalVariable<SIMD3<Float>>` are looked up once by name, so an edict field can't be read as the wrong type. Faults throw a `VirtualMachineError` that names the function and statement, and a runaway loop stops after 100,000 statements, as in C.

Builtins (`precache_model`, `setmodel`, `spawn`, `vectoangles`…) are the `Builtin` enum's 79 slots, dispatched through a `BuiltinProvider` protocol rather than a table of function pointers. Phase 3 runs level initialisation: `LevelSpawner` parses a map's entity lump with QuakeC's own rules (`angle` becomes `angles`, `light` becomes `light_lev`, `\n` escapes, skill filters) and calls each classname's spawn function. For the retail `start` map that spawns 345 entities and precaches 85 models and 85 sounds, and `Reference/verify_spawn.py` checks the whole trace, more than 20,000 lines of entity fields, globals and sign-on bytes, against the C engine byte for byte.

### The client and demos

A demo is just the server's side of a game written to disk: a CD track line, then records of the player's view angles and one datagram of protocol 15 messages each. Playing one exercises the whole client without a server. `ServerMessageParser` turns each datagram into `ServerMessage` values (one case per `svc_*` command, with `UpdateFlags` and `EntityEffects` option sets instead of C's bit masks) and never reads past the datagram. `GameClient` applies them: precaches, baselines, entity updates, stats, light styles and sign-on. `ViewCalculator` places the camera with C's bob, roll, punch and damage kick, and `EffectsSystem` runs the temporary entities, beams, trails, particles and dynamic lights from the same seeded random sequence as the C reference.

Each host frame ends in a `RenderFrame`: an immutable `Sendable` snapshot of the camera, potentially visible set, entity poses, lights, particles, the tinted palette and the HUD. Renderers and audio read only this value. `DemoPlayer` paces records as `CL_GetMessage` does, by the server clock at normal speed or one record a frame in `timedemo`, follows level changes inside a recording, and reports a bad record with its file, record number, command and byte offset. `Reference/verify_replay.py` plays `demo1`, `demo2` and `demo3` in both engines and compares all 80,232 message boundaries in each mode and the client state at 18 checkpoints; the largest camera difference is 0.00005 units.

### The server and a playable map

Phase 6 brings the other half of the loopback. `GameServer` in `QuakeServer` loads a map, spawns its entities through QuakeC and runs `sv_phys.c`'s physics: players walk, climb 18-unit steps and slide along walls; monsters step and chase; grenades toss and bounce; doors, plats and trains push whatever rides them and undo the push when something blocks. Collision runs through `CollisionWorld`, which links every entity into an area tree and traces boxes through the map's three clipping hulls and through every other solid entity. It reads only server state, so the client can't change what the server sees. The physics returns `MoveContacts`, an option set of floor, wall and dead end, where C returned the codes 1, 2 and 4. An entity removed by its own touch, or by a trigger it touched, leaves the area tree safely in the middle of the walk.

`GameSession` in `QuakeHost` runs a whole game: the command buffer, the client's move, the server frame, the client reading the server's messages and the view, in `_Host_Frame`'s exact order, with one random sequence lent from client to server as WinQuake shares `rand()`. `map`, `changelevel`, `restart`, `kill`, `god` and the rest are real console commands, so `+map e1m1` in the launch arguments starts a game as it does in *WinQuake*. `QuakeNetworking`'s `LoopbackChannel` carries the messages between them, reliable and unreliable, as WinQuake's loopback driver does. No client module imports the server.

`Reference/verify_encounter.py` drives both engines through the same input. The C reference plays 120 frames of running and firing, then walks a 92-waypoint route through `e1m1`, pressing five buttons on the way, into the exit on frame 2,452. The Swift session reproduces every frame's position, health and ammunition exactly, presses the same five buttons in the same order, and arrives on `e1m2` with the same 50 health, 25 shells and item bits 4097.

### The Metal renderer

Phase 7 adds `QuakeMetalRenderer`, which draws the same `RenderFrame` on the GPU. It draws it the way *WinQuake* does, in palette indices: the 3D view goes into an 8-bit index target, with the depth and the ID of the face, model, sprite, particle or weapon that drew each pixel beside it. The last pass lays the status bar and console over the view, ripples it under water, looks every index up in the frame's palette and letterboxes the picture to 4:3. (Tests that read the targets back run it as two passes, compose and present, with the same result.) [`Docs/performance.md`](Docs/performance.md) has its frame times.

At map load every BSP face loop becomes triangles in shared buffers on unified memory, each vertex carrying its face number. Each frame the CPU picks the faces in leaves the PVS reaches and the frustum touches, gives each face its mip level, animated texture and dynamic-light bits, and the fragment shader does the rest. It runs `R_BuildLightMap` and `R_DrawSurfaceBlock8` per pixel in the same wrapping 32-bit integer arithmetic as the C, then looks up the colormap, so a lit wall has the same light steps as the surface cache. Alias models, sprites, the view weapon, particles, sky and water follow the software renderer's rules, and many of them run the very same Swift: model lighting, light sampling, sprite axes, the sky tile and the 2D layer are shared types.

One file, `ClipSpace`, decides every convention where Quake meets Metal: axes, the projection (each pixel centre sees *WinQuake*'s ray for that pixel), depth range, winding and texture origin. A calibration room of flat panels checks it: the GPU's picture of every pixel matches a CPU ray cast, and its depth matches to within 0.00001. On the retail demos the status bar is identical to the software renderer's, flat regions of the view agree at 99.5% or more, and the whole view at 91% to 97%. The rest is texel edges landing a pixel apart, because *WinQuake* interpolates textures affinely across 16-pixel spans where the GPU samples every pixel exactly.

Frames go to the GPU through the Metal 4 command API: an `MTL4CommandQueue`, one command allocator per frame in flight, argument tables instead of per-draw buffer bindings, residency sets for every buffer and texture, explicit barriers between the passes, and pipelines built by the Metal 4 compiler. The software renderer's presenter uses the same queue. Three frames can be in flight, each with its own allocator and upload buffer, recycled when the GPU's commit feedback says it is done. The CPU never waits: a frame that finds no free slot is skipped. `GameDisplay` switches between the two renderers on any frame, so swapping mid-game swaps one value and leaves the game untouched. `GPUFrameCapture` records frames into a `.gputrace` that Xcode replays.

### The player's side

Phase 8 makes it a game. The host routes keys as `Key_Event` does, to the game's bindings, the console's line editor, the chat line or the menus, and the menus are `menu.c`'s, drawn into the same 2D layer by both renderers. The mixer is `snd_dma.c` and `snd_mix.c`, byte for byte against C over 512 frames of a scripted scene. Saves are version 5 text files that the C engine loads, and they load C's saves in turn. The numbers are written and read the same way under any locale. The app around them is a SwiftUI launcher and an AppKit game view on a display link, with the pointer captured only while the game has the keys. When the window loses focus every held key is released, and after sleep the lost time is not counted as game time.

### Networking

Phase 9 makes SwiftQuake a NetQuake peer that plays with the original over UDP. The work is in
`QuakeNetworking`, in layers:

* **Packets.** `Datagram` and `ControlMessage` are `net_dgrm.c`'s packets as values: a big-endian
  header word of flags and length, a sequence number, and protocol 3's connect, accept, reject and
  server-info messages. The seven packet kinds match packets the C engine writes, byte for byte.
* **Delivery.** `ReliableChannel` is the stop-and-wait protocol as a pure state machine. Reliable
  messages of up to 8 KB go out in 1 KB fragments, each acknowledged and resent after a second.
  Unreliable updates carry their own sequence so stale ones are dropped. Its tests run it over a
  link that drops, duplicates and reorders packets, and across sequence-number wraparound.
* **Sockets.** Network.framework has no unconnected UDP socket, so `UDPTransport` builds one: an
  `NWListener` on the port, plus one `NWConnection` per peer bound to the same port. A
  `SimulatedNetwork` stands in for it in deterministic tests.
* **Game.** The server listens and admits players as `net_main.c` does. Each player gets a port of
  its own, a full server refuses, and a player back after a crash replaces their old connection.
  Level changes, keepalives, drops and shutdowns follow `sv_main.c` and `host.c`.

`Reference/verify_network.py` builds *WinQuake* with id's own UDP driver and plays it against
SwiftQuake in both directions, on the loopback and the LAN address. Each client signs on, chats,
follows the server to `e1m2` and leaves.

### Mission packs and the release

Phase 10 finishes the game. The engine knows which mission pack it is running from the game folder, as Quakespasm does, and turns on what *WinQuake*'s `-hipnotic` and `-rogue` builds did: *Hipnotic*'s proximity gun, laser cannon and Mjolnir, *Rogue*'s lava nails, multi-rockets, plasma gun and power shields, their inventory bars, the team border and the `give` codes. The re-release's packs also send an achievement message when a secret is found; both engines read and ignore it.

`quaketool campaign` walks every level of *Quake*, *Hipnotic* and *Rogue* (73 in all) to each secret, each rune and the exit, then through the intermission, and `Reference/verify_campaign.py` checks the same walk in the C engine row for row. A test draws every one of those checkpoints in both renderers.

Performance is measured on a MacBook Pro with an M4 Pro: [`Docs/release/RELEASE.md`](Docs/release/RELEASE.md) has the p50, p95 and p99 frame times of the three demos in each renderer and size. The profile's top cost was a per-pixel closure in the Metal renderer's 2D layer; replacing it brought the Metal p50 at 1080p from 2.25 ms to 0.46 ms. The same folder keeps the release settings, the test logs of a clean-clone build and the hardware the numbers come from.

### Two profiles and a second oracle (2.0)

2.0 has to run both 1996 *Quake* and modern mods without letting either change the other. Every level loads under an `EngineProfile`, which is `classic` or `extended`. The profile supplies the `EngineLimits`, where each cap carries what happens when it is reached (a host error, a dropped client, a truncated datagram, an entry that grows). It also supplies the value of every `Divergence`. A retail level is always classic. `quaketool profile` shows the choice and the reasons, for example a BSP2 map, a QuakeC extension builtin, or a progs that *WinQuake* would refuse to load.

The extended profile's oracle is vkQuake 1.37, built from a pinned tarball with the same injected clock and random-number generator as the *WinQuake* harness. Before it could be trusted, it had to agree with *WinQuake* wherever the two engines share behaviour. Running every id1 spawn, the e1m1 encounter and every campaign checkpoint in both engines found 20 places where they disagree. Examples are run by default, autoaim, double-precision plane distances, how angles round on the wire, and which freed entity slot gets reused. Each one is listed in [`Docs/divergence-ledger.md`](Docs/divergence-ledger.md) with both C sources and a patch that reverts it. With all 20 reverted, vkQuake equals *WinQuake* byte for byte on all 75 captures. Classic always follows *WinQuake*. Extended follows vkQuake only for the 12 entries a mod needs to run, such as `.ent` files, real model bounds and the elevator fix, and keeps *WinQuake*'s autoaim, walking default, angle rounding and the rest.

A Phase 11 measurement spike set the speed budgets for *The Immortal Lock*'s 503 MB map ([`Docs/scale-spike.md`](Docs/scale-spike.md)).

Phase 12 taught the extended profile modern content. Maps can be BSP2 or 2PSB, with coloured lighting from `.lit` files and replacement `.vis` and `.ent` files beside them. Textures can come from external WADs, or from TGA, PCX, PNG, JPEG and LMP files in a `textures` folder. Mods can be loose folders, stacked with the `game` command. A new `QuakeImages` module holds the image decoders, written in Swift except for PNG and JPEG, which ImageIO reads. `parity2.sh` checks all 410 maps installed on the test machine against vkQuake, lump by lump, and every installed image pixel by pixel. The limits are vkQuake's: 32,000 entities, 8,192 models, 2,048 sounds and 64,000-byte messages. Under the extended profile the software renderer's edge and surface pools grow as a level needs, and the one-pixel seams *WinQuake* leaves where faces meet are closed, so *The Immortal Lock* draws whole at 1600 × 1200. Under classic the fixed pools and the seams stay exactly as *WinQuake* has them. Every decoder survives 10,000 corrupted copies of a valid file without a crash. Console variables are declared once per module with a type and help text, and `cvarlist` lists them.

### Apple Silicon specifics

| Concern | Approach |
| --- | --- |
| Architecture | arm64 only. The x86 assembly in *WinQuake* (`*.s`) is replaced by the Swift form of its portable `nonintel.c` and C paths |
| Byte order | Every read goes through `BinaryReader`, so the code never depends on host byte order |
| Floating point | No x87 80-bit intermediates. The C reference is built with `-ffp-contract=off`, so fused multiply-add cannot hide differences |
| Cores | The software renderer draws each frame in bands of rows across the performance cores (`hw.perflevel0.physicalcpu`) with `DispatchQueue.concurrentPerform`; each band owns its rows, so the result never depends on scheduling |
| Memory | Metal buffers use `.storageModeShared`: the software renderer writes straight into a shared texture, and the Metal renderer's per-frame uploads are written in place by the CPU and read by the GPU without a copy |
| Audio | The original 11,025 Hz mixer paints into a ring that an `AVAudioSourceNode` reads. `AVAudioEngine` resamples to the device, and the render callback never waits for the game |
| Networking | Network.framework UDP on port 26000, IPv4, as `net_udp.c`. Datagram headers are converted to big-endian and payloads to little-endian explicitly, never by casting memory |

<p align="center">
<img src="https://upload.wikimedia.org/wikipedia/commons/thumb/b/b9/KL_Intel_Pentium_P54C_200.jpg/960px-KL_Intel_Pentium_P54C_200.jpg" alt="Intel Pentium P54C 200 MHz processor" height="260">
&nbsp;&nbsp;
<img src="https://upload.wikimedia.org/wikipedia/commons/thumb/d/df/Mac_Mini_M1_chip.jpg/960px-Mac_Mini_M1_chip.jpg" alt="Apple M1 chip on a Mac mini logic board" height="260"><br>
<sub>Then and now. Left: the Intel Pentium that <em>Quake</em>'s hand-tuned x86 assembly targeted (Konstantin Lanzet, CC BY-SA 3.0). Right: an Apple M1, SwiftQuake's minimum (Sonic8400, CC BY-SA 4.0).</sub>
</p>

## History of the engine

```mermaid
timeline
    title From DOS to Apple Silicon
    1996 : Quake ships for MS-DOS on 22 June
         : QuakeWorld adds client-side prediction for internet play (December)
    1997 : GLQuake brings OpenGL and 3D accelerators
         : WinQuake, the native Windows build (this port's oracle)
         : Mission packs from Hipnotic and Rogue
         : Quake II and id Tech 2 (December)
    1998 : Half-Life ships on GoldSrc, built from Quake engine code
    1999 : id releases the Quake source under the GPL (21 December)
    2000s : Open-source ports and successors (DarkPlaces, Nexuiz, Xonotic)
    2020 : Apple M1 brings Apple Silicon to the Mac
    2021 : The Quake rerelease
    2024 : Swift 6 introduces data-race safety
    2026 : SwiftQuake, Phases 0 to 8 closed: the game is playable
         : Phase 9: Swift and C peers play together over UDP
         : Phase 10: both mission packs and every level checked against C; release built from source
         : Phase 11 (2.0): vkQuake 1.37 joins WinQuake as a second oracle
         : Phase 12 (2.0): BSP2 maps, sidecars, modern images and vkQuake's limits
```

**1996: a true 3D world.** *Doom* faked 3D with a 2D map and height values. *Quake* was id Software's leap to fully three-dimensional levels, polygonal monsters and free mouse look, and it ran in software on a 75 MHz Pentium. John Carmack wrote the engine, and Michael Abrash joined id to help tune the renderer's inner loops in hand-written assembly. John Romero led the design of the levels and the game until he left id after it shipped.

<p align="center">
<img src="https://upload.wikimedia.org/wikipedia/commons/a/a6/John_Carmack_E3_2006.jpg" alt="John Carmack at E3 2006" height="250">
&nbsp;
<img src="https://upload.wikimedia.org/wikipedia/commons/thumb/b/bd/John_Romero_-_GDC_2022_%28cropped%29.jpg/960px-John_Romero_-_GDC_2022_%28cropped%29.jpg" alt="John Romero at GDC 2022" height="250">
&nbsp;
<img src="https://upload.wikimedia.org/wikipedia/commons/d/da/John_Carmack_%26_Dennis_Fong_%28Thresh%29%2C_May_1997.jpg" alt="John Carmack and Dennis 'Thresh' Fong, May 1997" height="250"><br>
<sub>John Carmack at E3 2006 (Rob Fahey, CC BY-SA 2.0) · John Romero at GDC 2022 (Official GDC, CC BY 2.0) · Carmack with Dennis "Thresh" Fong and the Ferrari Thresh won at the 1997 Red Annihilation <em>Quake</em> tournament (Heresy22, CC BY-SA 3.0).</sub>
</p>

**1996–97: networking, then hardware.** *Quake* was built client–server from the start, which made LAN deathmatch easy but internet play laggy. *QuakeWorld* added client-side prediction and created online FPS play as we know it. *GLQuake* moved the renderer onto OpenGL and 3dfx Voodoo cards and helped launch the consumer 3D-accelerator market. *WinQuake* was the native Windows version of the original software renderer, and its 1.09 release is the one SwiftQuake ports.

**1997–98: a family tree.** id licensed the engine widely. Raven built *Hexen II* on it, and Valve's GoldSrc engine for *Half-Life* grew out of *Quake* code. *Quake II* and *Quake III Arena* extended the same lineage.

<p align="center">
<img src="https://upload.wikimedia.org/wikipedia/commons/thumb/6/63/Quake_-_family_tree.svg/960px-Quake_-_family_tree.svg.png" alt="The Quake engine family tree" width="420"><br>
<sub>The <em>Quake</em> engine family tree. Tei and Bayo, CC BY 2.0.</sub>
</p>

**1999: the source goes free.** On 21 December 1999 id released the *Quake* source (WinQuake, GLQuake and QuakeWorld) under the GNU GPL. That release is the `Quake/` folder this project reads from, and it is why SwiftQuake is GPL as well. It seeded two decades of source ports and fully free games built on the engine.

<p align="center">
<img src="https://upload.wikimedia.org/wikipedia/commons/thumb/6/62/Nexuiz_%28screenshot_04%29.jpg/960px-Nexuiz_%28screenshot_04%29.jpg" alt="Nexuiz, a free game on a descendant of the Quake engine" width="620"><br>
<sub><em>Nexuiz</em>, a free game running on DarkPlaces, a descendant of the GPL <em>Quake</em> engine. Alientrap, GPL.</sub>
</p>

**Today: Swift on Apple Silicon.** SwiftQuake treats the 1999 release as a specification. It keeps the engine's behaviour exactly, down to the palette index, and expresses it in modern Swift that the compiler checks for data races. It runs on hardware whose single core outruns the whole machine *Quake* was written for.

## The project in numbers

<p align="center"><img src="Docs/images/chart-source.svg" alt="Bar chart of total lines: WinQuake C and headers about 98,000; x86 assembly 9,711; the Swift prototype 8,728; SwiftQuake about 30,900" width="760"></p>

<p align="center"><img src="Docs/images/chart-modules.svg" alt="Bar chart of Swift code lines per engine module" width="760"></p>

<p align="center"><img src="Docs/images/chart-tests.svg" alt="Bar chart of Swift Testing functions per test target" width="760"></p>

<p align="center"><img src="Docs/images/chart-retail.svg" alt="Bar chart of retail assets decoded: 225 sounds, 79 alias models, 51 maps, 3 sprites" width="760"></p>

All four charts are generated from the repository by [`Docs/images/make_images.py`](Docs/images/make_images.py), and they follow GitHub's light or dark theme.

### Facts the tests pin

| Fact | Value | Checked by |
| --- | ---: | --- |
| Console trace | 17 frames identical to the C engine, byte for byte | T1.2 |
| `PAK0` / `PAK1` entries | 339 / 85 | T2.7 |
| `e1m1` | 5,516 faces, 1,531 leaves, 58 models | T2.7 |
| `progs.dat` | v6, CRC 5927, 20,940 statements, 2,091 functions | T3.4 |
| `start` map spawn | 345 entities, 85 model and 85 sound precaches | T3.5 |
| Demos | `demo1` 975 records on `e1m3`, `demo2` 991 on `e1m4`, `demo3` 1,096 on `e1m6` | T4.7 |
| Software renderer | the synthetic room matches the C reference in all 64,000 indices | T5.4 |
| Retail frames | 9 screens and 45 raster stages identical to *WinQuake*, index for index | T5.5, T5.6 |
| `e1m1` encounter | 120 frames of running and firing, identical to *WinQuake* | T6.4 |
| `e1m1` route | 92 waypoints, 2,452 frames, buttons 13, 25, 63, 61, 62, exit on entity 144 | T6.5 |
| `e1m2` arrival | 50 health, 25 shells, item bits 4097 | T6.6 |
| Metal calibration room | all 64,000 pixels show the panel a CPU ray cast finds; depth within 0.00001 | T7.1, T7.2 |
| Metal palette | all 256 entries read back from the drawable in their exact colour | T7.3 |
| Metal status bar | 15,360 pixels identical to the software renderer in nine retail frames | T7.4 |
| Installed maps (2.0) | all 410 `.bsp` files of id1, the mission packs and four mods match vkQuake on every lump | T12.2 |
| `immortal.bsp` (2.0) | 503 MB read and decoded in 1.31 s, against a 2.0 s budget | T12.2 |
| Profile choice (2.0) | all 95 retail maps select classic; all 65 mod maps select extended, with the reason logged | A12.2 |

## Repository layout

```text
SwiftQuake/
├── project.yml              XcodeGen spec (the source of truth for the Xcode project)
├── SwiftQuake.xcodeproj     generated and committed; its SwiftQuake scheme runs app and engine tests
├── App/                     the SwiftUI app
├── AppTests/                Swift Testing suites for the app
├── Engine/                  the Swift package: Sources/<Module>, Tests/<Module>Tests
│   └── Sources/quaketool/   the headless command-line tool
├── Reference/               the scalar C reference build, capture harness and pinned fixtures
│   └── vkquake/             the vkQuake 1.37 reference (2.0): build, determinism patches, divergence ledger
├── Scripts/                 verify.sh (the phase gate), parity.sh (the WinQuake check), parity2.sh (the vkQuake check)
├── NOTICE                   GPL notice, source location and trademark note (shipped in the app with COPYING)
└── Docs/                    design-doc snapshot, music guide, tool reference, per-phase audit records, release record, README images
```

Engineering standards (from the [design document](Docs/DesignDoc.html)): Swift 6 mode everywhere; `ExistentialAny`, `MemberImportVisibility`, `InferIsolatedConformances` and `NonisolatedNonsendingByDefault` enabled; warnings are errors; `swift format lint --strict` is clean; no force unwraps, `try!` or `fatalError` outside tests; files stay under about 300 lines and functions under about 40; every file carries an SPDX header.

## Image credits

Images are linked from Wikipedia and Wikimedia Commons, not copied into the repository. Each belongs to its author under the licence shown.

| Image | Author | Licence | Source |
| --- | --- | --- | --- |
| *Quake* box art | id Software / GT Interactive | Non-free (fair use on Wikipedia) | [File:Quake1cover.jpg](https://en.wikipedia.org/wiki/File:Quake1cover.jpg) |
| *Quake* gameplay | id Software (DOSBox-X capture of *Quake* 1.08) | Non-free (fair use on Wikipedia) | [File:Quake_gameplay.png](https://en.wikipedia.org/wiki/File:Quake_gameplay.png) |
| Binary space partition | Jkwchui | CC BY-SA 3.0 | [Commons](https://commons.wikimedia.org/wiki/File:Binary_space_partition.svg) |
| BSP tree traversal | Chrisjohnson (English Wikipedia) | CC BY-SA 3.0 | [Commons](https://commons.wikimedia.org/wiki/File:Example_of_BSP_tree_traversal.svg) |
| *Quake* map trim | BenjaminRose1991 | CC BY-SA 3.0 | [Commons](https://commons.wikimedia.org/wiki/File:Quake_Map_Trim_(numbered).png) |
| Intel Pentium P54C 200 | Konstantin Lanzet | CC BY-SA 3.0 | [Commons](https://commons.wikimedia.org/wiki/File:KL_Intel_Pentium_P54C_200.jpg) |
| Apple M1 chip | Sonic8400 | CC BY-SA 4.0 | [Commons](https://commons.wikimedia.org/wiki/File:Mac_Mini_M1_chip.jpg) |
| John Carmack, E3 2006 | Rob Fahey | CC BY-SA 2.0 | [Commons](https://commons.wikimedia.org/wiki/File:John_Carmack_E3_2006.jpg) |
| John Romero, GDC 2022 | Official GDC | CC BY 2.0 | [Commons](https://commons.wikimedia.org/wiki/File:John_Romero_-_GDC_2022_(cropped).jpg) |
| John Carmack and Dennis Fong, 1997 | Heresy22 | CC BY-SA 3.0 | [Commons](https://commons.wikimedia.org/wiki/File:John_Carmack_%26_Dennis_Fong_(Thresh),_May_1997.jpg) |
| *Quake* engine family tree | Tei, Bayo | CC BY 2.0 | [Commons](https://commons.wikimedia.org/wiki/File:Quake_-_family_tree.svg) |
| *Nexuiz* screenshot | Alientrap | GPL | [Commons](https://commons.wikimedia.org/wiki/File:Nexuiz_(screenshot_04).jpg) |
| Reference room, palette and charts | SwiftQuake (rendered and generated from this repository) | GPL-2.0-or-later | [`Docs/images`](Docs/images) |

*Quake* is a trademark of id Software. SwiftQuake is an independent project and is not affiliated with or endorsed by id Software, ZeniMax or Microsoft.

## Licence

SwiftQuake is free software under the **GNU General Public License, version 2 or later**, the same licence as the original *Quake* source release. See [COPYING](COPYING) and [NOTICE](NOTICE). You need your own copy of *Quake* to play.
