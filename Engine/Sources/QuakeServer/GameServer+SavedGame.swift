// SPDX-License-Identifier: GPL-2.0-or-later
// Saving and loading a level follow id Software's WinQuake host_cmd.c (Host_Savegame_f,
// Host_Loadgame_f) and world.c (SV_LinkEdict, SV_UnlinkEdict).
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension GameServer {
    /// The reason a game can't be saved now, worded as `Host_Savegame_f` prints it, or `nil` when it can.
    ///
    /// Saving is refused while any connected player is dead.
    ///
    /// ```swift
    /// if let refusal = server.reasonSavingIsRefused { return refusal }
    /// ```
    ///
    /// - Complexity: O(n), where n is the number of client slots.
    public var reasonSavingIsRefused: String? {
        for (index, client) in runtime.clients.enumerated() where client.isActive {
            if machine.entities[EntityID(index + 1), runtime.fields.health] <= 0 {
                return "Can't savegame with a dead player\n"
            }
        }
        return nil
    }

    /// Returns the level as `Host_Savegame_f` writes it, with the comment the client made.
    ///
    /// The saved game holds the level's globals and every entity as text, the light style patterns, the
    /// first client's spawn parameters, the skill and the clock.
    ///
    /// ```swift
    /// let comment = SavedGame.comment(levelName: levelBytes, killedMonsters: kills, totalMonsters: total)
    /// try saves.write(server.savedGame(comment: comment).bytes, as: name)
    /// ```
    ///
    /// - Parameter comment: The comment line, from ``SavedGame/comment(levelName:killedMonsters:totalMonsters:)``.
    /// - Returns: The saved game.
    /// - Throws: `VirtualMachineError` when an entity or the globals can't be written as text.
    public func savedGame(comment: [UInt8]) throws(VirtualMachineError) -> SavedGame {
        do {
            return try makeSavedGame(comment: comment)
        } catch {
            throw VirtualMachineError(error)
        }
    }

    /// Returns the level as a saved game, leaving errors as `VirtualMachineError.Fault`.
    ///
    /// ``savedGame(comment:)`` wraps this to convert the error.
    ///
    /// - Parameter comment: The comment line.
    /// - Returns: The saved game.
    /// - Throws: `VirtualMachineError.Fault` when an entity or the globals can't be written as text.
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

    /// Loads a saved game into this freshly spawned level and returns the console messages it prints.
    ///
    /// This is the part of `Host_Loadgame_f` that follows `SV_SpawnServer`. The saved light styles,
    /// globals and edicts replace the fresh level's, and the level waits, paused, for its player to
    /// connect. Call it on a server made for the saved game's level.
    ///
    /// ```swift
    /// let saved = try SavedGame(bytes: bytes, file: name)
    /// output += try server.restore(saved, file: name)
    /// ```
    ///
    /// - Parameters:
    ///   - saved: The saved game to load.
    ///   - file: The save file's name, used in errors.
    /// - Returns: The messages for the console that loading the globals produced.
    /// - Throws: `MalformedDataError` when the entity text has no globals block or can't be parsed, and
    ///   `VirtualMachineError` when a global or entity can't be loaded.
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

    /// Returns the value of an expression that throws `VirtualMachineError.Fault`, throwing it as a
    /// `VirtualMachineError` instead.
    ///
    /// - Parameter body: The expression, evaluated once.
    /// - Returns: The expression's value.
    /// - Throws: `VirtualMachineError` wrapping the fault the expression threw.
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
