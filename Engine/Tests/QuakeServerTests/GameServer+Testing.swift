// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM

@testable import QuakeServer

/// Direct access to a running level for builtin and physics tests.
extension GameServer {
    func entities(ofClass className: String) -> [EntityID] {
        (1..<machine.entities.count).map(EntityID.init).filter {
            !machine.entities.isFree($0) && self.className(of: $0) == className
        }
    }

    subscript<Value: ProgramValue>(entity: EntityID, field: KeyPath<ServerFields, EntityField<Value>>) -> Value {
        get { machine.entities[entity, runtime.fields[keyPath: field]] }
        set { machine.entities[entity, runtime.fields[keyPath: field]] = newValue }
    }

    func flags(of entity: EntityID) -> EntityFlags { machine.entities.flags(entity, runtime.fields) }

    mutating func setFlags(_ flags: EntityFlags, of entity: EntityID) {
        machine.entities.setFlags(flags, of: entity, runtime.fields)
    }

    /// Calls a builtin as QuakeC would, with `self` set and the arguments placed by `arguments`.
    mutating func call(
        _ builtin: Builtin, self entity: EntityID, arguments: (inout GlobalMemory) -> Void = { _ in }
    ) throws {
        machine.globals[runtime.globals.selfEntity] = entity
        arguments(&machine.globals)
        try runtime.call(builtin, machine: &machine)
    }

    /// `setorigin`: moves an entity and relinks it.
    mutating func place(_ entity: EntityID, at origin: SIMD3<Float>) throws {
        try call(.setOrigin, self: entity) { globals in
            globals.setArgument(0, to: entity)
            globals.setArgument(1, to: origin)
        }
    }

    mutating func relink(_ entity: EntityID) throws {
        try runtime.link(entity, touchingTriggers: false, machine: &machine)
    }

    func returned<Value: ProgramValue>(as type: Value.Type) -> Value { machine.globals.returnValue(as: type) }
}

extension GameServer {
    /// Spawns a monster-sized box: a stepping rider, or a fixed block when `isFixed`.
    mutating func spawnBox(at origin: SIMD3<Float>, isFixed: Bool = false) throws -> EntityID {
        let box = try machine.spawnEntity()
        self[box, \.moveType] = Float((isFixed ? MoveType.none : .step).rawValue)
        self[box, \.solid] = Float(SolidKind.boundingBox.rawValue)
        self[box, \.minimum] = SIMD3(-16, -16, -24)
        self[box, \.maximum] = SIMD3(16, 16, 40)
        self[box, \.size] = SIMD3(32, 32, 64)
        self[box, \.origin] = origin
        try relink(box)
        return box
    }

    func isStuck(_ entity: EntityID) throws -> Bool { try runtime.world.isStuck(entity, in: machine.entities) }

    /// One frame of `SV_Physics_Pusher` for `pusher`, at 60 frames a second.
    mutating func runPusher(_ pusher: EntityID) throws {
        runtime.frameTime = 1.0 / 60
        try runtime.runPusher(pusher, machine: &machine)
    }
}

extension GameServer {
    /// `SV_LinkEdict` with touches: runs every trigger the entity's bounds overlap.
    mutating func touchTriggers(of entity: EntityID) throws {
        try runtime.link(entity, touchingTriggers: true, machine: &machine)
    }
}
