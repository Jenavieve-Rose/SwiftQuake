// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_user.c (SV_ReadClientMessage's command list) and host_cmd.c
// (Host_God_f, Host_Notarget_f, Host_Noclip_f, Host_Fly_f, Host_Name_f, Host_Color_f,
// Host_Kill_f, Host_Pause_f, Host_PreSpawn_f, Host_Begin_f, Host_Say_f, Host_Give_f) as run for a client.
import QuakeAssets
import QuakeCommands
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// The commands a client may run on the server, matched as case-insensitive prefixes in
    /// this order, as WinQuake does before it runs the line.
    private static let clientCommandPrefixes = [
        "status", "god", "notarget", "fly", "name", "noclip", "say", "say_team", "tell", "color", "kill", "pause",
        "spawn", "begin", "prespawn", "kick", "ping", "give", "ban",
    ]

    /// Runs one command line a client sent in a `clc_stringcmd` message.
    ///
    /// A line that doesn't start with an allowed command is ignored. `status`, `tell`, `kick`, `ping` and
    /// `ban` are allowed but not supported yet, so they do nothing.
    ///
    /// - Parameters:
    ///   - line: The command line, with its arguments.
    ///   - index: The client's slot number, counted from 0.
    ///   - machine: The virtual machine that holds the client's entity.
    /// - Throws: `VirtualMachineError.Fault` when a command that calls into the program fails.
    mutating func runClientCommand(_ line: String, from index: Int, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        let lowered = line.lowercased()
        guard Self.clientCommandPrefixes.contains(where: { lowered.hasPrefix($0) }) else { return }
        let words = CommandTokenizer.words(in: line)
        guard let name = words.first?.lowercased() else { return }
        currentPlayer = EntityID(index + 1)
        let arguments = Array(words.dropFirst())
        switch name {
        case "god": toggle(.godMode, named: "godmode", for: index, machine: &machine)
        case "notarget": toggle(.noTarget, named: "notarget", for: index, machine: &machine)
        case "noclip": toggleMoveType(.noClip, named: "noclip", for: index, machine: &machine)
        case "fly": toggleMoveType(.fly, named: "flymode", for: index, machine: &machine)
        case "name": rename(index, to: arguments, machine: &machine)
        case "color": recolor(index, arguments, machine: &machine)
        case "kill": try kill(index, machine: &machine)
        case "pause": try togglePause(index, machine: machine)
        case "prespawn": preSpawn(index)
        case "spawn": try spawnPlayer(index, machine: &machine)
        case "begin": if clients[index].isActive { clients[index].isSpawned = true }
        case "say", "say_team": try say(arguments, from: index, machine: machine)
        case "give": give(arguments, to: index, machine: &machine)
        default: break  // Status, tell, kick, ping and ban are not supported yet.
        }
    }

    /// Queues text to print on one client's console.
    ///
    /// This is WinQuake's `SV_ClientPrintf`. The text is added to the client's message as a
    /// `ServerCommand.print`.
    ///
    /// - Parameters:
    ///   - text: The text to print.
    ///   - index: The client's slot number, counted from 0.
    mutating func clientPrint(_ text: String, to index: Int) {
        clients[index].message.write(ServerCommand.print.rawValue)
        clients[index].message.writeString(bytes: NetworkMessage.bytes(of: text) ?? Array(text.utf8))
    }

    /// Turns an entity flag on or off for a client, and tells the client which.
    ///
    /// Does nothing in deathmatch, as `Host_God_f` and `Host_Notarget_f` do.
    ///
    /// - Parameters:
    ///   - flag: The flag to toggle.
    ///   - name: The word printed before ON or OFF.
    ///   - index: The client's slot number, counted from 0.
    ///   - machine: The virtual machine that holds the client's entity.
    private mutating func toggle(
        _ flag: EntityFlags, named name: String, for index: Int, machine: inout VirtualMachine
    ) {
        guard machine.globals[globals.deathmatch] == 0 else { return }
        let entity = EntityID(index + 1)
        var flags = machine.entities.flags(entity, fields)
        flags.formSymmetricDifference(flag)
        machine.entities.setFlags(flags, of: entity, fields)
        clientPrint("\(name) \(flags.contains(flag) ? "ON" : "OFF")\n", to: index)
    }

    /// Switches a client between a movement type and walking, and tells the client which.
    ///
    /// Does nothing in deathmatch, as `Host_Noclip_f` and `Host_Fly_f` do.
    ///
    /// - Parameters:
    ///   - moveType: The movement type to switch to, or to leave when it is already set.
    ///   - name: The word printed before ON or OFF.
    ///   - index: The client's slot number, counted from 0.
    ///   - machine: The virtual machine that holds the client's entity.
    private mutating func toggleMoveType(
        _ moveType: MoveType, named name: String, for index: Int, machine: inout VirtualMachine
    ) {
        guard machine.globals[globals.deathmatch] == 0 else { return }
        let entity = EntityID(index + 1)
        let isOn = machine.entities.moveType(entity, fields) != moveType
        machine.entities[entity, fields.moveType] = Float((isOn ? moveType : .walk).rawValue)
        clientPrint("\(name) \(isOn ? "ON" : "OFF")\n", to: index)
    }

    /// Renames a client, cutting the name to 15 characters and announcing it to everyone.
    ///
    /// This is WinQuake's `Host_Name_f` as run for a client. Without arguments it does nothing.
    ///
    /// - Parameters:
    ///   - index: The client's slot number, counted from 0.
    ///   - arguments: The words after the command; several are joined with spaces.
    ///   - machine: The virtual machine that stores the new name for the client's entity.
    private mutating func rename(_ index: Int, to arguments: [String], machine: inout VirtualMachine) {
        guard !arguments.isEmpty else { return }
        let requested = arguments.count == 1 ? arguments[0] : arguments.joined(separator: " ")
        let newName = String(decoding: Array((NetworkMessage.bytes(of: requested) ?? []).prefix(15)), as: UTF8.self)
        let oldName = clients[index].name
        if !oldName.isEmpty && oldName != "unconnected" && oldName != newName {
            print("\(oldName) renamed to \(newName)\n")
        }
        clients[index].name = newName
        machine.entities[EntityID(index + 1), fields.netName] = machine.strings.allocate(newName)
        reliableDatagram.write(ServerCommand.updateName.rawValue)
        reliableDatagram.write(UInt8(index))
        reliableDatagram.writeString(bytes: NetworkMessage.bytes(of: newName) ?? [])
    }

    /// Sets a client's shirt and trouser colours and announces them.
    ///
    /// This is WinQuake's `Host_Color_f` as run for a client. Each colour is clamped to 0 to 13, and the
    /// trousers pick the team (the colour plus 1). With one argument both colours are the same.
    ///
    /// - Parameters:
    ///   - index: The client's slot number, counted from 0.
    ///   - arguments: The shirt colour, then optionally the trouser colour.
    ///   - machine: The virtual machine that stores the team for the client's entity.
    private mutating func recolor(_ index: Int, _ arguments: [String], machine: inout VirtualMachine) {
        guard let first = arguments.first else { return }
        var top = QuakeNumber.leadingInteger(of: first)
        var bottom = arguments.count == 1 ? top : QuakeNumber.leadingInteger(of: arguments[1])
        top = min(top & 15, 13)
        bottom = min(bottom & 15, 13)
        clients[index].colors = top * 16 + bottom
        machine.entities[EntityID(index + 1), fields.team] = Float(bottom + 1)
        reliableDatagram.write(ServerCommand.updateColors.rawValue)
        reliableDatagram.write(UInt8(index))
        reliableDatagram.write(UInt8(truncatingIfNeeded: clients[index].colors))
    }

    /// Kills a client's player by calling the program's `ClientKill`, unless the player is already dead.
    ///
    /// This is WinQuake's `Host_Kill_f` as run for a client.
    ///
    /// - Parameters:
    ///   - index: The client's slot number, counted from 0.
    ///   - machine: The virtual machine that runs `ClientKill`.
    /// - Throws: `VirtualMachineError.Fault` when the program function fails.
    private mutating func kill(_ index: Int, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = EntityID(index + 1)
        guard machine.entities[entity, fields.health] > 0 else {
            return clientPrint("Can't suicide -- allready dead!\n", to: index)
        }
        setTime(&machine)
        machine.globals[globals.selfEntity] = entity
        try run(machine.globals[globals.clientKill], machine: &machine)
    }

    /// Pauses or unpauses the game for everyone, if the server allows clients to.
    ///
    /// This is WinQuake's `Host_Pause_f` as run for a client. It prints a refusal when `pausable` is off.
    ///
    /// - Parameters:
    ///   - index: The client's slot number, counted from 0.
    ///   - machine: The virtual machine that holds the client's name.
    /// - Throws: `VirtualMachineError.Fault` when the client's name isn't a valid string.
    private mutating func togglePause(_ index: Int, machine: VirtualMachine) throws(VirtualMachineError.Fault) {
        guard settings[.pausable] != 0 else { return clientPrint("Pause not allowed.\n", to: index) }
        isPaused.toggle()
        let name = try machine.strings.string(machine.entities[EntityID(index + 1), fields.netName])
        broadcastPrint("\(name) \(isPaused ? "paused" : "unpaused") the game\n")
        reliableDatagram.write(ServerCommand.setPause.rawValue)
        reliableDatagram.write(UInt8(isPaused ? 1 : 0))
    }

    /// Starts sending a client the level's static entities and baselines, which end with sign-on stage 2.
    ///
    /// This is `Host_PreSpawn_f` (`host_cmd.c`). A client that has already spawned is refused, with a message
    /// on the server's console.
    ///
    /// Under the classic profile the whole sign-on message is queued at once, as WinQuake does. Under the
    /// extended profile this only starts vkQuake's prespawn (ledger L04): ``continuePrespawn(_:)`` then sends
    /// the baselines, queued statics, ambient sounds and sign-on buffers over as many frames as they need.
    ///
    /// - Parameter index: The client's slot number, counted from 0.
    private mutating func preSpawn(_ index: Int) {
        guard !clients[index].isSpawned else { return print("prespawn not valid -- allready spawned\n") }
        if levelBuiltins.profile.follows(.signonStatics) {
            clients[index].prespawn = PrespawnProgress()
            clients[index].sendsSignon = true
            return
        }
        clients[index].message.writeBytes(levelBuiltins.signon.bytes)
        clients[index].message.write(ServerCommand.signOnNumber.rawValue)
        clients[index].message.write(UInt8(2))
        clients[index].sendsSignon = true
    }

    /// Broadcasts `name: text` to every spawned client.
    ///
    /// This is WinQuake's `Host_Say_f`. Without arguments it does nothing.
    ///
    /// - Parameters:
    ///   - arguments: The words to say; they are joined with spaces.
    ///   - index: The slot number of the client who is speaking, counted from 0.
    ///   - machine: The virtual machine, which this command doesn't use.
    /// - Throws: Never in practice; the signature matches the other commands that call into the program.
    private mutating func say(_ arguments: [String], from index: Int, machine: VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        guard !arguments.isEmpty else { return }
        broadcastPrint("\u{1}\(clients[index].name): \(arguments.joined(separator: " "))\n")
    }

    /// Gives a client weapons, ammunition or health, outside deathmatch.
    ///
    /// This is WinQuake's `Host_Give_f` as run for a client. A digit names a weapon, `h` sets health, and
    /// another letter sets an ammunition count. The mission packs add their weapons (`6a`, `9` and `0` in
    /// *Hipnotic*) and keep *Rogue*'s two kinds of each ammunition.
    ///
    /// - Parameters:
    ///   - arguments: The item, then the amount for health and ammunition.
    ///   - index: The client's slot number, counted from 0.
    ///   - machine: The virtual machine that holds the client's entity.
    private func give(_ arguments: [String], to index: Int, machine: inout VirtualMachine) {
        guard machine.globals[globals.deathmatch] == 0, let item = arguments.first?.utf8, let first = item.first
        else { return }
        let amount = Float(QuakeNumber.leadingInteger(of: arguments.count > 1 ? arguments[1] : ""))
        let player = EntityID(index + 1)
        if (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(first) {
            let bits = Self.weaponBits(Array(item), missionPack: missionPack)
            let items = machine.entities[player, fields.items].truncatedToInt32
            machine.entities[player, fields.items] = Float(items | bits)
        } else if first == UInt8(ascii: "h") {
            machine.entities[player, fields.health] = amount
        } else {
            giveAmmunition(first, amount: amount, to: player, machine: &machine)
        }
    }

    /// Returns the item bits that `give <digit>` adds.
    ///
    /// The bits are `IT_SHOTGUN << (digit - 2)`, plus *Hipnotic*'s own weapons.
    ///
    /// ```swift
    /// let bits = ServerRuntime.weaponBits(Array("3".utf8), missionPack: nil)  // 2
    /// ```
    ///
    /// - Parameters:
    ///   - item: The characters of the item argument; the first is a digit.
    ///   - missionPack: The mission pack that is running, or `nil` for the original game.
    /// - Returns: The bits to add to the player's `items`, or 0 for a digit below 2.
    static func weaponBits(_ item: [UInt8], missionPack: MissionPack?) -> Int32 {
        let digit = Int32(item[0]) - Int32(UInt8(ascii: "0"))
        if missionPack == .hipnotic {
            switch digit {
            case 6: return item.count > 1 && item[1] == UInt8(ascii: "a") ? 1 << 16 : 16
            case 9: return 1 << 23
            case 0: return 1 << 7
            default: break
            }
        }
        return digit >= 2 ? 1 << (digit - 2) : 0
    }

    /// The ammunition letters: the count every game has, and *Rogue*'s own fields.
    ///
    /// Rogue keeps a plain and a powered count of each kind, and copies the new count into the shared one
    /// only when the weapon in hand (`weapon`, above `IT_LIGHTNING` for the powered weapons) uses that kind.
    private static let ammunition:
        [UInt8: (shared: any KeyPath<ServerFields, ServerFields.Number> & Sendable, rogue: String, powered: Bool)] = [
            UInt8(ascii: "s"): (\.shells, "ammo_shells1", false), UInt8(ascii: "n"): (\.nails, "ammo_nails1", false),
            UInt8(ascii: "r"): (\.rockets, "ammo_rockets1", false), UInt8(ascii: "c"): (\.cells, "ammo_cells1", false),
            UInt8(ascii: "l"): (\.nails, "ammo_lava_nails", true),
            UInt8(ascii: "m"): (\.rockets, "ammo_multi_rockets", true),
            UInt8(ascii: "p"): (\.cells, "ammo_plasma", true),
        ]

    /// Sets one ammunition count for a player.
    ///
    /// Outside *Rogue* only the plain kinds change. In *Rogue* the kind's own field is set too, and the
    /// shared count follows it when the weapon in hand uses that kind.
    ///
    /// - Parameters:
    ///   - letter: The ammunition letter from the `give` command.
    ///   - amount: The new count.
    ///   - player: The player's entity.
    ///   - machine: The virtual machine that holds the entity and the program's field definitions.
    private func giveAmmunition(_ letter: UInt8, amount: Float, to player: EntityID, machine: inout VirtualMachine) {
        guard let kind = Self.ammunition[letter] else { return }
        let shared = fields[keyPath: kind.shared]
        guard missionPack == .rogue else {
            if !kind.powered { machine.entities[player, shared] = amount }
            return
        }
        // GetEdictFieldValue: a progs without the field gives nothing, except shells, which are always set.
        if let field: ServerFields.Number = try? machine.program.field(kind.rogue) {
            machine.entities[player, field] = amount
            let lightning: Float = 64
            let inHand = machine.entities[player, fields.weapon]
            if letter != UInt8(ascii: "s"), kind.powered == (inHand > lightning) {
                machine.entities[player, shared] = amount
            }
        }
        if letter == UInt8(ascii: "s") { machine.entities[player, shared] = amount }
    }
}
