// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_phys.c (SV_Physics_Pusher, SV_PushMove). A pusher's clock is
// its own `ltime`, which only runs while it moves, so doors and platforms time their thinks by it.
import QuakeVM

extension ServerRuntime {
    /// Moves a door, platform or train, then thinks if its own clock reached the think time, as
    /// `SV_Physics_Pusher` does.
    ///
    /// The pusher moves for the frame time, or only up to its think time when that comes sooner, by
    /// its velocity. The think runs when the pusher's local time (`ltime`) has crossed `nextThink` during
    /// this move.
    ///
    /// ```swift
    /// try runtime.runPusher(pusher, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The pusher entity.
    ///   - machine: The virtual machine whose entities the move changes.
    /// - Throws: `VirtualMachineError.Fault` when a blocked or think function faults.
    mutating func runPusher(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let oldLocalTime = machine.entities[entity, fields.localTime]
        let thinkTime = machine.entities[entity, fields.nextThink]
        var moveTime: Float
        if Double(thinkTime) < Double(oldLocalTime) + frameTime {
            moveTime = max(thinkTime - oldLocalTime, 0)
        } else {
            moveTime = Float(frameTime)
        }
        if moveTime != 0 { try pushMove(entity, for: moveTime, machine: &machine) }
        guard thinkTime > oldLocalTime && thinkTime <= machine.entities[entity, fields.localTime] else { return }
        machine.entities[entity, fields.nextThink] = 0
        setTime(&machine)
        machine.globals[globals.selfEntity] = entity
        machine.globals[globals.other] = .world
        try run(machine.entities[entity, fields.think], machine: &machine)
    }

    /// Moves the pusher and everything riding it or in its way, as `SV_PushMove` does.
    ///
    /// A pusher with no velocity only advances its local time. Otherwise it moves by its velocity times
    /// `moveTime`, and each entity it carries or shoves is pushed after it. When something can't move out
    /// of the way, the pusher and every entity pushed so far go back, and the pusher's `blocked` function
    /// runs.
    ///
    /// - Parameters:
    ///   - pusher: The entity that pushes.
    ///   - moveTime: How long the pusher moves, in seconds.
    ///   - machine: The virtual machine whose entities the move changes.
    /// - Throws: `VirtualMachineError.Fault` when a touch or blocked function faults.
    private mutating func pushMove(_ pusher: EntityID, for moveTime: Float, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        let velocity = machine.entities[pusher, fields.velocity]
        if velocity == .zero {
            machine.entities[pusher, fields.localTime] += moveTime
            return
        }
        let move = velocity * moveTime
        let minimum = machine.entities[pusher, fields.absoluteMinimum] + move
        let maximum = machine.entities[pusher, fields.absoluteMaximum] + move
        let pusherOrigin = machine.entities[pusher, fields.origin]
        machine.entities[pusher, fields.origin] = pusherOrigin + move
        machine.entities[pusher, fields.localTime] += moveTime
        try link(pusher, touchingTriggers: false, machine: &machine)

        var moved: [(entity: EntityID, origin: SIMD3<Float>)] = []
        var index = 1
        while index < machine.entities.count {
            let check = EntityID(index)
            index += 1
            guard try isPushed(check, by: pusher, within: minimum, maximum, machine: machine) else { continue }
            if machine.entities.moveType(check, fields) != .walk {  // Remove the onground flag for non-players.
                var flags = machine.entities.flags(check, fields)
                flags.remove(.onGround)
                machine.entities.setFlags(flags, of: check, fields)
            }
            let checkOrigin = machine.entities[check, fields.origin]
            moved.append((check, checkOrigin))
            guard try pushBlocks(check, by: move, pusher: pusher, machine: &machine) else { continue }
            machine.entities[check, fields.origin] = checkOrigin
            try link(check, touchingTriggers: true, machine: &machine)
            try undoPush(pusher, to: pusherOrigin, for: moveTime, blockedBy: check, moved: moved, machine: &machine)
            return
        }
    }

    /// Moves `check` by the pusher's move, with the pusher out of the way, and returns whether it blocks the push.
    ///
    /// The pusher is made not solid while `check` moves. If `check` is then stuck, it blocks the push,
    /// except that an entity with no width (such as a removed missile) never blocks, and a
    /// `notSolid` or `trigger` entity (such as a corpse) is crushed flat to a point instead.
    ///
    /// - Parameters:
    ///   - check: The entity being pushed.
    ///   - move: The pusher's move, in world units.
    ///   - pusher: The entity that pushes.
    ///   - machine: The virtual machine whose entities the push changes.
    /// - Returns: `true` if `check` is stuck and the push must be undone; otherwise, `false`.
    /// - Throws: `VirtualMachineError.Fault` when a touch function faults.
    private mutating func pushBlocks(
        _ check: EntityID, by move: SIMD3<Float>, pusher: EntityID, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> Bool {
        machine.entities[pusher, fields.solid] = Float(SolidKind.notSolid.rawValue)
        _ = try pushEntity(check, by: move, machine: &machine)
        machine.entities[pusher, fields.solid] = Float(SolidKind.bsp.rawValue)
        guard try world.isStuck(check, in: machine.entities) else { return false }
        if machine.entities[check, fields.minimum].x == machine.entities[check, fields.maximum].x { return false }
        if [.notSolid, .trigger].contains(machine.entities.solid(check, fields)) {
            var minimumBounds = machine.entities[check, fields.minimum]
            minimumBounds.x = 0
            minimumBounds.y = 0
            machine.entities[check, fields.minimum] = minimumBounds
            machine.entities[check, fields.maximum] = minimumBounds
            return false
        }
        return true
    }

    /// Undoes a push that something blocked, as the failing half of `SV_PushMove` does.
    ///
    /// The pusher goes back to its old origin and local time, its `blocked` function runs (with `other`
    /// set to the blocking entity) and may hurt or gib it, and every entity already pushed goes back too.
    ///
    /// - Parameters:
    ///   - pusher: The entity that pushed.
    ///   - origin: The pusher's origin before the push.
    ///   - moveTime: How long the push lasted, in seconds, taken back off the pusher's local time.
    ///   - check: The entity that blocked the push.
    ///   - moved: Each entity pushed so far, with its origin before the push.
    ///   - machine: The virtual machine whose entities are restored.
    /// - Throws: `VirtualMachineError.Fault` when the blocked function faults.
    private mutating func undoPush(
        _ pusher: EntityID, to origin: SIMD3<Float>, for moveTime: Float, blockedBy check: EntityID,
        moved: [(entity: EntityID, origin: SIMD3<Float>)], machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        machine.entities[pusher, fields.origin] = origin
        try link(pusher, touchingTriggers: false, machine: &machine)
        machine.entities[pusher, fields.localTime] -= moveTime
        let blocked = machine.entities[pusher, fields.blocked]
        if !blocked.isNone {
            machine.globals[globals.selfEntity] = pusher
            machine.globals[globals.other] = check
            try run(blocked, machine: &machine)
        }
        for entry in moved {
            machine.entities[entry.entity, fields.origin] = entry.origin
            try link(entry.entity, touchingTriggers: false, machine: &machine)
        }
    }

    /// Returns `true` if the pusher carries or shoves `check`; otherwise, `false`.
    ///
    /// An entity is pushed when it stands on the pusher, or when the pusher's new bounds reach it and it is
    /// now stuck in the pusher. Free entities and those with the `push`, `none` or `noClip` move types are
    /// never pushed.
    ///
    /// - Parameters:
    ///   - check: The entity to test.
    ///   - pusher: The entity that pushes.
    ///   - minimum: The low corner of the pusher's bounds after its move, in world units.
    ///   - maximum: The high corner of the pusher's bounds after its move, in world units.
    ///   - machine: The virtual machine whose entities are tested.
    /// - Returns: Whether `check` moves with the pusher.
    /// - Throws: `VirtualMachineError.Fault` when the stuck test faults.
    private func isPushed(
        _ check: EntityID, by pusher: EntityID, within minimum: SIMD3<Float>, _ maximum: SIMD3<Float>,
        machine: VirtualMachine
    ) throws(VirtualMachineError.Fault) -> Bool {
        let entities = machine.entities
        guard !entities.isFree(check) else { return false }
        if [.push, MoveType.none, .noClip].contains(entities.moveType(check, fields)) { return false }
        if entities.flags(check, fields).contains(.onGround) && entities[check, fields.groundEntity] == pusher {
            return true
        }
        let checkMinimum = entities[check, fields.absoluteMinimum]
        let checkMaximum = entities[check, fields.absoluteMaximum]
        if any(checkMinimum .>= maximum) || any(checkMaximum .<= minimum) { return false }
        return try world.isStuck(check, in: entities)
    }
}
