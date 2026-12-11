// SPDX-License-Identifier: GPL-2.0-or-later
// Demo playback in the game follows id Software's WinQuake cl_demo.c (CL_PlayDemo_f, CL_TimeDemo_f,
// CL_StopPlayback, CL_FinishTimeDemo, CL_GetMessage), cl_main.c (CL_Disconnect) and host_cmd.c
// (Host_Stopdemo_f).
import QuakeAssets
import QuakeClient
import QuakeCommands

extension LocalGame {
    /// `CL_PlayDemo_f`, and `CL_TimeDemo_f` when `isTimedemo`: ends any game and starts reading `<name>.dem`
    /// from the game files. A timedemo reads one record per frame, as fast as frames come, and prints the frame
    /// rate at the end.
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

    /// `Host_Stopdemo_f`: `CL_StopPlayback`, then `CL_Disconnect`.
    mutating func stopDemo() {
        guard demo != nil else { return }
        disconnect()
    }

    /// `CL_StopPlayback`: the file closes, a timedemo prints its frame rate, and the client is disconnected.
    mutating func stopPlayback() {
        guard demo != nil else { return }
        demo = nil
        if let timedemo { consoleOutput += timedemo.summary }  // CL_FinishTimeDemo.
        timedemo = nil
        client.connect()
        latestRenderFrame = nil
    }

    /// `CL_ReadFromServer` while a demo plays: `CL_GetMessage` reads the records the client's clock has
    /// reached, and the frame is drawn from them. The demo's client is this game's client, so the console and
    /// the sound see it as they see a level.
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

    /// `COM_DefaultExtension`: adds `fileExtension` when the last path component has none.
    static func withDefaultExtension(_ name: String, _ fileExtension: String) -> String {
        let last = name.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        return last.contains(".") ? name : name + fileExtension
    }
}
