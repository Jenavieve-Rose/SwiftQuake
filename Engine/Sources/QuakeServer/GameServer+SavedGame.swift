// SPDX-License-Identifier: GPL-2.0-or-later
// Saving and loading a level follow id Software's WinQuake host_cmd.c (Host_Savegame_f,
// Host_Loadgame_f) and world.c (SV_LinkEdict, SV_UnlinkEdict).
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension GameServer {
    /// Why a game cannot be saved now, as Host_Savegame_f prints it, or `nil` when it can.
    public var reasonSavingIsRefused: String? {
        for (index, client) in runtime.clients.enumerated() where client.isActive {
            if machine.entities[EntityID(index + 1), runtime.fields.health] <= 0 {
                return "Can't savegame with a dead player\n"
            }
        }
        return nil
    }

    /// The level as Host_Savegame_f writes it, with the comment the client made.
    public func savedGame(comment: [UInt8]) throws(VirtualMachineError) -> SavedGame {
        do {
            return try makeSavedGame(comment: comment)
        } catch {
            throw VirtualMachineError(error)
        }
    }

    private func makeSavedGame(comment: [UInt8]) throws(VirtualMachineError.Fault) -> SavedGame {
        var entityText = try machine.savedGlobalsText()
        for entity in machine.entities.ids { entityText += try machine.savedText(of: entity) }
        var styles: [[UInt8]] = []
        for style in 0..<SavedGame.lightStyleCount {
            if let pattern = runtime.levelBuiltins.lightStyles[style] {
                styles.append(Array(try machine.strings.bytes(of: pattern)))
            } else {
                styles.append(SavedGame.defaultLightStyle)
            }
        }
        return SavedGame(
            comment: comment, spawnParameters: runtime.clients[0].spawnParameters, skill: runtime.skill,
            levelName: levelName, time: runtime.time, lightStyles: styles, entityText: entityText)
    }

    /// Host_Loadgame_f after SV_SpawnServer: the saved light styles, globals and edicts replace the fresh
    /// level's, and the level waits, paused, for its player to connect. Returns the console messages.
    public mutating func restore(_ saved: SavedGame, file: String) throws -> String {
        runtime.isPaused = true
        runtime.isLoadedGame = true
        for (style, pattern) in saved.lightStyles.prefix(LevelBuiltins.maximumLightStyles).enumerated() {
            runtime.levelBuiltins.setLightStyle(style, to: machine.strings.allocate(bytes: pattern))
        }
        let blocks = try BSPMap.Entity.blocks(in: saved.entityText, file: file)
        guard let globals = blocks.first else {
            throw MalformedDataError(file: file, section: "globals", offset: 0, reason: "missing globals")
        }
        let messages = try lift(machine.loadGlobals(globals))
        let edicts = blocks.dropFirst()
        try lift(machine.setEntityCount(max(edicts.count, machine.entities.count)))
        for (number, block) in edicts.enumerated() {
            let entity = EntityID(number)
            try lift(machine.loadEntity(block, into: entity))
            if machine.entities.isFree(entity) {
                runtime.world.unlink(entity)
            } else {
                try lift(runtime.link(entity, touchingTriggers: false, machine: &machine))
            }
        }
        // WinQuake leaves edicts past the saved count linked in the world; they are dropped here instead.
        for number in edicts.count..<machine.entities.count { runtime.world.unlink(EntityID(number)) }
        try lift(machine.setEntityCount(edicts.count))
        runtime.time = saved.time
        runtime.clients[0].spawnParameters = saved.spawnParameters
        return messages
    }

    private func lift<Result>(_ body: @autoclosure () throws(VirtualMachineError.Fault) -> Result)
        throws(VirtualMachineError)
        -> Result
    {
        do {
            return try body()
        } catch {
            throw VirtualMachineError(error)
        }
    }
}
