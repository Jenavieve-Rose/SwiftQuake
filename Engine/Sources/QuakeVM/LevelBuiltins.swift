// SPDX-License-Identifier: GPL-2.0-or-later
// Builtins follow id Software's WinQuake pr_cmds.c (PF_setorigin, PF_setmodel, PF_setsize,
// PF_precache_*, PF_lightstyle, PF_cvar, PF_makestatic, PF_ambientsound) and world.c
// (the bounds part of SV_LinkEdict).
import QuakeAssets
import QuakeFoundation

/// The builtins a level needs while its entities spawn: precaching, models and sizes, light
/// styles, console variables and the static entities and sounds of the sign-on message.
///
/// Collision queries and messages to clients belong to the server, which wraps these builtins as a
/// `LevelBuiltinHost`; without one they are reported as `builtinUnavailable`.
public struct LevelBuiltins: LevelBuiltinHost, Sendable {
    /// The classic precache sizes; `limits` holds the running profile's.
    public static let maximumModels = EngineProfile.classic.limits.models.capacity
    public static let maximumSounds = EngineProfile.classic.limits.sounds.capacity
    public static let maximumLightStyles = 64

    /// `model_precache`: index 0 is the empty name, 1 the world, then its brush submodels.
    public internal(set) var modelPrecache: [String]
    /// `sound_precache`: index 0 is the empty name.
    public internal(set) var soundPrecache: [String] = [""]
    /// `sv.lightstyles`: the QuakeC strings set for each style.
    public private(set) var lightStyles: [Int: StringReference] = [:]
    /// Sets a style's pattern, as loading a saved game does.
    public mutating func setLightStyle(_ style: Int, to pattern: StringReference) {
        lightStyles[style] = pattern
    }

    /// `sv.signon`: static entities and ambient sounds for clients joining the level.
    public var signon = NetworkMessageWriter()
    /// Where each of vkQuake's sign-on buffers starts in `signon` (`sv.signon_buffers`); only the extended profile
    /// starts a second one.
    public internal(set) var signonBufferStarts = [0]
    public var consoleVariables: [String: String]
    /// Builtin calls and pointer stores in the reference trace format, when recording.
    public private(set) var trace: [String]?

    public var levelBuiltins: LevelBuiltins {
        get { self }
        set { self = newValue }
    }

    /// The profile the level runs under, which sets its caps and where statics go.
    public let profile: EngineProfile
    public var limits: EngineLimits { profile.limits }
    /// Under the extended profile, the static entities and ambient sounds QuakeC made, in order (ledger L04).
    public internal(set) var staticEntities: [StaticEntityState] = []
    public internal(set) var ambientSounds: [AmbientSound] = []
    /// sv.effectsmask, for the entity states of statics.
    let effectsMask: Int32
    /// `sv.models`: each precached model's bounds, `nil` for index 0.
    var modelBounds: [BSPBounds?]
    let resources: (any LevelResourceProvider)?
    let fields: LevelFields

    init(
        mapPath: String, submodelBounds: [BSPBounds], program: QuakeProgram,
        resources: (any LevelResourceProvider)?, consoleVariables: [String: String], recordsTrace: Bool,
        profile: EngineProfile = .classic
    ) {
        self.profile = profile
        effectsMask = Self.effectsMask(program)
        modelPrecache = ["", mapPath] + submodelBounds.indices.dropFirst().map { "*\($0)" }
        modelBounds = [nil] + submodelBounds
        self.resources = resources
        self.consoleVariables = consoleVariables
        fields = LevelFields(program)
        trace = recordsTrace ? [] : nil
    }

    public mutating func call(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        recordCall(builtin)
        try perform(builtin, machine: &machine)
    }

    /// Adds a builtin call to the reference trace, when recording. A host that runs builtins itself records
    /// each call once here and reaches these builtins through `perform(_:machine:)`.
    public mutating func recordCall(_ builtin: Builtin) {
        trace?.append("call \(builtin.rawValue)")
    }

    /// Runs a builtin without recording it.
    public mutating func perform(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        switch builtin {
        case .setOrigin:
            let entity = try machine.entities.validated(machine.globals.argument(0))
            machine.entities[entity, try require(fields.origin, "origin")] = machine.globals.argument(1)
            try link(entity, in: &machine)
        case .setModel: try setModel(in: &machine)
        case .setSize:
            let entity = try machine.entities.validated(machine.globals.argument(0))
            try setBounds(of: entity, machine.globals.argument(1), machine.globals.argument(2), in: &machine)
        case .precacheModel, .precacheModel2, .precacheSound, .precacheSound2, .precacheFile, .precacheFile2:
            try precache(builtin, in: &machine)
        case .lightStyle:
            let style = Int(machine.globals.argument(0, as: Float.self).truncatedToInt32)
            guard (0..<Self.maximumLightStyles).contains(style) else { throw .programError("bad light style \(style)") }
            lightStyles[style] = machine.globals.argument(1)
        case .consoleVariable:
            let name = try machine.strings.string(machine.globals.argument(0))
            machine.globals.setReturnValue(QuakeNumber.value(of: consoleVariables[name] ?? "0"))
        case .setConsoleVariable:
            let name = try machine.strings.string(machine.globals.argument(0))
            if consoleVariables[name] != nil {
                consoleVariables[name] = try machine.strings.string(machine.globals.argument(1))
            }
        case .makeStatic: try makeStatic(in: &machine)
        case .ambientSound: try ambientSound(in: &machine)
        case .developerPrint: break  // Con_DPrintf prints only with `developer` set.
        case .objectError: throw .programError("objerror: " + (try machine.variableString(from: 0)))
        default:
            guard builtin.provider == .virtualMachine else { throw .builtinUnavailable(builtin) }
            try machine.performOwnBuiltin(builtin)
        }
    }

    public mutating func didStore(_ opcode: Opcode, entity: EntityID, fieldOffset: Int, machine: VirtualMachine) {
        guard trace != nil else { return }
        let type: QuakeCType =
            switch opcode {
            case .storeThroughPointerString: .string
            case .storeThroughPointerVector: .vector
            default: .pointer
            }
        let stored = machine.entities.value(
            of: FieldDefinition(name: "", type: type, offset: fieldOffset, isSaved: false), for: entity)
        let value: String
        if case .string(let reference) = stored {
            value = (try? machine.strings.string(reference)) ?? ""
        } else {
            value = stored.words.map(String.init).joined(separator: ",")
        }
        trace?.append("write \(opcode.rawValue) \(entity) \(fieldOffset) \(value)")
    }

    // MARK: Models and bounds

    private mutating func setModel(in machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = try machine.entities.validated(machine.globals.argument(0))
        let reference = machine.globals.argument(1, as: StringReference.self)
        let name = try machine.strings.string(reference)
        guard let index = modelPrecache.firstIndex(of: name) else { throw .programError("no precache: \(name)") }
        machine.entities[entity, try require(fields.model, "model")] = reference
        machine.entities[entity, try require(fields.modelIndex, "modelindex")] = Float(index)
        let bounds = modelBounds[index] ?? BSPBounds(minimum: .zero, maximum: .zero)
        try setBounds(of: entity, bounds.minimum, bounds.maximum, in: &machine)
    }

    /// SetMinMaxSize: store `mins`, `maxs` and `size`, then relink.
    private func setBounds(
        of entity: EntityID, _ minimum: SIMD3<Float>, _ maximum: SIMD3<Float>, in machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        guard all(minimum .<= maximum) else { throw .programError("backwards mins/maxs") }
        machine.entities[entity, try require(fields.minimum, "mins")] = minimum
        machine.entities[entity, try require(fields.maximum, "maxs")] = maximum
        machine.entities[entity, try require(fields.size, "size")] = maximum - minimum
        try link(entity, in: &machine)
    }

    /// The part of SV_LinkEdict that changes fields: the absolute bounds, grown by 15 units
    /// sideways for items so they are easy to pick up and by one unit otherwise.
    private func link(_ entity: EntityID, in machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        guard !entity.isWorld, !machine.entities.isFree(entity) else { return }
        let origin = machine.entities[entity, try require(fields.origin, "origin")]
        var minimum = origin + machine.entities[entity, try require(fields.minimum, "mins")]
        var maximum = origin + machine.entities[entity, try require(fields.maximum, "maxs")]
        let flags = Int(machine.entities[entity, try require(fields.flags, "flags")].truncatedToInt32)
        let growth: SIMD3<Float> = flags & LevelFields.itemFlag != 0 ? SIMD3(15, 15, 0) : SIMD3(repeating: 1)
        minimum -= growth
        maximum += growth
        machine.entities[entity, try require(fields.absoluteMinimum, "absmin")] = minimum
        machine.entities[entity, try require(fields.absoluteMaximum, "absmax")] = maximum
    }
}
