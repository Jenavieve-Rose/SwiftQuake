// SPDX-License-Identifier: GPL-2.0-or-later
// Dispatch follows id Software's WinQuake pr_cmds.c (pr_builtin[]). The spawn-time builtins live in
// QuakeVM's LevelBuiltins; this adds linking, collision queries and messages to clients.
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Runs one builtin function that a progs program called.
    ///
    /// Builtins that move or link an entity, trace, aim or change the level are handled here; the rest go
    /// to the message builtins and then to `LevelBuiltins`. Dispatch follows WinQuake's `pr_builtin`
    /// table in `pr_cmds.c`.
    ///
    /// - Parameters:
    ///   - builtin: The builtin that was called.
    ///   - machine: The virtual machine whose globals hold the call's arguments and take its return value.
    /// - Throws: `VirtualMachineError.Fault` when an argument is invalid or the builtin fails.
    mutating func call(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        levelBuiltins.recordCall(builtin)
        switch builtin {
        case .setOrigin, .setModel, .setSize:
            let entity = try machine.entities.validated(machine.globals.argument(0))
            try levelBuiltins.perform(builtin, machine: &machine)
            try link(entity, touchingTriggers: false, machine: &machine)
        case .precacheModel, .precacheModel2:
            try levelBuiltins.perform(builtin, machine: &machine)
            world.addBrushModels(levelBuiltins.brushModels)
        case .remove:
            world.unlink(try machine.entities.validated(machine.globals.argument(0)))
            try machine.performOwnBuiltin(builtin)
        case .makeStatic:
            let entity = try machine.entities.validated(machine.globals.argument(0))
            try levelBuiltins.perform(builtin, machine: &machine)
            world.unlink(entity)
        case .lightStyle: try lightStyle(machine: &machine)
        case .setConsoleVariable: try setConsoleVariable(machine: &machine)
        case .traceLine: try traceLine(machine: &machine)
        case .checkClient: try checkClient(machine: &machine)
        case .walkMove: try performWalkMove(machine: &machine)
        case .dropToFloor: try dropToFloor(machine: &machine)
        case .checkBottom:
            let entity = try machine.entities.validated(machine.globals.argument(0))
            machine.globals.setReturnValue(try hasGroundBelow(entity, machine: machine) ? Float(1) : 0)
        case .pointContents:
            let contents = world.pointContents(at: machine.globals.argument(0))
            machine.globals.setReturnValue(Float(contents.rawValue))
        case .aim: try aim(machine: &machine)
        case .moveToGoal: try moveToGoal(machine: &machine)
        default: try callMessageBuiltin(builtin, machine: &machine)
        }
    }

    /// Passes a store the program made to `LevelBuiltins`.
    ///
    /// Pointer stores go to the reference trace while a level spawns with recording on.
    ///
    /// - Parameters:
    ///   - opcode: The store instruction that ran.
    ///   - entity: The entity whose field was written.
    ///   - fieldOffset: The offset of the field in the entity, in words.
    ///   - machine: The virtual machine that ran the store.
    mutating func didStore(_ opcode: Opcode, entity: EntityID, fieldOffset: Int, machine: VirtualMachine) {
        levelBuiltins.didStore(opcode, entity: entity, fieldOffset: fieldOffset, machine: machine)
    }

    /// Runs the builtins that write to clients or the host, then everything `LevelBuiltins` runs.
    ///
    /// - Parameters:
    ///   - builtin: The builtin that was called.
    ///   - machine: The virtual machine whose globals hold the call's arguments and take its return value.
    /// - Throws: `VirtualMachineError.Fault` when an argument is invalid or the builtin fails.
    private mutating func callMessageBuiltin(
        _ builtin: Builtin, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        switch builtin {
        case .sound: try sound(machine: &machine)
        case .broadcastPrint: try broadcastPrint(machine: machine)
        case .clientPrint: try clientPrint(command: .print, machine: &machine)
        case .centerPrint: try clientPrint(command: .centerPrint, machine: &machine)
        case .stuffCommand: try stuffCommand(machine: &machine)
        case .localCommand: hostCommands += try machine.strings.string(machine.globals.argument(0))
        case .particle: particle(machine: machine)
        case .writeByte, .writeChar, .writeShort, .writeLong, .writeCoordinate, .writeAngle, .writeString,
            .writeEntity:
            try write(builtin, machine: &machine)
        case .setSpawnParameters: try setSpawnParameters(machine: &machine)
        case .changeLevel:
            guard !isChangeLevelIssued else { return }
            isChangeLevelIssued = true
            hostCommands += "changelevel \(try machine.strings.string(machine.globals.argument(0)))\n"
        case .findRadius: try findRadius(machine: &machine)
        case .entityPrint, .coreDump: break  // Debugging dumps print to the console only.
        default: try levelBuiltins.perform(builtin, machine: &machine)
        }
    }

    /// Records a light style and, once the level runs, sends it to every client.
    ///
    /// This is WinQuake's `PF_lightstyle` (`pr_cmds.c`). Clients that are active or spawned get a
    /// `ServerCommand.lightStyle` message with the style number and its pattern.
    ///
    /// - Parameter machine: The virtual machine whose arguments are the style number and its pattern string.
    /// - Throws: `VirtualMachineError.Fault` when the pattern isn't a valid string.
    private mutating func lightStyle(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        try levelBuiltins.perform(.lightStyle, machine: &machine)
        guard machine.isLevelActive else { return }
        let style = machine.globals.argument(0, as: Float.self).truncatedToInt32
        let pattern = try machine.strings.bytes(of: machine.globals.argument(1))
        for index in clients.indices where clients[index].isActive || clients[index].isSpawned {
            clients[index].message.write(ServerCommand.lightStyle.rawValue)
            clients[index].message.write(UInt8(truncatingIfNeeded: style))
            clients[index].message.writeString(bytes: pattern)
        }
    }

    /// Sets a console variable for the `cvar_set` builtin.
    ///
    /// This is WinQuake's `PF_cvar_set` through `Cvar_Set`: only registered variables change, and a change
    /// to a variable players care about is announced to them. An unknown name prints a message and changes
    /// nothing.
    ///
    /// - Parameter machine: The virtual machine whose arguments are the variable's name and new value.
    /// - Throws: `VirtualMachineError.Fault` when either argument isn't a valid string.
    private mutating func setConsoleVariable(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let name = try machine.strings.string(machine.globals.argument(0))
        let value = try machine.strings.string(machine.globals.argument(1))
        guard let old = levelBuiltins.consoleVariables[name] else {
            return print("Cvar_Set: variable \(name) not found\n")
        }
        levelBuiltins.consoleVariables[name] = value
        settings = ServerSettings(levelBuiltins.consoleVariables)
        if ServerVariable(rawValue: name)?.isAnnounced == true, old != value, isActive {
            broadcastPrint("\"\(name)\" changed to \"\(value)\"\n")
        }
    }
}
