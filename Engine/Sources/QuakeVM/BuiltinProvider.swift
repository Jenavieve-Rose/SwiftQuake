// SPDX-License-Identifier: GPL-2.0-or-later

/// A type that runs the builtins a ``VirtualMachine`` hands it.
///
/// The machine passes itself in, so a provider reads arguments from `machine.globals`, writes the
/// result with `machine.globals.setReturnValue(_:)` and changes entities through the machine.
/// Builtins the machine implements itself are reached with `machine.performOwnBuiltin(_:)`;
/// a provider calls that for every builtin it does not override.
///
/// ``StandardBuiltins`` is the provider that does only that. A server supplies its own provider, which
/// usually wraps ``LevelBuiltins`` (see ``LevelBuiltinHost``).
///
/// ```swift
/// var machine = VirtualMachine(program: program)
/// var builtins = StandardBuiltins()
/// try machine.execute(FunctionReference(index: entry), builtins: &builtins)
/// ```
public protocol BuiltinProvider {
    /// Runs one builtin.
    ///
    /// `machine.argumentCount` says how many parameters the caller passed.
    ///
    /// - Parameters:
    ///   - builtin: The builtin the QuakeC program called.
    ///   - machine: The virtual machine that made the call; the provider reads its arguments and sets its
    ///     return value.
    /// - Throws: A `VirtualMachineError.Fault` when the builtin can't run, such as
    ///   `builtinUnavailable` for one the provider doesn't implement.
    mutating func call(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault)

    /// Responds to a change that a `storeThroughPointer` instruction made to an entity field.
    ///
    /// The virtual machine calls this after each such store. The default does nothing; trace tools
    /// record the write.
    ///
    /// - Parameters:
    ///   - opcode: The store instruction that ran.
    ///   - entity: The entity whose field changed.
    ///   - fieldOffset: The offset of the changed word within the entity, in words.
    ///   - machine: The virtual machine, after the store.
    mutating func didStore(_ opcode: Opcode, entity: EntityID, fieldOffset: Int, machine: VirtualMachine)
}

extension BuiltinProvider {
    /// Does nothing, so a provider that doesn't trace writes needn't implement it.
    ///
    /// - Parameters:
    ///   - opcode: The store instruction that ran.
    ///   - entity: The entity whose field changed.
    ///   - fieldOffset: The offset of the changed word within the entity, in words.
    ///   - machine: The virtual machine, after the store.
    public mutating func didStore(_ opcode: Opcode, entity: EntityID, fieldOffset: Int, machine: VirtualMachine) {}
}

/// A provider of only the builtins the virtual machine implements itself.
///
/// Any other builtin is reported as unavailable. It is useful for tools and tests that run QuakeC without
/// a server, and it holds no state.
///
/// ```swift
/// var builtins = StandardBuiltins()
/// try machine.execute(FunctionReference(index: entry), builtins: &builtins)
/// ```
public struct StandardBuiltins: BuiltinProvider {
    /// Creates a provider of the machine's own builtins.
    public init() {}

    /// Runs `builtin` through the machine's own implementation.
    ///
    /// - Parameters:
    ///   - builtin: The builtin the QuakeC program called.
    ///   - machine: The virtual machine that made the call.
    /// - Throws: `builtinUnavailable` when the machine doesn't implement `builtin` itself, or any fault
    ///   the builtin raises.
    public mutating func call(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        try machine.performOwnBuiltin(builtin)
    }
}

/// A type that is a ``BuiltinProvider`` and carries a ``LevelBuiltins`` value, as a server does.
///
/// A host owns the level's precache lists and sign-on message in its ``levelBuiltins`` and forwards the
/// level builtins to it. ``LevelSpawner`` takes a host so it can run a level's spawn functions.
///
/// ```swift
/// struct ServerRuntime: LevelBuiltinHost {
///     var levelBuiltins: LevelBuiltins
///     // ...
/// }
/// ```
public protocol LevelBuiltinHost: BuiltinProvider {
    /// The level state the host's builtins read and write: precache lists, model bounds and the sign-on
    /// message.
    var levelBuiltins: LevelBuiltins { get set }
}
