// SPDX-License-Identifier: GPL-2.0-or-later
// Defaults follow id Software's WinQuake sv_phys.c, sv_user.c, sv_main.c, pr_cmds.c, host.c and
// view.c, whose cvars the server reads, plus the few the 2021 re-release QuakeC expects.
import QuakeFoundation

/// The console variables the server reads, by name, with WinQuake's defaults.
///
/// A case's raw value is the variable's console name; a case with no explicit raw value uses its own
/// name. ``defaultValue`` gives the value a variable has until something sets it, and ``ServerSettings``
/// reads the current values as numbers.
///
/// ```swift
/// let name = ServerVariable.gravity.rawValue  // "sv_gravity"
/// let start = ServerVariable.gravity.defaultValue  // "800"
/// ```
public enum ServerVariable: String, CaseIterable, Sendable {
    /// `sv_gravity`: the downward acceleration, in world units per second squared.
    case gravity = "sv_gravity"

    /// `sv_friction`: how fast a walking player slows down on the ground.
    case friction = "sv_friction"

    /// `edgefriction`: the factor applied to friction when the player is at a ledge with no floor ahead.
    case edgeFriction = "edgefriction"

    /// `sv_stopspeed`: the speed below which ground friction treats the player as moving at this speed.
    case stopSpeed = "sv_stopspeed"

    /// `sv_maxvelocity`: the limit on each component of an entity's velocity, in world units per second.
    case maximumVelocity = "sv_maxvelocity"

    /// `sv_nostep`: a Boolean value that, when non-zero, stops monsters from stepping up.
    case noStep = "sv_nostep"

    /// `sv_maxspeed`: the fastest a player can move on its own, in world units per second.
    case maximumSpeed = "sv_maxspeed"

    /// `sv_accelerate`: how quickly a player's velocity reaches the speed it asks for.
    case acceleration = "sv_accelerate"

    /// `sv_idealpitchscale`: the scale applied to the slope ahead to get the pitch the view drifts to.
    case idealPitchScale = "sv_idealpitchscale"

    /// `sv_aim`: the smallest dot product between the aim direction and the direction to a target that
    /// auto-aim accepts.
    case aim = "sv_aim"

    /// `teamplay`: non-zero when players on the same team don't aim at each other.
    case teamplay

    /// `deathmatch`: non-zero for a deathmatch game.
    case deathmatch

    /// `coop`: non-zero for a cooperative game.
    case coop

    /// `skill`: the difficulty a level spawns with, from 0 (easy) to 3 (nightmare).
    case skill

    /// `pausable`: non-zero when a player may pause the game.
    case pausable

    /// Read by the server's `V_CalcRoll`, which tilts a running player.
    case rollAngle = "cl_rollangle"

    /// `cl_rollspeed`: the sideways speed at which the roll reaches `cl_rollangle`.
    case rollSpeed = "cl_rollspeed"

    /// Registered by the 2021 re-release engine, whose QuakeC (including the re-release Scourge
    /// of Armagon and Dissolution of Eternity progs) reads and sets them.
    case campaign

    /// A re-release variable that QuakeC reads and sets; see ``campaign``.
    case horde

    /// `sv_cheats`: non-zero when cheat commands are allowed.
    case cheats = "sv_cheats"

    /// The value the variable has until something sets it, as the console text.
    ///
    /// The values are WinQuake's, apart from ``campaign``, ``horde`` and ``cheats``, which start at 0.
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

    /// A Boolean value that indicates whether WinQuake announces a change to every player
    /// (`cvar_t.server`).
    public var isAnnounced: Bool {
        switch self {
        case .gravity, .friction, .maximumSpeed, .teamplay: true
        default: false
        }
    }
}

/// The numeric values of the server's console variables, read once whenever they change.
///
/// The server makes a new one from the console variables' text each time one changes, so its physics
/// and commands read plain floats instead of parsing text every frame.
///
/// ```swift
/// let settings = ServerSettings(["sv_gravity": "600"])
/// let gravity = settings[.gravity]  // 600
/// let friction = settings[.friction]  // 4, the default
/// ```
struct ServerSettings: Sendable {
    /// The number each variable parsed to when the settings were made.
    private var values: [ServerVariable: Float] = [:]

    /// Creates settings by reading every ``ServerVariable`` from console text.
    ///
    /// A variable missing from `variables` takes its ``ServerVariable/defaultValue``.
    ///
    /// - Parameter variables: The console variables' text, by name.
    init(_ variables: [String: String]) {
        for variable in ServerVariable.allCases {
            values[variable] = QuakeNumber.value(of: variables[variable.rawValue] ?? variable.defaultValue)
        }
    }

    /// Accesses the number a variable had when the settings were made.
    ///
    /// - Parameter variable: The variable to read.
    /// - Returns: The variable's value, or 0 if it has none.
    subscript(_ variable: ServerVariable) -> Float { values[variable] ?? 0 }

    /// Returns every server variable's default, with `variables` merged over them.
    ///
    /// A name in `variables` replaces the default for that name, and a name that isn't a server variable
    /// is kept.
    ///
    /// - Parameter variables: The console text already set, by name.
    /// - Returns: The merged console text, by name.
    static func defaults(merging variables: [String: String]) -> [String: String] {
        var merged = Dictionary(uniqueKeysWithValues: ServerVariable.allCases.map { ($0.rawValue, $0.defaultValue) })
        merged.merge(variables) { _, set in set }
        return merged
    }
}
