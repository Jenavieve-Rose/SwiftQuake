// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM
import Testing

@Suite("Entity store")
struct EntityStoreTests {
    private static func machine() throws -> VirtualMachine {
        var builder = ProgramBuilder()
        for name in ["health", "frame", "nextthink", "modelindex"] { builder.field(name, .float) }
        builder.field("origin", .vector)
        builder.global("time", .float)
        return VirtualMachine(program: try builder.program(), clientSlots: 2)
    }

    @Test("The world and client slots exist from the start and are never handed out")
    func reservedSlots() throws {
        var machine = try Self.machine()
        #expect(machine.entities.count == 3)
        #expect(machine.entities.reservedCount == 3)
        #expect(try machine.spawnEntity() == EntityID(3))
    }

    @Test("Typed fields read back what was written")
    func typedFields() throws {
        var machine = try Self.machine()
        let health = try machine.program.field("health", as: Float.self)
        let origin = try machine.program.field("origin", as: SIMD3<Float>.self)
        let entity = try machine.spawnEntity()
        machine.entities[entity, health] = 75
        machine.entities[entity, origin] = SIMD3(1, 2, 3)
        #expect(machine.entities[entity, health] == 75)
        #expect(
            machine.entities.value(of: try #require(machine.program.fieldDefinition(named: "origin")), for: entity)
                == .vector(SIMD3(1, 2, 3)))
        #expect(machine.entities[EntityID(1), health] == 0)
    }

    @Test("Freeing resets the fields clients see and stamps the time")
    func freeing() throws {
        var machine = try Self.machine()
        let time = try machine.program.global("time", as: Float.self)
        let nextThink = try machine.program.field("nextthink", as: Float.self)
        let frame = try machine.program.field("frame", as: Float.self)
        let health = try machine.program.field("health", as: Float.self)
        let entity = try machine.spawnEntity()
        machine.entities[entity, frame] = 4
        machine.entities[entity, health] = 9
        machine.globals[time] = 7
        machine.freeEntity(entity)
        #expect(machine.entities.isFree(entity))
        #expect(machine.entities.freeTime(of: entity) == 7)
        #expect(machine.entities[entity, nextThink] == -1)
        #expect(machine.entities[entity, frame] == 0)
        // Fields clients never see are left as they were, as in C.
        #expect(machine.entities[entity, health] == 9)
    }

    @Test("A freed edict is reused at once in the first two seconds, otherwise after half a second")
    func reuseDelay() throws {
        var machine = try Self.machine()
        let time = try machine.program.global("time", as: Float.self)
        let early = try machine.spawnEntity()
        machine.globals[time] = 1
        machine.freeEntity(early)
        #expect(try machine.spawnEntity() == early)

        machine.globals[time] = 5
        machine.freeEntity(early)
        machine.globals[time] = 5.25
        let other = try machine.spawnEntity()
        #expect(other != early)
        machine.globals[time] = 5.75
        #expect(try machine.spawnEntity() == early)
    }

    @Test("Allocation stops at 600 edicts")
    func capacity() throws {
        var machine = try Self.machine()
        while machine.entities.count < EntityStore.capacity { _ = try machine.spawnEntity() }
        #expect(throws: VirtualMachineError.Fault.noFreeEntities) { try machine.spawnEntity() }
    }

    @Test("Invalid entity numbers are rejected")
    func validation() throws {
        let machine = try Self.machine()
        #expect(throws: VirtualMachineError.Fault.invalidEntity(3)) { try machine.entities.validated(EntityID(3)) }
        #expect(try machine.entities.validated(EntityID(2)) == EntityID(2))
    }
}
