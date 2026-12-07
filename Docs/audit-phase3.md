<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 3 audit: QuakeC VM

Run on 7 December 2026 on Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.3 (package
tools version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked). Every retail test ran; none was skipped.

## Method

The early QuakeVM draft (noted as untracked in the Phase 2 audit) was replaced rather than patched. The
module was rewritten against `pr_comp.h`, `progs.h`, `pr_exec.c`, `pr_edict.c`, `pr_cmds.c` and the
parts of `sv_main.c` (`SV_SpawnServer`, `SV_ModelIndex`) and `world.c` (`SV_LinkEdict`'s absolute
bounds) that spawning needs. The exit gate was checked against the C engine itself: `Reference/capture.c`
gained a spawn mode, and `Reference/verify_spawn.py` diffs `quaketool spawn` against it byte for byte.
`Scripts/parity.sh` now runs both the fixture reproduction and the spawn comparison.

Quirks kept on purpose, each matching C and covered by the spawn trace: `IF`/`IFNOT` test the raw word
(so `-0.0` is true), `NE_S` stores the `strcmp` value, `state` sets `nextthink` in double precision,
freed edicts are reused at once during the first two seconds, `ED_ParseEpair`'s field-type quirk, and
`ftos`/`vtos` sharing one temporary buffer.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 3.1 | Done | `QuakeProgram` + `QuakeProgram+Decoding`: version 6, CRC 5927, every section bounds-checked, string offsets, definition storage, statement operands and jump targets and function ranges validated at load; malformed input throws `MalformedDataError` with file, section and offset |
| 3.2 | Done | `Opcode` (66 cases), `VirtualMachine.execute`: 32-frame call stack, 2,048-word local stack, 100,000-statement runaway budget, typed throws of `VirtualMachineError` |
| 3.3 | Done | `EntityID`, `EntityStore` (600 edicts, `ED_Alloc` reuse timing, `ED_Free` resets), typed access through `EntityField<Value>` and `GlobalVariable<Value>` built from `FieldDefinition`/`GlobalDefinition` |
| 3.4 | Done | `Builtin` names slots 0–78 with their provider; `BuiltinProvider`; `StandardBuiltins` runs the pure builtins; world builtins (`traceline`, `droptofloor`, `walkmove`…) report `builtinUnavailable` until Phase 6 |
| 3.5 | Done | `LevelSpawner` (`SV_SpawnServer` + `ED_LoadFromFile`), `LevelBuiltins` (precaches, `setmodel`, `setsize`, `lightstyle`, `makestatic`, `ambientsound`, cvars), `SpawnedLevel`, `SpawnTrace`, `quaketool program` and `quaketool spawn` |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T3.1 | Pass | `InterpreterTests`: scenarios cover all 66 opcodes (coverage is asserted), parameters up to `call8`, vector parameters, locals saved across calls, recursive factorial, `state`, `-0.0` in conditions |
| T3.2 | Pass | `InterpreterFaultTests`: runaway loop (`spin`, statement 1), stores through pointers 0, 1,000,000 and one past an edict, missing entity and field, world assignment once the level is active, null call, call-stack (29 fits, 30 overflows) and local-stack overflow, `error` builtin, recovery after a fault; each checks function and statement |
| T3.3 | Pass | `BuiltinDispatchTests`: slots 1–78 each reach the provider as their own case with argc 3, the 14 unassigned slots fault as `unassignedBuiltin`, slot 79 is `invalidBuiltin`; `StandardBuiltinTests` checks the pure builtins' results |
| T3.4 | Pass | `QuakeProgramTests.retailProgram`: 20,940 statements, 2,091 functions, 11,471 globals, 195 words per edict, CRC 5927, 4,287 global and 218 field definitions. Synthetic decode and malformed-input cases alongside |
| T3.5 | Pass | `LevelSpawnerTests.retailStart`: 345 entities, 85 model and 85 sound precaches after the empty slot 0, SHA-256 of both traces equal to the C-verified hashes. `verify_spawn.py`: `start` (515 and 20,367 lines) and `qrefroom` (1,850 lines) match the C reference exactly |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A3.1 | Clean | Float, vector, string, entity and function values are read and written only through `GlobalMemory`'s and `EntityStore`'s typed subscripts (`SingleWordValue`). Raw words appear outside them only for type-agnostic moves (`store`, parameter and local copies, `return`) and for C's bit-equality comparisons of entities and functions; none does arithmetic |
| A3.2 | Clean | `StringTable` owns all string bytes: the program's pool first, then strings allocated by `ED_NewString`-style parsing and builtins, then one 128-byte temporary buffer that `ftos`/`vtos` share as in C. QuakeC holds only `StringReference` offsets; `string(_:)` validates them |
| A3.3 | Clean | Every fault is a `VirtualMachineError.Fault` raised inside `execute`, which wraps it with the current function name and statement index (one-based within the function); spawn-time faults outside a function are lifted with `nil` function. T3.2 asserts function and statement for each fault kind |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors, 132 package tests (43 in QuakeVMTests) and the app tests pass, 0 skipped. `Scripts/parity.sh`: 9 fixtures and 3 spawn traces match |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | No `!` force unwrap, `try!`, `fatalError`, `precondition`, `preconditionFailure` or `@unchecked Sendable` in QuakeVM or quaketool. `EntityStore.isFree` and `freeTime(of:)` answer for numbers past the allocated edicts instead of trapping (found while writing the spawn tests) |
| S4 | Clean | `Opcode`, `QuakeCType`, `Builtin` and `Builtin.Provider` are enums; spawn flags are the `Inhibit` option set; `FunctionReference.none` and `EntityID.world` name the zero values; limits (`statementBudget`, `maximumCallDepth`, `localStackCapacity`, `EntityStore.capacity`) are named constants |
| S5 | Clean | `execute(_:builtins:)`, `function(named:)`, `field(_:as:)`, `spawnEntity()`, `spawn(_:named:)`; builtin cases read as Swift (`vectorToAngles`) and keep their QuakeC name in `quakeCName` |
| S6 | Clean | Largest file 170 lines (`VirtualMachine+Builtins.swift`). `QuakeProgram.init(data:file:)` was 47 lines and now reads its identity and string table in helpers; all functions are about 40 lines or fewer |
| S7 | Clean | `progs.dat` is read through `BinaryReader` subreaders; every record is validated before the interpreter sees it, so the run loop never indexes unchecked statements or functions |
| S8 | Clean | Every opcode, builtin slot and fault kind has a test; spawning has synthetic cases (renames, escapes, skill filters, freed blocks, `makestatic` bytes, unprecached model) and the retail trace. Deferred-test ledger: world builtins (`traceline`, `droptofloor`, `walkmove`, `checkbottom`, `pointcontents`, `aim`, `movetogoal`, `checkclient`) are tested with Phase 6 |
| S9 | Clean | Every new source and test file starts with an SPDX line. No retail data is committed: the retail tests read `Game Files/id1` and are tagged `retailData` |

## Notes

- `quaketool` lives at `Engine/Sources/quaketool/`, an executable target in the engine package, rather
  than the `Tools/quaketool/` the design doc's layout shows. Keeping it in the package lets it share
  the build, the strict settings and `Scripts/verify.sh` with no second package. The layout line in the
  doc is updated to match.
- The doc's 85 + 85 precache counts are the named entries; the arrays hold one more, C's empty slot 0.
- `QuakeRandomGenerator` (the C reference's `Ref_Rand` LCG) went into QuakeFoundation so later phases
  and the reference share one seeded sequence.
