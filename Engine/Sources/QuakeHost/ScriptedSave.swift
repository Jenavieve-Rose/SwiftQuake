// SPDX-License-Identifier: GPL-2.0-or-later
// The load check of Reference/capture.c (`load`, then `save` at once), run on the Swift session so
// saves can be passed between the two engines.
import Foundation
import QuakeAssets

/// Loads a saved game into a fresh retail session and saves it again before any frame runs.
///
/// This is the load check of `Reference/capture.c` (`load`, then `save` at once), run on the Swift
/// session so that saves can be passed between the two engines and compared.
///
/// ```swift
/// let console = try ScriptedSave.resave(assets: assets, input: inputURL, output: outputURL)
/// ```
public enum ScriptedSave {
    /// Loads `input` and writes it back out to `output`, returning the console text.
    ///
    /// The session reads `input` from its own folder and writes `output` to the folder `output` is in. It
    /// runs frames of ``ScriptedPlay/frameDuration`` until the console prints `done.`, for at most 60
    /// frames.
    ///
    /// - Parameters:
    ///   - assets: The retail game's data.
    ///   - input: The save file to load.
    ///   - output: Where to write the new save.
    /// - Returns: Everything the session printed to its console.
    /// - Throws: ``ScriptedPlay/ScriptError`` when the session reports an error or no `done.` appears.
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
