// SPDX-License-Identifier: GPL-2.0-or-later
// Defaults follow id Software's WinQuake sv_phys.c, sv_user.c, sv_main.c, pr_cmds.c, host.c and
// view.c, whose cvars the server reads, plus the few the 2021 re-release QuakeC expects.
import QuakeFoundation

/// The console variables the server reads, by name, with WinQuake's defaults.
public enum ServerVariable: String, CaseIterable, Sendable {
    case gravity = "sv_gravity"
    case friction = "sv_friction"
    case edgeFriction = "edgefriction"
    case stopSpeed = "sv_stopspeed"
    case maximumVelocity = "sv_maxvelocity"
    case noStep = "sv_nostep"
    case maximumSpeed = "sv_maxspeed"
    case acceleration = "sv_accelerate"
    case idealPitchScale = "sv_idealpitchscale"
    case aim = "sv_aim"
    case teamplay
    case deathmatch
    case coop
    case skill
    case pausable
    /// Read by the server's `V_CalcRoll`, which tilts a running player.
    case rollAngle = "cl_rollangle"
    case rollSpeed = "cl_rollspeed"
    /// Registered by the 2021 re-release engine, whose QuakeC (including the re-release Scourge
    /// of Armagon and Dissolution of Eternity progs) reads and sets them.
    case campaign
    case horde
    case cheats = "sv_cheats"

    public var defaultValue: String {
        switch self {
        case .gravity: "800"
        case .friction: "4"
        case .edgeFriction: "2"
        case .stopSpeed: "100"
        case .maximumVelocity: "2000"
        case .maximumSpeed: "320"
        case .acceleration: "10"
        case .idealPitchScale: "0.8"
        case .aim: "0.93"
        case .skill, .pausable: "1"
        case .rollAngle: "2.0"
        case .rollSpeed: "200"
        case .noStep, .teamplay, .deathmatch, .coop, .campaign, .horde, .cheats: "0"
        }
    }

    /// Whether WinQuake announces changes to every player (`cvar_t.server`).
    public var isAnnounced: Bool {
        switch self {
        case .gravity, .friction, .maximumSpeed, .teamplay: true
        default: false
        }
    }
}

/// The numeric values of the server's console variables, read once whenever they change.
struct ServerSettings: Sendable {
    private var values: [ServerVariable: Float] = [:]

    init(_ variables: [String: String]) {
        for variable in ServerVariable.allCases {
            values[variable] = QuakeNumber.value(of: variables[variable.rawValue] ?? variable.defaultValue)
        }
    }

    subscript(_ variable: ServerVariable) -> Float { values[variable] ?? 0 }

    /// The defaults, merged under any values already set.
    static func defaults(merging variables: [String: String]) -> [String: String] {
        var merged = Dictionary(uniqueKeysWithValues: ServerVariable.allCases.map { ($0.rawValue, $0.defaultValue) })
        merged.merge(variables) { _, set in set }
        return merged
    }
}
