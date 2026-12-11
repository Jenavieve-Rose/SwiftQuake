<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Divergence ledger

This file lists every place found so far where WinQuake 1.09 and vkQuake 1.37 disagree on behaviour the two engines share. The classic profile always follows WinQuake. The owner approved the ledger at the Phase 11 gate (10 December 2026), with this ruling (decision D-28):

> Make no changes unless it's something that will effect the ability for a mod to run. This is a dogmatic rule running forward. Always ask me about a change if it is something that can effect a mod running.

So the extended profile also keeps WinQuake's behaviour, except for the 12 entries the owner ruled that mods need vkQuake's side to run: L02 to L06, L09 to L11, L13, L14, L16 and L20. The 8 others (L01, L07, L08, L12, L15, L17, L18, L19) change only feel or the last bits of a result, so neither profile takes vkQuake's side. The **Extended** column of the summary records the ruling, and `Divergence.affectsModsRunning` carries it in code. A later addition is approved at the gate of the phase that finds it, and the owner is asked about every entry that could affect a mod running.

## How an entry is found and proved

`Reference/vkquake/calibrate.py` runs the same captures through both engines and compares them byte for byte:

- **Spawn:** the spawn trace of every id1 map. That is 38 maps, each with its QuakeC calls, its field writes, every entity field and the sign-on.
- **Encounter:** the 120-tick e1m1 encounter (walk, then fire).
- **Campaign:** the campaign checkpoints of every id1 level. There are 36, since the start map, the end map and the b_* models are skipped.

vkQuake is built twice by `Reference/vkquake/build.py`:

- **`vkquake-reference`:** the pinned commit, plus `patches/` and the harness. `calibrate.py --raw` uses it to find entries.
- **`vkquake-extended`:** the same, plus the revert patches of the 8 entries the extended profile keeps from WinQuake (`KEPT_WINQUAKE` in `build.py`). This is the extended profile's oracle.
- **`vkquake-calibrated`:** the same, plus every patch in `Reference/vkquake/ledger/`. Each ledger patch reverts exactly one entry below to WinQuake's behaviour.

With the ledger applied, the calibrated build equals WinQuake on every capture. That shows the ledger accounts for every difference the captures can see (T11.3).

Each entry names:

- both C source locations, as WinQuake's file and function and vkQuake's file and function or cvar at commit `749b4fd`;
- the revert patch;
- the Swift `Divergence` case that carries the per-profile value.

`DivergenceTests` checks that this file, the `Divergence` cases and the revert patches name the same entries, that classic resolves every case to WinQuake, and that extended takes vkQuake's side for exactly the 12 entries above, the same list `build.py` leaves unreverted in the extended oracle. The last column of the summary says where each side's behaviour is pinned by a test.

## Harness settings (not divergences)

The harness also sets some things that are not shared-behaviour divergences. Each is either the protocol the classic profile speaks, or a measurement aid that WinQuake's own harness also uses.

| Id | Setting | Where | Why |
| --- | --- | --- | --- |
| H1 | Protocol 15 with no FTE extensions (`sv_protocol 15`, `sv_protocol_pext2 0`), unless `-protocol` is given | `Reference/vkquake/capture_vk.c` | The classic profile speaks protocol 15 (design section 6). If extensions are left on, the server asks the client for them and sends the server info again, which delays the sign-on by one frame. |
| H2 | `sv_autosave 0` | `capture_vk.c` | Autosave is a vkQuake feature with no WinQuake counterpart, and it would add file writes to a run. |
| H3 | The harness's seeded generator replaces `COM_Rand`, and `COM_SeedRand` does nothing | `patches/determinism.patch` | Both engines draw from the same generator as `Reference/capture.c`. vkQuake keeps its per-frame `COM_Rand ()`, because WinQuake's `Host_Frame` keeps its `rand ()`. |
| H4 | Injected clock, one host frame per server tick (`host_netinterval 0`), scalar maths (NEON path off), `-ffp-contract=off` | `patches/determinism.patch`, `build.py` | Runs must repeat exactly, as WinQuake's reference build does. |
| H5 | One task worker (`num_workers = 1`) | `patches/determinism.patch` | **Ruling:** vkQuake's task system cannot run inline without rewriting `tasks.c`. One FIFO worker gives the same order every run, and the captures read only state the main thread owns. If this is wrong, a capture that touches worker-owned state could vary between runs; T11.2 checks two runs are identical. |
| H6 | Spawn runs with `-dedicated 1` | `calibrate.py` | No window and no Vulkan instance. `maxclients` stays 1 and `deathmatch` 0. |
| H7 | Every run has `-nosound` | `calibrate.py` (`vk_run`) | WinQuake's harness keeps sound off outside the mix capture (`Reference/snd_capture.c`). With sound on, vkQuake's `S_StartSound` draws a random start offset from the game's generator when the same sound starts twice before the audio thread mixes it, so QuakeC's later random choices depend on audio timing and runs differ between sessions. Found in Phase 12 on dopa `e5m1`; the calibrated variant hid it because its encounters drew no such pair. |

## Summary

| Id | Behaviour | WinQuake | vkQuake | Extended profile | Swift case | Pinned by |
| --- | --- | --- | --- | --- | --- | --- |
| L01 | `random()` range | `(r & 0x7fff) / 0x7fff`, so 0 and 1 can occur | Centre of one of 32,768 bins, never 0 or 1 | WinQuake (kept) | `randomRange` | Spawn, encounter and campaign parity (both profiles) |
| L02 | Engine field definitions | Only the progs' own fields | Adds alpha, scale, colormod and others | vkQuake (mods need it) | `engineFieldDefinitions` | Spawn parity (classic); limits parity, `verify_limits.py` (extended) |
| L03 | External entity files | Entities from the BSP only | Reads `maps/<name>@<crc>.ent` and `maps/<name>.ent` | vkQuake (mods need it) | `externalEntityFiles` | Spawn parity (classic) |
| L04 | Statics and ambient sounds | Written into the sign-on when QuakeC makes them | Queued and sent per client, grouped by kind | vkQuake (mods need it) | `signonStatics` | Spawn parity, wire golden (classic); limits parity, `verify_limits.py` (extended) |
| L05 | Rotated brush model bounds | Origin plus mins and maxs | A sphere around the origin | vkQuake (mods need it) | `rotatedBrushBounds` | Spawn parity (classic) |
| L06 | Alias model bounds | A fixed box of ±16 | The model's real bounds (`sv_gameplayfix_setmodelrealbox 1`) | vkQuake (mods need it) | `aliasModelBounds` | Spawn parity (classic) |
| L07 | Gravity and friction integration | Per tick | As if at 72 Hz (`sv_analyticphysics 1`) | WinQuake (kept) | `analyticPhysics` | Encounter and campaign parity (both profiles) |
| L08 | Grenade bounce on slopes | Stops on any floor with vertical speed under 60 | Uses speed along the slope normal (`sv_gameplayfix_bouncedownslopes 1`) | WinQuake (kept) | `bounceDownSlopes` | Campaign parity (both profiles) |
| L09 | Riders on pushers | WinQuake's push | vkQuake's contact model (`sv_gameplayfix_elevators 3`) | vkQuake (mods need it) | `elevatorContacts` | Campaign parity (classic) |
| L10 | Pusher move | Tests every entity in number order | Tests a grid of nearby entities (`sv_fastpushmove 1`) | vkQuake (mods need it) | `fastPushMove` | Campaign parity (classic) |
| L11 | Hull trace | Recursive | FTE iterative trace (`sv_fte_recursivehullckeck 1`) | vkQuake (mods need it) | `iterativeHullTrace` | Encounter and campaign parity (classic); limits parity, `verify_limits.py` (extended) |
| L12 | Run by default | Off | On (`cl_alwaysrun 1`) | WinQuake (kept) | `alwaysRun` | Encounter parity (both profiles) |
| L13 | Distance to slanted planes | Single precision | Double precision | vkQuake (mods need it) | `doublePrecisionPlanes` | Encounter parity (classic); limits parity, `verify_limits.py` (extended) |
| L14 | `SV_TryUnstick` | Always tried | Skipped when the progs use extensions | vkQuake (mods need it) | `extensionSkipsUnstick` | Campaign parity (classic); limits parity, `verify_limits.py` (extended) |
| L15 | Autoaim | `sv_aim 0.93` | `sv_aim 1` (off) | WinQuake (kept) | `autoaim` | `DivergenceTests`, encounter parity (both profiles) |
| L16 | Scripted particles | None | Draw two random numbers per frame even when off | vkQuake (mods need it) | `scriptedParticles` | Encounter parity (classic); limits parity, `verify_limits.py` (extended) |
| L17 | View pitch drift | Towards the server's ideal pitch | Towards level (`v_autopitch 0`) | WinQuake (kept) | `autoPitch` | Encounter parity (both profiles) |
| L18 | Loopback view angles | One byte each | 16 bits each (the ProQuake angle hack) | WinQuake (kept) | `loopbackAngles` | Encounter parity, wire golden (both profiles) |
| L19 | `MSG_WriteAngle` | Truncates to whole degrees, then scales | Scales in double, then rounds | WinQuake (kept) | `angleRounding` | Wire golden, encounter parity (both profiles) |
| L20 | Entity reuse | The lowest-numbered free entity old enough | The first entity freed | vkQuake (mods need it) | `entityReuse` | Campaign parity (classic) |

"Both profiles" in the last column means the extended profile keeps WinQuake's side, so the classic tests pin both. "Classic" means the extended side is vkQuake's and is pinned when the extended feature is built. That happens in the phase that ports the vkQuake code concerned, and its test row names the ledger entry.

## Entries

### L01 random() range

- WinQuake: `WinQuake/pr_cmds.c PF_random`
- vkQuake: `vkQuake/Quake/pr_cmds.c PF_random`
- Revert: `ledger/L01-random.patch`

WinQuake divides the 15 random bits by `0x7fff`. vkQuake divides by `0x8000` and adds half a step, so `random()` never returns exactly 0 or 1. QuakeC that tests `random() < x` therefore sees slightly different odds.

### L02 Engine field definitions

- WinQuake: `WinQuake/pr_edict.c PR_LoadProgs`
- vkQuake: `vkQuake/Quake/pr_edict.c PR_MergeEngineFieldDefs`
- Revert: `ledger/L02-extension-fields.patch`

vkQuake appends field definitions the progs do not declare: alpha, scale, emiteffectnum, traileffectnum, tag_entity, tag_index, modelflags and colormod. This changes the field table that spawn traces and saved games see.

### L03 External entity files

- WinQuake: `WinQuake/model.c Mod_LoadEntities`
- vkQuake: `vkQuake/Quake/gl_model.c external_ents, Mod_LoadEntities`
- Revert: `ledger/L03-external-entities.patch`

With `external_ents 1`, vkQuake reads `maps/<name>@<crc>.ent` and `maps/<name>.ent` in place of the BSP's entity lump. Its embedded `vkquake.pak` ships re-release fixes for e1m1, e1m2, e1m4, e2m2, e2m3, e2m7 and r2m3. For example, e1m4 entity 151 gains a `t_length`.

### L04 Statics and ambient sounds in the sign-on

- WinQuake: `WinQuake/pr_cmds.c PF_makestatic, PF_ambientsound`
- vkQuake: `vkQuake/Quake/pr_cmds.c PF_sv_makestatic, PF_sv_ambientsound; vkQuake/Quake/sv_main.c SV_SendPrespawnStatics`
- Revert: `ledger/L04-signon-statics.patch`

WinQuake writes `svc_spawnstatic` and `svc_spawnstaticsound` into the sign-on at the moment QuakeC calls the builtin, interleaved with everything else. vkQuake stores them and sends them to each client during prespawn, all statics first and then all ambient sounds. The order of the sign-on stream differs.

vkQuake's prespawn runs in stages over as many frames as it needs: baselines, statics, ambient sounds, then the sign-on buffers, each stage writing while the client's message is under its limit (8,192 bytes for a protocol 15 client, less 128 for the first three stages). The sign-on itself is cut into buffers of 31,500 bytes, a new one starting when 512 more bytes would not fit before a spawn function runs. A protocol 15 client is sent at most 255 models and 255 sounds in the server info, halved until the message fits, and no entity past 600 or model or sound past its limit (`SV_SendServerinfo`). SwiftQuake's extended profile does all of this; on id1 content everything fits in one message, so it is seen only on large mods such as The Immortal Lock.

### L05 Rotated brush model bounds

- WinQuake: `WinQuake/world.c SV_LinkEdict`
- vkQuake: `vkQuake/Quake/world.c SV_LinkEdict`
- Revert: `ledger/L05-rotated-bsp-bounds.patch`

For a `SOLID_BSP` entity that is not axis-aligned, vkQuake sets absmin and absmax to a sphere around the origin, so rotated doors and platforms touch more. Seen on the end map's entity 44.

### L06 Alias model bounds

- WinQuake: `WinQuake/pr_cmds.c PF_setmodel`
- vkQuake: `vkQuake/Quake/pr_cmds.c sv_gameplayfix_setmodelrealbox, SetModelSize`
- Revert: `ledger/L06-alias-model-box.patch`

WinQuake gives every alias model a fixed box of ±16, because `Mod_LoadAliasModel` sets those bounds. vkQuake sizes alias models from their real bounds. Seen on the end map's `misc_teleporttrain`.

### L07 Gravity and friction integration

- WinQuake: `WinQuake/sv_phys.c SV_AddGravity; WinQuake/sv_user.c SV_UserFriction`
- vkQuake: `vkQuake/Quake/sv_phys.c sv_analyticphysics, SV_AddGravity; vkQuake/Quake/sv_user.c SV_UserFriction`
- Revert: `ledger/L07-analytic-physics.patch`

vkQuake integrates gravity and friction analytically, so movement matches 72 Hz physics at any tick rate. WinQuake applies them once per tick.

### L08 Grenade bounce on slopes

- WinQuake: `WinQuake/sv_phys.c SV_Physics_Toss`
- vkQuake: `vkQuake/Quake/sv_phys.c sv_gameplayfix_bouncedownslopes, SV_Physics_Toss`
- Revert: `ledger/L08-bounce-down-slopes.patch`

WinQuake stops a bouncing entity on a floor when its vertical speed is under 60. vkQuake measures the speed along the plane's normal, so grenades keep rolling down slopes.

### L09 Riders on pushers

- WinQuake: `WinQuake/sv_phys.c SV_PushMove`
- vkQuake: `vkQuake/Quake/sv_phys.c sv_gameplayfix_elevators, SV_PushMove`
- Revert: `ledger/L09-elevators.patch`

vkQuake's default, `sv_gameplayfix_elevators 3`, carries clients and entities on moving platforms with its own contact model, which nudges riders and un-embeds them from the pusher. WinQuake moves riders with the plain push and nothing else.

### L10 Pusher move order

- WinQuake: `WinQuake/sv_phys.c SV_PushMove`
- vkQuake: `vkQuake/Quake/sv_phys.c sv_fastpushmove, SV_Physics`
- Revert: `ledger/L10-fast-push-move.patch`

With `sv_fastpushmove 1`, vkQuake tests only the pushable entities in a spatial grid near the pusher. WinQuake tests every entity, in number order. The order of touches and blocks can differ.

### L11 Hull trace

- WinQuake: `WinQuake/world.c SV_RecursiveHullCheck`
- vkQuake: `vkQuake/Quake/world.c sv_fte_recursivehullckeck, SV_RecursiveHullCheck`
- Revert: `ledger/L11-fte-hull-check.patch`

vkQuake traces hulls with FTE's iterative trace when the progs use extensions and this cvar is on. Impact points differ by fractions of a unit.

### L12 Run by default

- WinQuake: `WinQuake/cl_input.c CL_BaseMove`
- vkQuake: `vkQuake/Quake/cl_input.c cl_alwaysrun, CL_BaseMove`
- Revert: `ledger/L12-always-run.patch`

vkQuake runs unless the speed key is held. WinQuake walks unless it is held.

### L13 Distance to slanted planes

- WinQuake: `WinQuake/world.c SV_HullPointContents, SV_RecursiveHullCheck`
- vkQuake: `vkQuake/Quake/mathlib.h DoublePrecisionDotProduct; vkQuake/Quake/world.c SV_SlowRecursiveHullCheck`
- Revert: `ledger/L13-double-precision-planes.patch`

vkQuake measures point-to-plane distances for slanted planes in double precision, in the point-contents test, both hull traces and the client's light sampling. In the encounter, the player's position on the e1m1 ramp differs in the last bits from tick 63.

### L14 SV_TryUnstick

- WinQuake: `WinQuake/sv_phys.c SV_WalkMove`
- vkQuake: `vkQuake/Quake/sv_phys.c SV_WalkMove`
- Revert: `ledger/L14-walk-unstick.patch`

When a step-up move makes no progress, WinQuake calls `SV_TryUnstick`. vkQuake skips it when the progs use extensions (QuakeSpasm issue 50).

### L15 Autoaim

- WinQuake: `WinQuake/pr_cmds.c sv_aim, PF_aim`
- vkQuake: `vkQuake/Quake/pr_cmds.c sv_aim, PF_aim`
- Revert: `ledger/L15-autoaim.patch`

`sv_aim` defaults to 0.93 in WinQuake, so `aim()` turns shots towards a target near the crosshair. vkQuake defaults it to 1, which turns autoaim off.

### L16 Scripted particles draw random numbers

- WinQuake: `WinQuake/r_part.c R_DrawParticles`
- vkQuake: `vkQuake/Quake/r_part_fte.c r_fteparticles, PScript_UpdateParticlesSetupTask`
- Revert: `ledger/L16-fte-particles.patch`

vkQuake's scripted particle system updates every rendered frame. Even with scripted particles off, it draws a flurry timer and a per-frame seed from the game's random numbers. WinQuake has no such draws, so every later random choice in QuakeC shifts. The revert defaults `r_fteparticles` to 0 and draws only when it is on.

### L17 View pitch drift

- WinQuake: `WinQuake/view.c V_DriftPitch`
- vkQuake: `vkQuake/Quake/view.c v_autopitch, V_DriftPitch`
- Revert: `ledger/L17-auto-pitch.patch`

WinQuake drifts the view pitch towards the server's ideal pitch when the player walks up or down slopes. With `v_autopitch 0`, vkQuake drifts it back to level.

### L18 Loopback view angles

- WinQuake: `WinQuake/cl_input.c CL_SendMove`
- vkQuake: `vkQuake/Quake/net_loop.c Loop_Connect; vkQuake/Quake/cl_input.c CL_SendMove`
- Revert: `ledger/L18-loopback-angles.patch`

vkQuake's loopback turns on the ProQuake angle hack, so a local game sends view angles as 16 bits even in protocol 15. WinQuake always sends one byte.

### L19 MSG_WriteAngle rounding

- WinQuake: `WinQuake/common.c MSG_WriteAngle`
- vkQuake: `vkQuake/Quake/common.c MSG_WriteAngle`
- Revert: `ledger/L19-angle-truncation.patch`

WinQuake computes `((int)f * 256 / 360) & 255`: it truncates to whole degrees, then scales in integers. vkQuake computes `Q_rint (f * 256.0 / 360.0) & 255`. For example, 1.9 degrees is byte 0 in WinQuake and byte 1 in vkQuake.

### L20 Entity reuse

- WinQuake: `WinQuake/pr_edict.c ED_Alloc`
- vkQuake: `vkQuake/Quake/pr_edict.c ED_Alloc, ED_AddToFreeList`
- Revert: `ledger/L20-entity-reuse.patch`

WinQuake reuses the lowest-numbered free entity that was freed more than half a second ago, or in the first two seconds. vkQuake keeps freed entities in a FIFO and reuses the oldest. Entity numbers differ once anything is removed. Seen in the campaign on e1m4, e1m6 and e3m4, where a bubble or fireball takes a freed slot.
