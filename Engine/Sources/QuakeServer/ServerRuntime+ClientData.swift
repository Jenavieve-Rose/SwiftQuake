// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_WriteClientdataToMessage), sv_user.c
// (SV_SetIdealPitch) and host_cmd.c (Host_Spawn_f).
import Foundation
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Sets a player's ideal pitch so that the view looks up or down a slope ahead.
    ///
    /// This is WinQuake's `SV_SetIdealPitch` (`sv_user.c`). It does nothing unless the player is on the
    /// ground. Six traces down in front of the player must all hit ground, and the heights they find must
    /// change in one even direction for the pitch to change. A flat floor sets the ideal pitch to 0.
    ///
    /// - Parameters:
    ///   - entity: The player's entity.
    ///   - machine: The virtual machine that holds the entity and receives the ideal pitch.
    /// - Throws: `VirtualMachineError.Fault` when a trace fails.
    mutating func setIdealPitch(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        guard machine.entities.flags(entity, fields).contains(.onGround) else { return }
        let origin = machine.entities[entity, fields.origin]
        let yaw = Float(Double(machine.entities[entity, fields.angles].y) * Double.pi * 2 / 360)
        let sine = Float(sin(Double(yaw)))
        let cosine = Float(cos(Double(yaw)))
        var heights: [Float] = []
        for step in 0..<6 {
            let distance = Float(step + 3)
            let top = SIMD3(
                origin.x + cosine * distance * 12, origin.y + sine * distance * 12,
                origin.z + machine.entities[entity, fields.viewOffset].z)
            let bottom = SIMD3(top.x, top.y, top.z - 160)
            let trace = try world.move(
                from: top, minimum: .zero, maximum: .zero, to: bottom, kind: .noMonsters, passing: entity,
                in: machine.entities)
            if trace.allSolid || trace.fraction == 1 { return }  // Looking at a wall, or a drop.
            heights.append(top.z + trace.fraction * (bottom.z - top.z))
        }
        // C stores each difference in an `int`, so steps under a unit count as level.
        var direction: Int32 = 0
        var steps = 0
        for index in 1..<heights.count {
            let step = (heights[index] - heights[index - 1]).truncatedToInt32
            if step == 0 { continue }
            if direction != 0 && step != direction { return }  // Mixed changes.
            steps += 1
            direction = step
        }
        if direction == 0 {
            machine.entities[entity, fields.idealPitch] = 0
            return
        }
        if steps < 2 { return }
        machine.entities[entity, fields.idealPitch] = Float(-direction) * settings[.idealPitchScale]
    }

    /// Returns which optional parts of `svc_clientdata` a player needs.
    ///
    /// Items and weapon are always sent; the others are set only when their field differs from the default.
    ///
    /// - Parameters:
    ///   - entity: The player's entity.
    ///   - entities: The entity store to read the player's fields from.
    /// - Returns: The flags that go in the message's first word.
    private func clientDataFlags(of entity: EntityID, in entities: EntityStore) -> ClientDataFlags {
        var bits: ClientDataFlags = [.items, .weapon]
        if entities[entity, fields.viewOffset].z != QuakeProtocol.defaultViewHeight { bits.insert(.viewHeight) }
        if entities[entity, fields.idealPitch] != 0 { bits.insert(.idealPitch) }
        if entities.flags(entity, fields).contains(.onGround) { bits.insert(.onGround) }
        if entities[entity, fields.waterLevel] >= 2 { bits.insert(.inWater) }
        let punch = entities[entity, fields.punchAngle]
        let velocity = entities[entity, fields.velocity]
        for axis in 0..<3 {
            if punch[axis] != 0 { bits.insert(ClientDataFlags.punchAxes[axis]) }
            if velocity[axis] != 0 { bits.insert(ClientDataFlags.velocityAxes[axis]) }
        }
        if entities[entity, fields.weaponFrame] != 0 { bits.insert(.weaponFrame) }
        if entities[entity, fields.armorValue] != 0 { bits.insert(.armor) }
        return bits
    }

    /// Writes a player's status into a message for its client.
    ///
    /// This is WinQuake's `SV_WriteClientdataToMessage` (`sv_main.c`). It writes any damage the player took
    /// (and clears it), a forced view angle (and clears the request), then a `svc_clientdata` with the
    /// view height, items, punch, velocity, armour, weapon, health and ammunition.
    ///
    /// A weapon model past the client's model limit is sent as 0, no model, as vkQuake does, because the
    /// client can't name it. The classic limits have no model limit, so WinQuake's behaviour is unchanged.
    ///
    /// ```swift
    /// try writeClientData(entity, to: &message, limits: clients[index].limits, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The player's entity.
    ///   - message: The message to append to.
    ///   - limits: What the client can take; only the model limit is used.
    ///   - machine: The virtual machine that holds the entity and its string table.
    /// - Throws: `VirtualMachineError.Fault` when the ideal pitch trace or the weapon model name fails.
    mutating func writeClientData(
        _ entity: EntityID, to message: inout NetworkMessageWriter, limits: ClientLimits = .classic,
        machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        if machine.entities[entity, fields.damageTaken] != 0 || machine.entities[entity, fields.damageSaved] != 0 {
            writeDamage(entity, to: &message, entities: &machine.entities)
        }
        // Send a fixangle; a teleport or respawn turns the view.
        try setIdealPitch(entity, machine: &machine)
        let entities = machine.entities
        if entities[entity, fields.fixAngle] != 0 {
            message.write(ServerCommand.setAngle.rawValue)
            for axis in 0..<3 { message.writeAngle(converting: entities[entity, fields.angles][axis]) }
            machine.entities[entity, fields.fixAngle] = 0
        }
        let bits = clientDataFlags(of: entity, in: entities)
        let punch = entities[entity, fields.punchAngle]
        let velocity = entities[entity, fields.velocity]
        message.write(ServerCommand.clientData.rawValue)
        message.write(Int16(truncatingIfNeeded: bits.rawValue))
        func char(_ value: Float) { message.write(Int8(truncatingIfNeeded: value.truncatedToInt32)) }
        func byte(_ value: Float) { message.write(UInt8(truncatingIfNeeded: value.truncatedToInt32)) }
        if bits.contains(.viewHeight) { char(entities[entity, fields.viewOffset].z) }
        if bits.contains(.idealPitch) { char(entities[entity, fields.idealPitch]) }
        for axis in 0..<3 {
            if bits.contains(ClientDataFlags.punchAxes[axis]) { char(punch[axis]) }
            if bits.contains(ClientDataFlags.velocityAxes[axis]) { char(velocity[axis] / 16) }
        }
        message.write(items(of: entity, machine: machine))
        if bits.contains(.weaponFrame) { byte(entities[entity, fields.weaponFrame]) }
        if bits.contains(.armor) { byte(entities[entity, fields.armorValue]) }
        let weaponModel = try machine.strings.string(entities[entity, fields.weaponModel])
        // vkQuake sends no weapon model a client cannot name.
        let weaponIndex = try modelIndex(of: weaponModel)
        message.write(UInt8(truncatingIfNeeded: weaponIndex < limits.models ? weaponIndex : 0))
        message.write(Int16(truncatingIfNeeded: entities[entity, fields.health].truncatedToInt32))
        for ammunition in [fields.currentAmmo, fields.shells, fields.nails, fields.rockets, fields.cells] {
            byte(entities[entity, ammunition])
        }
        let weapon = entities[entity, fields.weapon]
        if missionPack == nil {
            byte(weapon)  // `standard_quake`: the weapon's item bit.
        } else if let bit = (0..<32).first(where: { weapon.truncatedToInt32 & (1 << $0) != 0 }) {
            // The packs' weapons sit above bit 7, so the bit's number is sent instead. With no weapon bit set,
            // WinQuake writes nothing here at all.
            message.write(UInt8(bit))
        }
    }

    /// Returns the items word for a player.
    ///
    /// It holds the item bits, with the episode runes from `serverflags` in the top four bits, or the
    /// mission packs' `items2` from bit 23.
    ///
    /// - Parameters:
    ///   - entity: The player's entity.
    ///   - machine: The virtual machine that holds the entity and the globals.
    /// - Returns: The word to send as the player's items.
    private func items(of entity: EntityID, machine: VirtualMachine) -> Int32 {
        let items = machine.entities[entity, fields.items].truncatedToInt32
        if let items2 = fields.items2 {
            return items | machine.entities[entity, items2].truncatedToInt32 << 23
        }
        return items | machine.globals[globals.serverFlags].truncatedToInt32 << 28
    }

    /// Writes an `svc_damage` message: how much armour and health a hit took, and where it came from.
    ///
    /// The damage fields are reset to 0 afterwards. The source position is the middle of the inflicting
    /// entity's bounding box.
    ///
    /// - Parameters:
    ///   - entity: The player that was hit.
    ///   - message: The message to append to.
    ///   - entities: The entity store, which has the player's damage fields cleared.
    private func writeDamage(_ entity: EntityID, to message: inout NetworkMessageWriter, entities: inout EntityStore) {
        let inflictor = entities[entity, fields.damageInflictor]
        message.write(ServerCommand.damage.rawValue)
        message.write(UInt8(truncatingIfNeeded: entities[entity, fields.damageSaved].truncatedToInt32))
        message.write(UInt8(truncatingIfNeeded: entities[entity, fields.damageTaken].truncatedToInt32))
        let origin = entities[inflictor, fields.origin]
        let middle = entities[inflictor, fields.minimum] + entities[inflictor, fields.maximum]
        for axis in 0..<3 {
            message.writeCoordinate(converting: Float(Double(origin[axis]) + 0.5 * Double(middle[axis])))
        }
        entities[entity, fields.damageTaken] = 0
        entities[entity, fields.damageSaved] = 0
    }
}
