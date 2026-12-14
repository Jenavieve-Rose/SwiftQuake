// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeCommands

/// The steps of one host frame, in the order WinQuake's `_Host_Frame` runs them.
///
/// ``HostRole/stages`` gives the order for a host: a client that runs its own server sends its command
/// before the server frame, and a remote client sends it after reading console input. ``GameHost`` calls
/// the runner once for each stage and does its own work for ``input``, ``commands`` and the frame's clock
/// in the first, second and ``server`` stages.
///
/// ```swift
/// host.advance(by: 0.014) { stage in
///     if stage == .screen { drawFrame() }
/// }
/// ```
public enum HostStage: String, Sendable, CaseIterable {
    /// Handles the keys and mouse motion queued since the last frame.
    case input

    /// Runs the console's pending command text (`Cbuf_Execute`).
    case commands

    /// Advances a connection the client is waiting on, once a frame until the server answers.
    case networkPoll

    /// Sends the client's move and its waiting reliable text to the server (`CL_SendCmd`).
    case sendClientCommand

    /// Takes console text typed at a terminal (`Sys_ConsoleInput`); the single-player runner does nothing here.
    case consoleInput

    /// Runs one frame of the local server (`Host_ServerFrame`).
    case server

    /// Reads and applies what the server sent the client (`CL_ReadFromServer`).
    case readServer

    /// Brings the screen up to date: the view, the console and the menus (`SCR_UpdateScreen`).
    case screen

    /// Where WinQuake updates the sound (`S_Update`); the single-player runner does nothing here.
    case audio
}

/// Whether this host runs the game itself and whether it has a server to listen to.
///
/// The role decides which stages a frame has and in what order (see ``stages``). A single-player game runs
/// its own server; a client joined to someone else's game doesn't; a host with no connection skips reading
/// the server.
///
/// ```swift
/// let remoteClient = HostRole(runsLocalServer: false)
/// // remoteClient.stages ends .consoleInput, .sendClientCommand, .readServer, .screen, .audio
/// ```
public struct HostRole: Sendable, Equatable {
    /// A Boolean value that indicates whether this process runs the game's server.
    public var runsLocalServer: Bool

    /// A Boolean value that indicates whether the host has a server to read from.
    public var isConnected: Bool

    /// Creates a role.
    ///
    /// - Parameters:
    ///   - runsLocalServer: Whether this process runs the server.
    ///   - isConnected: Whether the host has a server to read from.
    public init(runsLocalServer: Bool = true, isConnected: Bool = true) {
        self.runsLocalServer = runsLocalServer
        self.isConnected = isConnected
    }

    /// The stage order for this role.
    ///
    /// A remote client sends its command after reading console input.
    public var stages: [HostStage] {
        var stages: [HostStage] = [.input, .commands, .networkPoll]
        if runsLocalServer {
            stages += [.sendClientCommand, .consoleInput, .server]
        } else {
            stages += [.consoleInput, .sendClientCommand]
        }
        if isConnected { stages.append(.readServer) }
        return stages + [.screen, .audio]
    }
}

/// What one accepted host frame did, for the renderer, the client and tests.
///
/// ``GameHost`` makes one when its clock accepts a frame and keeps the latest in
/// ``GameHost/latestFrame``. A frame that the clock rejects makes none.
///
/// ```swift
/// if let frame = host.advance(by: delta) {
///     print("frame \(frame.number) covered \(frame.duration) s")
/// }
/// ```
public struct HostFrame: Sendable, Equatable {
    /// Counts accepted frames from 1.
    public let number: Int
    /// Game time at the end of this frame, in seconds.
    public let time: Double
    /// Game time this frame covered, in seconds (WinQuake's `host_frametime`).
    public let duration: Double

    /// Accumulated relative pointer movement in points since the previous frame.
    public let pointerMotion: SIMD2<Double>
    /// The state of every button at the end of the frame.
    public let buttons: ButtonStates

    /// Registered commands the host does not handle itself, such as `map`, in the order they ran.
    public let forwardedCommands: [ConsoleCommand]
    /// Console text printed during the frame, as WinQuake prints it.
    public let consoleOutput: String
    /// The stages the frame ran, in order.
    public let stages: [HostStage]

    /// The actions whose buttons are held down at the end of the frame.
    public var heldActions: Set<ButtonAction> { buttons.heldActions }
}
