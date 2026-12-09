// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake host_cmd.c (Host_SavegameComment, Host_Savegame_f, Host_Loadgame_f).
import Foundation
import QuakeClient
import QuakeCommands
import QuakeFoundation
import QuakeServer
import QuakeVM

extension LocalGame {
    /// `Host_Savegame_f`.
    mutating func save(_ command: ConsoleCommand) -> String {
        guard let server else { return "Not playing a local game.\n" }
        guard server.maximumClients == 1 else { return "Can't save multiplayer games.\n" }
        guard !client.isAtIntermission else { return "Can't save in intermission.\n" }
        guard command.arguments.count == 1 else { return "save <savename> : save a game\n" }
        let name = command.arguments[0]
        guard SaveDirectory.isAllowed(name) else { return "Relative pathnames are not allowed.\n" }
        if let refusal = server.reasonSavingIsRefused { return refusal }
        guard let saves else { return "ERROR: couldn't open.\n" }
        var output = "Saving game to \(saves.displayPath(for: name))...\n"
        let comment = SavedGame.comment(
            levelName: NetworkMessage.bytes(of: client.world?.levelName ?? "") ?? [],
            killedMonsters: client.stats[.monsters], totalMonsters: client.stats[.totalMonsters])
        do {
            try saves.write(server.savedGame(comment: comment).bytes, as: name)
        } catch let error as VirtualMachineError {
            fail(error.description)
            return output
        } catch {
            return output + "ERROR: couldn't open.\n"
        }
        output += "done.\n"
        return output
    }

    /// `Host_Loadgame_f`: the level spawns at the saved skill, the saved state replaces it, and the
    /// client connects; the level stays paused until the player is back in.
    mutating func load(_ command: ConsoleCommand, variables: inout ConsoleVariables) -> String {
        guard command.arguments.count == 1 else { return "load <savename> : load a game\n" }
        let name = command.arguments[0]
        var output = "Loading game from \(saves?.displayPath(for: name) ?? name)...\n"
        guard SaveDirectory.isAllowed(name), let bytes = saves?.read(name) else {
            return output + "ERROR: couldn't open.\n"
        }
        if let header = try? SavedGameHeader(bytes: bytes), header.version != SavedGame.version {
            return output + "Savegame is version \(header.version), not \(SavedGame.version)\n"
        }
        let saved: SavedGame
        do {
            saved = try SavedGame(bytes: bytes, file: name)
        } catch {
            return output + "\(error)\n"
        }
        variables.set("skill", to: String(format: "%f", Double(saved.skill)))
        disconnect()  // `CL_Disconnect_f`.
        isMenuOpen = false
        output += spawn(saved.levelName, variables: &variables)
        guard server != nil else { return output + "Couldn't load map\n" }
        do {
            output += try server?.restore(saved, file: name) ?? ""
        } catch {
            server = nil
            fail("Host_Loadgame_f \(name): \(error)")
            return output
        }
        connectLocally(spawnParameters: "", variables: variables)
        return output
    }
}
