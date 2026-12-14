// SPDX-License-Identifier: GPL-2.0-or-later
// What the campaign checkpoints read and do to a level, mirroring the C reference's `campaign` capture mode
// (Reference/capture.c), which reads `sv.edicts` and `pr_global_struct` and calls SV_LinkEdict directly.
import QuakeVM

extension GameServer {
    /// Returns the live entities with this `classname`, in edict order.
    ///
    /// The world is never included, and neither are free edicts.
    ///
    /// ```swift
    /// let found = ["trigger_secret", "item_sigil"].flatMap { server.entities(classNamed: $0) }
    /// ```
    ///
    /// - Parameter name: The class name to match exactly, such as `"trigger_secret"`.
    /// - Returns: The matching entities in increasing entity number.
    public func entities(classNamed name: String) -> [EntityID] {
        (1..<max(machine.entities.count, 1)).map(EntityID.init).filter {
            !machine.entities.isFree($0) && className(of: $0) == name
        }
    }

    /// Returns `true` if the edict is free; otherwise, `false`.
    ///
    /// A number past the allocated edicts counts as free.
    ///
    /// - Parameter entity: The entity to test.
    /// - Returns: Whether the edict is unused.
    public func isFree(_ entity: EntityID) -> Bool { machine.entities.isFree(entity) }

    /// Returns a number among the program's globals, such as `found_secrets` or `serverflags`.
    ///
    /// ```swift
    /// let secrets = server.globalNumber(named: "found_secrets")
    /// ```
    ///
    /// - Parameter name: The global's name in the QuakeC program.
    /// - Returns: The global's value; 0 when the program has no global of that name or it isn't a float.
    public func globalNumber(named name: String) -> Float {
        guard let definition = machine.program.globalDefinition(named: name),
            case .float(let value) = machine.globals.value(of: definition)
        else { return 0 }
        return value
    }

    /// Puts an entity at the centre of another's bounds and links it with `SV_LinkEdict(entity, true)`.
    ///
    /// The link makes the entity touch every trigger there: a secret, a rune or a level's exit.
    ///
    /// ```swift
    /// try server.move(EntityID(1), toCentreOf: target)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to move, usually the player.
    ///   - target: The entity whose absolute bounds give the place to move to.
    /// - Throws: `VirtualMachineError` when linking the entity or running a touch function fails.
    public mutating func move(_ entity: EntityID, toCentreOf target: EntityID) throws(VirtualMachineError) {
        let fields = runtime.fields
        let middle = machine.entities[target, fields.absoluteMinimum] + machine.entities[target, fields.absoluteMaximum]
        machine.entities[entity, fields.origin] = middle * 0.5
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.runtime.link(entity, touchingTriggers: true, machine: &server.machine)
        }
    }
}
