// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import Synchronization

/// `netpeer --data <id1>`: a game in real time for `Reference/verify_network.py` (T9.5), talking the
/// same line protocol as the C reference's `netpeer` mode. Console commands arrive on standard
/// input, one a line; the console goes to standard output with an `@state <signon> <level>` line at
/// every sign-on stage or level change. End of input shuts the game down.
enum NetworkPeer {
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

    private static func write(_ text: String) {
        guard !text.isEmpty else { return }
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    /// Standard input's lines, read on a thread of their own so the game never waits for them.
    private final class StandardInput: Sendable {
        private let state = Mutex<(lines: [String], ended: Bool)>(([], false))

        init() {
            Thread { [self] in readAll() }.start()
        }

        private func readAll() {
            while let line = readLine() { state.withLock { $0.lines.append(line) } }
            state.withLock { $0.ended = true }
        }

        func take() -> (lines: [String], ended: Bool) {
            state.withLock { state in
                defer { state.lines.removeAll() }
                return (state.lines, state.ended)
            }
        }
    }
}
