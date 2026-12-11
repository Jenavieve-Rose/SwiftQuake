// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeTestSupport
import Testing

@testable import QuakeVM

/// Gives every model the same bounds, so tests need no files.
private struct StubResources: LevelResourceProvider {
    func modelBounds(at path: String) throws -> BSPBounds {
        BSPBounds(minimum: SIMD3(-8, -8, -8), maximum: SIMD3(8, 8, 8))
    }
}

/// A small game: a world that precaches and sets a light style, an entity that sets its
/// model, and one that becomes static.
private struct SampleGame {
    let program: QuakeProgram

    init() throws {
        var builder = ProgramBuilder()
        for (name, type) in [
            ("classname", QuakeCType.string), ("model", .string), ("message", .string),
            ("spawnflags", .float), ("modelindex", .float), ("solid", .float), ("movetype", .float),
            ("flags", .float), ("frame", .float), ("colormap", .float), ("skin", .float), ("effects", .float),
            ("light_lev", .float),
            ("nextthink", .float), ("origin", .vector), ("angles", .vector), ("mins", .vector), ("maxs", .vector),
            ("size", .vector), ("absmin", .vector), ("absmax", .vector),
        ] {
            builder.field(name, type)
        }
        let selfEntity = builder.global("self", .entity)
        builder.global("time", .float)
        builder.global("mapname", .string)
        for name in ["deathmatch", "coop", "serverflags"] { builder.global(name, .float) }
        func builtin(_ which: Builtin) -> Int {
            builder.reference(toFunction: builder.builtin(which.quakeCName, number: which.rawValue))
        }
        let (precacheModel, precacheSound) = (builtin(.precacheModel), builtin(.precacheSound))
        let (lightStyle, setModel, makeStatic) = (builtin(.lightStyle), builtin(.setModel), builtin(.makeStatic))
        let model = builder.constant(string: "progs/thing.mdl")
        let sound = builder.constant(string: "misc/hum.wav")
        let (zero, style) = (builder.constant(0), builder.constant(string: "abc"))
        let (first, second) = (QuakeProgram.firstParameterOffset, QuakeProgram.firstParameterOffset + 3)
        builder.function("worldspawn") { _ in
            [
                (.storeString, model, first, 0), (.call1, precacheModel, 0, 0),
                (.storeString, sound, first, 0), (.call1, precacheSound, 0, 0),
                (.storeFloat, zero, first, 0), (.storeString, style, second, 0), (.call2, lightStyle, 0, 0),
                (.done, 0, 0, 0),
            ]
        }
        builder.function("info_thing") { _ in
            [
                (.storeEntity, selfEntity, first, 0), (.storeString, model, second, 0), (.call2, setModel, 0, 0),
                (.done, 0, 0, 0),
            ]
        }
        builder.function("static_thing") { _ in
            [
                (.storeEntity, selfEntity, first, 0), (.storeString, model, second, 0), (.call2, setModel, 0, 0),
                (.storeEntity, selfEntity, first, 0), (.call1, makeStatic, 0, 0), (.done, 0, 0, 0),
            ]
        }
        program = try builder.program()
    }

    func spawn(_ blocks: [[(String, String)]], settings: LevelSpawner.Settings = .init()) throws -> SpawnedLevel {
        let spawner = LevelSpawner(
            program: program.adapted(to: settings.profile), resources: StubResources(), settings: settings)
        let entities = blocks.map { BSPMap.Entity(fields: $0.map { BSPMap.Entity.Field(key: $0.0, value: $0.1) }) }
        let world = BSPBounds(minimum: SIMD3(-64, -64, -64), maximum: SIMD3(64, 64, 64))
        return try spawner.spawn(entities: entities, submodelBounds: [world, world], named: "test")
    }
}

private let world = [("classname", "worldspawn"), ("message", "Test")]

@Suite("Level spawning")
struct LevelSpawnerTests {
    @Test("Map keys become typed fields with ED_ParseEdict's renames and escapes")
    func parsesFields() throws {
        let game = try SampleGame()
        let level = try game.spawn([
            world,
            [
                ("classname", "info_thing"), ("angle", "90"), ("light", "200"), ("message", "a\\nb"),
                ("_color", "1 0 0"), ("origin", "1 2 3"), ("unknown", "x"),
            ],
        ])
        #expect(level.entities.map(\.className) == ["worldspawn", "info_thing"])
        let thing = try #require(level.entities.last?.id)
        let machine = level.machine
        let program = game.program
        #expect(machine.entities[thing, try program.field("angles", as: SIMD3<Float>.self)] == SIMD3(0, 90, 0))
        #expect(machine.entities[thing, try program.field("light_lev", as: Float.self)] == 200)
        #expect(machine.entities[thing, try program.field("origin", as: SIMD3<Float>.self)] == SIMD3(1, 2, 3))
        let message = machine.entities[thing, try program.field("message", as: StringReference.self)]
        #expect(try machine.strings.string(message) == "a\nb")
        // setmodel linked the entity: an item-less entity's absolute bounds grow by one unit.
        #expect(machine.entities[thing, try program.field("absmin", as: SIMD3<Float>.self)] == SIMD3(-8, -7, -6))
        #expect(machine.entities[thing, try program.field("size", as: SIMD3<Float>.self)] == SIMD3(16, 16, 16))
        #expect(machine.entities[thing, try program.field("modelindex", as: Float.self)] == 3)
    }

    @Test("The world sets up precaches and light styles in the order C does")
    func worldResources() throws {
        let level = try SampleGame().spawn([world])
        #expect(level.modelPrecache == ["", "maps/test.bsp", "*1", "progs/thing.mdl"])
        #expect(level.soundPrecache == ["", "misc/hum.wav"])
        #expect(level.lightStyles == [0: "abc"])
        #expect(level.machine.isLevelActive)
    }

    @Test("Entities filtered by skill, without a class or without a spawn function are freed")
    func filters() throws {
        var settings = LevelSpawner.Settings()
        settings.skill = 1
        let level = try SampleGame().spawn(
            [
                world,
                [("classname", "info_thing"), ("spawnflags", "512")],  // not in medium skill
                [("origin", "0 0 0")],  // no classname
                [("classname", "monster_unknown")],
                [("classname", "info_thing"), ("spawnflags", "256")],  // easy-only exclusion
            ], settings: settings)
        #expect(level.entities.map(\.className) == ["worldspawn", "info_thing"])
        // At spawn time (1 s) a freed edict is reused at once, so every block lands in edict 2.
        #expect(level.entities.last?.id == EntityID(2))
        #expect(level.machine.entities.count == 3)
    }

    @Test("makestatic writes the entity to the sign-on message and frees it")
    func makeStatic() throws {
        let level = try SampleGame().spawn([
            world, [("classname", "static_thing"), ("origin", "8 0 -8"), ("angle", "90")],
        ])
        #expect(level.machine.entities.isFree(EntityID(2)))
        // svc_spawnstatic, model 3, frame, colormap, skin, then coordinate/angle pairs per axis.
        #expect(level.signon == [20, 3, 0, 0, 0, 64, 0, 0, 0, 0, 64, 0xc0, 0xff, 0])
    }

    @Test("Under the extended profile makestatic queues the entity's state and leaves the sign-on empty (L04)")
    func extendedMakeStatic() throws {
        var settings = LevelSpawner.Settings()
        settings.profile = .extended
        let level = try SampleGame().spawn(
            [
                world, [("classname", "static_thing"), ("origin", "8 0 -8"), ("angle", "90")],
                [("classname", "static_thing"), ("alpha", "0.5"), ("scale", "2"), ("colormod", "1 0.5 0")],
                [("classname", "static_thing"), ("alpha", "0.001")],
            ], settings: settings)
        #expect(level.signon.isEmpty)
        #expect(level.machine.entities.isFree(EntityID(2)))
        let states = level.staticEntities
        // The third static encodes as ENTALPHA_ZERO and is dropped, as vkQuake drops it.
        #expect(states.count == 2)
        #expect(states.first?.modelIndex == 3)
        #expect(states.first?.origin == SIMD3(8, 0, -8))
        #expect(states.first?.angles == SIMD3(0, 90, 0))
        #expect(states.first?.alpha == 0)
        #expect(states.first?.scale == 16)
        #expect(states.first?.colormod == SIMD3(repeating: 32))
        #expect(states.last?.alpha == 128)
        #expect(states.last?.scale == 32)
        #expect(states.last?.colormod == SIMD3(32, 16, 0))
    }

    @Test("A sign-on buffer starts when 512 more bytes would pass 31,500 (SV_ReserveSignonSpace)")
    func signonBuffers() throws {
        var builtins = LevelBuiltins(
            mapPath: "maps/test.bsp", submodelBounds: [], program: try SampleGame().program, resources: nil,
            consoleVariables: [:], recordsTrace: false, profile: .extended)
        builtins.signon.writeBytes(repeatElement(1, count: 30_988))
        builtins.reserveSignonSpace(512)
        #expect(builtins.signonBufferStarts == [0])
        builtins.signon.write(UInt8(2))
        builtins.reserveSignonSpace(512)
        #expect(builtins.signonBufferStarts == [0, 30_989])
        builtins.signon.writeBytes([3, 3])
        #expect(builtins.signonBuffers.map(\.count) == [30_989, 2])
        #expect(builtins.signonBuffers.last.map(Array.init) == [3, 3])
    }

    @Test("The extended profile appends vkQuake's engine fields after the progs' own (L02)")
    func engineFields() throws {
        let program = try SampleGame().program
        #expect(program.adapted(to: .classic).fieldDefinitions == program.fieldDefinitions)
        let extended = program.adapted(to: .extended)
        let added = extended.fieldDefinitions.dropFirst(program.fieldDefinitions.count)
        #expect(
            added.map(\.name) == [
                "alpha", "scale", "emiteffectnum", "traileffectnum", "tag_entity", "tag_index", "modelflags",
                "colormod", "colormod_x", "colormod_y", "colormod_z",
            ])
        #expect(extended.wordsPerEntity == program.wordsPerEntity + 10)
        #expect(extended.fieldDefinition(named: "colormod_y")?.offset == program.wordsPerEntity + 8)
        // A program that declares a field keeps its own definition.
        #expect(extended.adapted(to: .extended).fieldDefinitions == extended.fieldDefinitions)
    }

    @Test("The extended profile allows 32,000 entities; classic stops at 600")
    func entityCapacity() throws {
        let program = try SampleGame().program
        #expect(VirtualMachine(program: program).entities.capacity == 600)
        #expect(VirtualMachine(program: program, limits: .extended).entities.capacity == 32_000)
    }

    @Test("A model that was never precached fails, naming the spawn function")
    func unprecachedModel() throws {
        let error = #expect(throws: VirtualMachineError.self) {
            _ = try SampleGame().spawn([[("classname", "info_thing")]])
        }
        #expect(error?.function == "info_thing")
    }

    /// T3.5: the retail start map spawns exactly as the C reference does.
    @Test("Retail start map spawn", .tags(.retailData), .enabled(if: RetailData.isAvailable))
    func retailStart() throws {
        let assets = try RetailProgram.assets()
        var spawner = LevelSpawner(program: try RetailProgram.load(), resources: assets)
        spawner.recordsTrace = true
        let level = try spawner.spawn(try assets.map(named: "start"), named: "start")
        #expect(level.entities.count == 345)
        // 85 names each, after the empty entry C keeps at index 0.
        #expect(level.modelPrecache.dropFirst().count == 85)
        #expect(level.soundPrecache.dropFirst().count == 85)
        #expect(level.soundPrecache.first == "")
        #expect(level.entities.first?.className == "worldspawn")
        #expect(level.modelPrecache.prefix(3) == ["", "maps/start.bsp", "*1"])
        #expect(level.soundPrecache.suffix(2) == ["ambience/drip1.wav", "ambience/drone6.wav"])
        // Hashes of the traces the C reference writes, checked byte for byte by Reference/verify_spawn.py.
        #expect(
            Self.hash(SpawnTrace(level, includesFields: false))
                == "52a18733372ebf9c666e5849802a084a327b7b9766be095ba2608abdc94086f5")
        #expect(
            Self.hash(SpawnTrace(level, includesFields: true))
                == "deb25e277f7f4f6396d1307cef6712c9eb2185d834f06b16961705b192a68441")
    }

    private static func hash(_ trace: SpawnTrace) -> String {
        SHA256.hash(data: trace.bytes).map { String(format: "%02x", $0) }.joined()
    }
}
