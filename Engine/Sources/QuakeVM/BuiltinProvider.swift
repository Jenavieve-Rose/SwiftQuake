// SPDX-License-Identifier: GPL-2.0-or-later

/// Runs the builtins a `VirtualMachine` hands it.
///
/// The machine passes itself in, so a provider reads arguments from `machine.globals`, writes the
/// result with `machine.globals.setReturnValue(_:)` and changes entities through the machine.
/// Builtins the machine implements itself are reached with `machine.performOwnBuiltin(_:)`;
/// a provider calls that for every builtin it does not override.
public protocol BuiltinProvider {
    /// Runs one builtin. `machine.argumentCount` says how many parameters the caller passed.
    mutating func call(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault)

    /// Called after a `storeThroughPointer` instruction changes an entity field. The default
    /// does nothing; trace tools record the write.
    mutating func didStore(_ opcode: Opcode, entity: EntityID, fieldOffset: Int, machine: VirtualMachine)
}

extension BuiltinProvider {
    public mutating func didStore(_ opcode: Opcode, entity: EntityID, fieldOffset: Int, machine: VirtualMachine) {}
}

/// Provides only the builtins the virtual machine implements itself. Any other builtin is
/// reported as unavailable. Useful for tools and tests that run QuakeC without a server.
public struct StandardBuiltins: BuiltinProvider {
    public init() {}

    public mutating func call(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        try machine.performOwnBuiltin(builtin)
    }
}

/// A provider that runs a level's spawn functions by wrapping `LevelBuiltins`, as a server does.
public protocol LevelBuiltinHost: BuiltinProvider {
    var levelBuiltins: LevelBuiltins { get set }
}
