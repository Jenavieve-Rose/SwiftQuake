// SPDX-License-Identifier: GPL-2.0-or-later
// The load check of Reference/capture.c (`load`, then `save` at once), run on the Swift session so
// saves can be passed between the two engines.
import Foundation
import QuakeAssets

/// Loads a saved game into a fresh retail session and saves it again before any frame runs.
public enum ScriptedSave {
    /// Reads `input`, loads it, and writes the save to `output`. Returns the console text.
    public static func resave(assets: GameAssets, input: URL, output: URL) throws -> String {
        var session = try GameSession(assets: assets)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        session.saveDirectory = SaveDirectory(
            directory: output.deletingLastPathComponent(), importDirectory: input.deletingLastPathComponent())
        session.enqueue("load \(input.lastPathComponent)\nsave \(output.lastPathComponent)\n")
        var console = ""
        for _ in 0..<60 where !console.contains("done.\n") {
            console += session.advance(by: ScriptedPlay.frameDuration)?.consoleOutput ?? ""
            console += session.takeConsoleOutput()
            if let error = session.lastError { throw ScriptedPlay.ScriptError(error) }
        }
        guard console.contains("done.\n") else { throw ScriptedPlay.ScriptError("Save failed:\n\(console)") }
        return console
    }
}
