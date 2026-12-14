// SPDX-License-Identifier: GPL-2.0-or-later
// Demo playback in the game follows id Software's WinQuake cl_demo.c (CL_PlayDemo_f, CL_TimeDemo_f,
// CL_StopPlayback, CL_FinishTimeDemo, CL_GetMessage), cl_main.c (CL_Disconnect) and host_cmd.c
// (Host_Stopdemo_f).
import QuakeAssets
import QuakeClient
import QuakeCommands

extension LocalGame {
    /// Starts playing a demo from the game files (`CL_PlayDemo_f`, and `CL_TimeDemo_f` when `isTimedemo`).
    ///
    /// The command ends any game and starts reading `<name>.dem`. A timedemo reads one record per frame, as
    /// fast as frames come, and prints the frame rate at the end.
    ///
    /// ```swift
    /// let output = game.playDemo(ConsoleCommand(name: "playdemo", arguments: ["demo1"]))
    /// ```
    ///
    /// - Parameters:
    ///   - command: The `playdemo` or `timedemo` command, which needs exactly one argument, the demo's name.
    ///   - isTimedemo: `true` to play it as a timedemo. The default is `false`.
    /// - Returns: A usage message when the command is wrong; otherwise, the line that says which file plays,
    ///   followed by an error if the file couldn't be opened or read.
    mutating func playDemo(_ command: ConsoleCommand, isTimedemo: Bool = false) -> String {
        guard command.arguments.count == 1 else {
            return isTimedemo ? "timedemo <demoname> : gets demo speeds\n" : "play <demoname> : plays a demo\n"
        }
        disconnect()  // `CL_Disconnect`.
        let path = Self.withDefaultExtension(command.arguments[0], ".dem")
        let output = "Playing demo from \(path).\n"
        guard let file = try? assets.files.file(path),
            let recording = try? DemoRecording(data: file.contents, name: path)
        else { return output + "ERROR: couldn't open.\n" }
        // The game's own client plays the demo, keeping what lives outside `cl` (the console, the status bar's
        // settings); readDemo lends it to the player each frame.
        client.connect(to: isTimedemo ? .timedemo : .demo)
        demo = DemoPlayer(assets: assets, recording: recording, isTimedemo: isTimedemo)
        timedemo = isTimedemo ? TimedemoCount() : nil
        latestRenderFrame = nil
        return output
    }

    /// Stops the demo that is playing and disconnects, as `Host_Stopdemo_f` does.
    ///
    /// `Host_Stopdemo_f` calls `CL_StopPlayback`, then `CL_Disconnect`; here ``disconnect()`` does both.
    /// Nothing happens when no demo is playing.
    mutating func stopDemo() {
        guard demo != nil else { return }
        disconnect()
    }

    /// Closes the demo file, prints a timedemo's frame rate and disconnects the client, as `CL_StopPlayback`
    /// does.
    mutating func stopPlayback() {
        guard demo != nil else { return }
        demo = nil
        if let timedemo { consoleOutput += timedemo.summary }  // CL_FinishTimeDemo.
        timedemo = nil
        client.connect()
        latestRenderFrame = nil
    }

    /// Reads the demo records the client's clock has reached (`CL_ReadFromServer` while a demo plays).
    ///
    /// `CL_GetMessage` reads the records, and the frame is drawn from them. The demo's client is this game's
    /// client, so the console and the sound see it as they see a level. When the file runs out, or the
    /// recording ends with `svc_disconnect`, playback stops. A malformed record stops the game with an error.
    ///
    /// - Parameter controls: The frame's controls, which supply its duration and the real time for a
    ///   timedemo's count.
    mutating func readDemo(controls: inout HostControls) {
        guard var player = demo else { return }
        let current = client
        player.changeClient { $0 = current }
        do {
            let frame = try player.advance(delta: controls.frameDuration)
            client = player.client
            demo = player
            if let frame {
                latestRenderFrame = frame
                if client.isSignedOn { timedemo?.count(at: controls.realTime) }
            } else {
                stopPlayback()  // The file ran out, or the recording's own `svc_disconnect`.
            }
        } catch {
            client = player.client
            demo = player
            fail("CL_ParseServerMessage: \(error)")  // `Host_Error`, whose `CL_Disconnect` stops playback.
        }
    }

    /// Returns `name` with `fileExtension` added when its last path component has none (`COM_DefaultExtension`).
    ///
    /// ```swift
    /// LocalGame.withDefaultExtension("demo1", ".dem")  // "demo1.dem"
    /// LocalGame.withDefaultExtension("demos/demo1.lmp", ".dem")  // "demos/demo1.lmp"
    /// ```
    ///
    /// - Parameters:
    ///   - name: A file name or path.
    ///   - fileExtension: The extension to add, including its dot.
    /// - Returns: `name` unchanged if its last component contains a dot; otherwise, `name` followed by
    ///   `fileExtension`.
    static func withDefaultExtension(_ name: String, _ fileExtension: String) -> String {
        let last = name.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        return last.contains(".") ? name : name + fileExtension
    }
}
