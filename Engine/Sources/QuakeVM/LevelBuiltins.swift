// SPDX-License-Identifier: GPL-2.0-or-later
// Builtins follow id Software's WinQuake pr_cmds.c (PF_setorigin, PF_setmodel, PF_setsize,
// PF_precache_*, PF_lightstyle, PF_cvar, PF_makestatic, PF_ambientsound) and world.c
// (the bounds part of SV_LinkEdict).
import QuakeAssets
import QuakeFoundation

/// The builtins a level needs while its entities spawn: precaching, models and sizes, light
/// styles, console variables and the static entities and sounds of the sign-on message.
///
/// ``LevelSpawner`` makes one value when it starts a level and passes it to the QuakeC spawn
/// functions as their builtin provider. It collects what the spawn functions ask for (the precache
/// lists, the light styles, the sign-on message) and ``SpawnedLevel`` copies the results when the
/// level is done. Collision queries and messages to clients belong to the server, which wraps these
/// builtins as a ``LevelBuiltinHost``; without one they are reported as `builtinUnavailable`.
///
/// The ``profile`` sets the precache caps (``limits``) and where static entities and ambient sounds go. Under
/// the classic profile they are written into ``signon`` as QuakeC makes them, as WinQuake does. Under the
/// extended profile they are queued in ``staticEntities`` and ``ambientSounds``, as vkQuake does, and the
/// server sends them to each client at prespawn (ledger L04).
///
/// ```swift
/// let (level, host) = try spawner.spawn(
///     entities: map.entities, submodelBounds: map.submodels.map(\.cullingBounds), named: name
/// ) { builtins throws(VirtualMachineError) in
///     try Self.makeRuntime(builtins, map: map, levelName: name, program: program, maxClients: maxClients)
/// }
/// ```
public struct LevelBuiltins: LevelBuiltinHost, Sendable {

    /// The number of light styles a level has, as WinQuake's `MAX_LIGHTSTYLES`.
    ///
    /// It is the same under both profiles; vkQuake's `MAX_LIGHTSTYLES` is also 64.
    public static let maximumLightStyles = 64

    /// `model_precache`: index 0 is the empty name, 1 the world, then its brush submodels.
    public internal(set) var modelPrecache: [String]

    /// `sound_precache`: index 0 is the empty name.
    public internal(set) var soundPrecache: [String] = [""]

    /// `sv.lightstyles`: the QuakeC strings set for each style.
    ///
    /// A style with no entry has not been set. The keys are 0 up to ``maximumLightStyles``.
    public private(set) var lightStyles: [Int: StringReference] = [:]

    /// Sets a style's pattern, as loading a saved game does.
    ///
    /// - Parameters:
    ///   - style: The light style's number, from 0 up to ``maximumLightStyles``. The value isn't checked.
    ///   - pattern: The QuakeC string that holds the style's brightness pattern.
    public mutating func setLightStyle(_ style: Int, to pattern: StringReference) {
        lightStyles[style] = pattern
    }

    /// `sv.signon`: the messages that describe the level to clients joining it.
    ///
    /// Under the classic profile `makestatic` and `ambientsound` write static entities and ambient sounds here.
    /// Under the extended profile they are queued in ``staticEntities`` and ``ambientSounds`` instead. The
    /// server adds what it writes to the sign-on itself.
    public var signon = NetworkMessageWriter()

    /// Where each of vkQuake's sign-on buffers starts in ``signon`` (`sv.signon_buffers`), as byte offsets.
    ///
    /// The first is always 0. Only the extended profile starts a second one, through
    /// ``reserveSignonSpace(_:)``; WinQuake has a single buffer. ``signonBuffers`` cuts the sign-on at these
    /// offsets.
    public internal(set) var signonBufferStarts = [0]

    /// The console variables' values, by name, as the `cvar` and `cvar_set` builtins see them.
    ///
    /// ``LevelSpawner`` fills it from its settings and defaults. `cvar_set` changes only a name that is already
    /// here, and `cvar` reads a name that isn't as 0.
    public var consoleVariables: [String: String]

    /// Builtin calls and pointer stores in the reference trace format, when recording.
    public private(set) var trace: [String]?

    /// The builtins themselves, which makes a value of this type the simplest ``LevelBuiltinHost``.
    public var levelBuiltins: LevelBuiltins {
        get { self }
        set { self = newValue }
    }

    /// The profile the level runs under, which sets its caps and where statics go.
    ///
    /// A profile that follows vkQuake on `Divergence.signonStatics` (ledger L04) queues static entities and
    /// ambient sounds instead of writing them into ``signon``.
    public let profile: EngineProfile

    /// The caps of the level's ``profile``, such as the sizes of the model and sound precaches.
    public var limits: EngineLimits { profile.limits }

    /// The static entities QuakeC made with `makestatic` under the extended profile, in order (ledger L04).
    ///
    /// An entity whose encoded alpha is invisible isn't queued. The list stays empty under the classic profile,
    /// which writes statics into ``signon``.
    public internal(set) var staticEntities: [StaticEntityState] = []

    /// The sounds QuakeC started with `ambientsound` under the extended profile, in order (ledger L04).
    ///
    /// A sound whose sample wasn't precached isn't queued. The list stays empty under the classic profile,
    /// which writes ambient sounds into ``signon``.
    public internal(set) var ambientSounds: [AmbientSound] = []

    /// vkQuake's `sv.effectsmask`: the `effects` bits kept in the entity states of statics.
    ///
    /// It is worked out from the program by ``effectsMask(_:)`` and is used only when a static is queued in
    /// ``staticEntities``.
    let effectsMask: Int32

    /// The brush models precached from files of their own, by their index in ``modelPrecache``.
    ///
    /// The map and its submodels aren't here. The server reads these to collide with solid entities such as the
    /// remaster's explosive boxes (`maps/b_explob.bsp`).
    public internal(set) var brushModels: [Int: BSPMap] = [:]

    /// `sv.models`: each precached model's bounds, `nil` for index 0.
    var modelBounds: [BSPBounds?]

    /// Where `setmodel` and the model precache get a model's bounds, or `nil` when there are none.
    let resources: (any LevelResourceProvider)?

    /// The entity fields the builtins read and write, resolved from the program once.
    let fields: LevelFields

    /// Creates the builtins for a level that is about to spawn.
    ///
    /// - Parameters:
    ///   - mapPath: The map's path in the game data, such as `maps/start.bsp`. It becomes model 1.
    ///   - submodelBounds: The bounds of the map's brush models, the world first. The submodels after
    ///     the world become models named `*1`, `*2` and so on.
    ///   - program: The QuakeC program whose entity fields the builtins use.
    ///   - resources: Where to load other precached models' bounds from, if anywhere.
    ///   - consoleVariables: The console variables' starting values, by name.
    ///   - recordsTrace: Whether to record ``trace``.
    ///   - profile: The profile the level runs under, which sets its ``limits`` and whether statics are queued.
    ///     The default is classic.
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

    /// Records and runs a builtin the QuakeC program called.
    ///
    /// - Parameters:
    ///   - builtin: The builtin to run.
    ///   - machine: The virtual machine that called it, which holds the arguments and gets the result.
    /// - Throws: `VirtualMachineError.Fault` when the builtin fails; see ``perform(_:machine:)``.
    public mutating func call(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        recordCall(builtin)
        try perform(builtin, machine: &machine)
    }

    /// Adds a builtin call to the reference trace, when recording.
    ///
    /// A host that runs builtins itself records each call once here and reaches these builtins through
    /// `perform(_:machine:)`.
    ///
    /// - Parameter builtin: The builtin being called. The trace line holds its raw value.
    public mutating func recordCall(_ builtin: Builtin) {
        trace?.append("call \(builtin.rawValue)")
    }

    /// Runs a builtin without recording it.
    ///
    /// A builtin that this type implements runs here. One that the virtual machine provides itself runs
    /// through `performOwnBuiltin`; any other is reported as unavailable.
    ///
    /// - Parameters:
    ///   - builtin: The builtin to run.
    ///   - machine: The virtual machine that called it. Its globals hold the arguments, and the return
    ///     value goes back into them.
    /// - Throws: `VirtualMachineError.Fault` when an argument is invalid (an entity that isn't in use, a
    ///   light style out of range, backwards bounds, a model that wasn't precached), when `objerror`
    ///   runs, or with `builtinUnavailable` for a builtin only a server host provides.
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

    /// Records a store through a pointer in the trace, when recording.
    ///
    /// - Parameters:
    ///   - opcode: The store instruction, which decides whether the value is read as a string, a vector or
    ///     a single word.
    ///   - entity: The entity whose field was written.
    ///   - fieldOffset: The offset of the written field in the entity's field layout.
    ///   - machine: The virtual machine, read to fetch the value that was stored.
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

    /// Runs `setmodel`: gives an entity a precached model and the model's bounds.
    ///
    /// The entity's `model` and `modelindex` fields are set, then its bounds from the model's bounds
    /// (zero for index 0), as WinQuake's `PF_setmodel` does.
    ///
    /// - Parameter machine: The virtual machine, whose arguments are the entity and the model's name.
    /// - Throws: `VirtualMachineError.Fault` when the entity isn't valid or the name wasn't precached.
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

    /// Stores an entity's `mins`, `maxs` and `size`, then relinks it, as `SetMinMaxSize` does.
    ///
    /// - Parameters:
    ///   - entity: The entity to change.
    ///   - minimum: The corner of the bounds with the smallest coordinates, relative to the entity's origin.
    ///   - maximum: The opposite corner, which must be at least `minimum` on every axis.
    ///   - machine: The virtual machine that holds the entity.
    /// - Throws: `VirtualMachineError.Fault` when `minimum` is greater than `maximum` on any axis, or the
    ///   program lacks one of the fields.
    private func setBounds(
        of entity: EntityID, _ minimum: SIMD3<Float>, _ maximum: SIMD3<Float>, in machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        guard all(minimum .<= maximum) else { throw .programError("backwards mins/maxs") }
        machine.entities[entity, try require(fields.minimum, "mins")] = minimum
        machine.entities[entity, try require(fields.maximum, "maxs")] = maximum
        machine.entities[entity, try require(fields.size, "size")] = maximum - minimum
        try link(entity, in: &machine)
    }

    /// Sets an entity's absolute bounds, the part of `SV_LinkEdict` that changes fields.
    ///
    /// The bounds are grown by 15 units sideways for items, so they are easy to pick up, and by one unit in
    /// every direction otherwise.
    ///
    /// Nothing happens for the world or an entity that has been freed. The server's own host does the
    /// rest of the linking, into its world's areas.
    ///
    /// - Parameters:
    ///   - entity: The entity whose `absmin` and `absmax` fields to set from its origin and bounds.
    ///   - machine: The virtual machine that holds the entity.
    /// - Throws: `VirtualMachineError.Fault` when the program lacks one of the fields.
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
