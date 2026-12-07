// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeCommands

/// The steps of one host frame, in the order WinQuake's `_Host_Frame` runs them.
public enum HostStage: String, Sendable, CaseIterable {
    case input
    case commands
    case networkPoll
    case sendClientCommand
    case consoleInput
    case server
    case readServer
    case screen
    case audio
}

/// Whether this host runs the game itself and whether it has a server to listen to.
public struct HostRole: Sendable, Equatable {
    public var runsLocalServer: Bool
    public var isConnected: Bool

    public init(runsLocalServer: Bool = true, isConnected: Bool = true) {
        self.runsLocalServer = runsLocalServer
        self.isConnected = isConnected
    }

    /// The stage order for this role. A remote client sends its command after reading console input.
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
public struct HostFrame: Sendable, Equatable {
    /// Counts accepted frames from 1.
    public let number: Int
    /// Game time at the end of this frame, in seconds.
    public let time: Double
    public let duration: Double
    /// Accumulated relative pointer movement in points since the previous frame.
    public let pointerMotion: SIMD2<Double>
    public let buttons: ButtonStates
    /// Registered commands the host does not handle itself, such as `map`, in the order they ran.
    public let forwardedCommands: [ConsoleCommand]
    /// Console text printed during the frame, as WinQuake prints it.
    public let consoleOutput: String
    public let stages: [HostStage]

    public var heldActions: Set<ButtonAction> { buttons.heldActions }
}
