// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import Synchronization

/// A game played in real time and driven through standard input and output, for `quaketool netpeer`.
///
/// `netpeer --data <id1>` exists for `Reference/verify_network.py` (T9.5), which runs this engine and the C
/// reference against each other over UDP. It talks the same line protocol as the C reference's `netpeer`
/// mode:
///
/// - Console commands arrive on standard input, one a line.
/// - The console's text goes to standard output.
/// - An `@state <signon> <level>` line follows on standard output at every sign-on stage or level change.
/// - The end of input shuts the game down.
///
/// The type has no cases and no values; it only groups ``run(assets:)`` and its helpers.
///
/// ```swift
/// try NetworkPeer.run(assets: GameAssets(directory: data))
/// ```
enum NetworkPeer {
    /// Plays a game in real time until standard input ends or the game quits, then ends the process.
    ///
    /// The game starts as the retail game does, running only the scripts inside the pack files. The loop then
    /// repeats about every 2 ms:
    ///
    /// 1. Each line that has arrived on standard input is queued as console text.
    /// 2. The session advances by the wall time since the last pass, which runs a host frame whenever the
    ///    host clock allows one.
    /// 3. The console text the client has printed since the last pass is written to standard output.
    /// 4. When the sign-on stage or the level differs from the last one reported, an
    ///    `@state <signon> <level>` line is written. The level is the name of the map's model, such as
    ///    `maps/e1m1.bsp`, or `-` before the client has started to sign on.
    ///
    /// When standard input ends, or the game asks to quit, the server and the connection close as in
    /// WinQuake's `Host_Shutdown`, the last of the console's text is written, and the process exits with
    /// status 0.
    ///
    /// ```swift
    /// try NetworkPeer.run(assets: GameAssets(directory: data))
    /// ```
    ///
    /// - Parameter assets: The game's files, which hold `progs.dat`, the maps and the start-up scripts.
    /// - Returns: Never; the process exits from inside the loop.
    /// - Throws: An error from `GameSession` when `progs.dat` is missing or malformed.
    static func run(assets: GameAssets) throws -> Never {
        var session = try GameSession(assets: assets)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        let input = StandardInput()
        var shown = ""
        var printedShown = 0
        let start = Date.now
        var last = 0.0
        while true {
            let (lines, ended) = input.take()
            for line in lines { session.enqueue(line + "\n") }
            if ended || session.isQuitRequested {
                // `Host_Shutdown`: the server and the connection close, then the process ends.
                session.shutDown()
                write(session.takeConsoleOutput())
                exit(0)
            }
            let now = Date.now.timeIntervalSince(start)
            _ = session.advance(by: Float(now - last))
            last = now
            // The console's text: the host's, the server's and what the server sent this client.
            _ = session.takeConsoleOutput()
            let hud = session.client.hudState()
            // A new connection clears the client's state and starts the count again.
            let fresh = hud.printedCount >= printedShown ? hud.printedCount - printedShown : hud.printedCount
            var printed = hud.printedText.suffix(min(fresh, hud.printedText.count)).joined()
            printedShown = hud.printedCount
            let level = session.client.signOn > 0 ? session.client.world?.modelNames[1] ?? "-" : "-"
            let state = "@state \(session.client.signOn) \(level)"
            if state != shown {
                shown = state
                printed += state + "\n"
            }
            write(printed)
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    /// Writes `text` to standard output as UTF-8, or does nothing when `text` is empty.
    ///
    /// - Parameter text: The text to write, with any line endings it needs.
    private static func write(_ text: String) {
        guard !text.isEmpty else { return }
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    /// The lines of standard input, read on a thread of their own so that the game never waits for them.
    ///
    /// ``NetworkPeer/run(assets:)`` makes one reader and asks it for new lines on every pass of its loop. The
    /// reader's thread blocks in `readLine()`; a mutex guards the lines it has collected, so the game's
    /// thread can take them without waiting for input.
    ///
    /// ```swift
    /// let input = StandardInput()
    /// let (lines, ended) = input.take()
    /// ```
    private final class StandardInput: Sendable {
        /// The lines read and not yet taken, oldest first, and a Boolean value that indicates whether input
        /// has ended.
        private let state = Mutex<(lines: [String], ended: Bool)>(([], false))

        /// Creates a reader and starts the thread that reads standard input.
        init() {
            Thread { [self] in readAll() }.start()
        }

        /// Reads standard input a line at a time until it ends, then records that it has ended.
        ///
        /// The reader's own thread runs this, and it blocks while no line is waiting.
        private func readAll() {
            while let line = readLine() { state.withLock { $0.lines.append(line) } }
            state.withLock { $0.ended = true }
        }

        /// Removes and returns the lines read since the last call, with whether standard input has ended.
        ///
        /// The call never waits for input.
        ///
        /// - Returns: The new lines without their line endings, oldest first, and `true` in `ended` once
        ///   standard input has reached its end.
        func take() -> (lines: [String], ended: Bool) {
            state.withLock { state in
                defer { state.lines.removeAll() }
                return (state.lines, state.ended)
            }
        }
    }
}
