// SPDX-License-Identifier: GPL-2.0-or-later
// What the campaign checkpoints read and do to a level, mirroring the C reference's `campaign` capture mode
// (Reference/capture.c), which reads `sv.edicts` and `pr_global_struct` and calls SV_LinkEdict directly.
import QuakeVM

extension GameServer {
    /// The live entities with this `classname`, in edict order.
    public func entities(classNamed name: String) -> [EntityID] {
        (1..<max(machine.entities.count, 1)).map(EntityID.init).filter {
            !machine.entities.isFree($0) && className(of: $0) == name
        }
    }

    public func isFree(_ entity: EntityID) -> Bool { machine.entities.isFree(entity) }

    /// A number among the program's globals, such as `found_secrets` or `serverflags`; 0 when it has none.
    public func globalNumber(named name: String) -> Float {
        guard let definition = machine.program.globalDefinition(named: name),
            case .float(let value) = machine.globals.value(of: definition)
        else { return 0 }
        return value
    }

    /// Puts an entity at the centre of another's bounds and links it with `SV_LinkEdict(entity, true)`, so it
    /// touches every trigger there: a secret, a rune or a level's exit.
    public mutating func move(_ entity: EntityID, toCentreOf target: EntityID) throws(VirtualMachineError) {
        let fields = runtime.fields
        let middle = machine.entities[target, fields.absoluteMinimum] + machine.entities[target, fields.absoluteMaximum]
        machine.entities[entity, fields.origin] = middle * 0.5
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.runtime.link(entity, touchingTriggers: true, machine: &server.machine)
        }
    }
}
