// SPDX-License-Identifier: GPL-2.0-or-later
// Fault messages follow id Software's WinQuake pr_exec.c (PR_RunError) and pr_cmds.c.

/// A fault while running QuakeC, with the function and statement that raised it.
///
/// WinQuake reports these with `PR_RunError`, which prints the statement and a stack trace and
/// then ends the level. The host turns this error into a console message and a disconnect.
///
/// ``VirtualMachine/execute(_:builtins:)`` wraps every ``Fault`` in one of these, adding the name of the
/// QuakeC function that was running and the index of the statement. Code that only needs the cause
/// reads ``fault``; code that prints a message uses ``description``, which puts the three together.
///
/// ```swift
/// do {
///     try machine.execute(function, builtins: &builtins)
/// } catch {
///     print(error)  // for example "NULL function in PlayerPreThink at statement 12"
/// }
/// ```
public struct VirtualMachineError: Error, Equatable, Sendable, CustomStringConvertible {
    /// What went wrong, independent of where.
    ///
    /// Builtins and the interpreter's helpers throw a `Fault` directly. It carries no location, because
    /// ``VirtualMachine/execute(_:builtins:)`` adds that when it wraps the fault in a
    /// ``VirtualMachineError``.
    public enum Fault: Error, Equatable, Sendable, CustomStringConvertible {
        /// One call used up its budget of `limit` statements without returning (WinQuake's
        /// `runaway loop error`).
        case runawayLoop(limit: Int)

        /// The call stack is full: `limit` is the number of frames it holds, one of them the engine's
        /// own call.
        case callStackOverflow(limit: Int)

        /// Saving the caller's locals would take the locals stack past `limit` words.
        case localStackOverflow(limit: Int)

        /// A `call` instruction named the null function reference.
        case nullFunctionCall

        /// A function index that isn't a bytecode function the program can run.
        ///
        /// The value is the offending index into the program's function table.
        case invalidFunction(Int)

        /// A builtin call number that matches no ``Builtin``.
        case invalidBuiltin(Int)

        /// A call to a builtin slot that WinQuake leaves unassigned.
        case unassignedBuiltin(Int)

        /// A builtin that the current provider cannot run, such as a world query before Phase 6.
        case builtinUnavailable(Builtin)

        /// An entity number that doesn't name an entity in the store.
        case invalidEntity(Int)

        /// A field offset that lies outside an entity's fields.
        case invalidField(Int)

        /// An entity-field pointer value that doesn't point into the entity store.
        case invalidPointer(UInt32)

        /// A string offset that doesn't lie in the string table.
        case invalidString(Int)

        /// A jump or call that left the program's statement list; the value is the statement index.
        case statementOutOfRange(Int)

        /// An attempt to change the world entity after the level became active.
        case assignmentToWorld

        /// The entity store is full, so no entity can be spawned (WinQuake's `ED_Alloc` error).
        case noFreeEntities

        /// The program lacks a global or field the engine needs; the value is its name.
        case missingDefinition(String)

        /// A global or field the engine needs has a different type than expected.
        ///
        /// `name` is the definition's name and `found` the type the program gave it.
        case wrongType(name: String, found: QuakeCType)

        /// QuakeC called `error`, `objerror` or `break`, or a builtin rejected its arguments.
        case programError(String)

        public var description: String {
            switch self {
            case .runawayLoop(let limit): "runaway loop error: more than \(limit) statements"
            case .callStackOverflow(let limit): "stack overflow: more than \(limit) nested calls"
            case .localStackOverflow(let limit): "locals stack overflow: more than \(limit) saved words"
            case .nullFunctionCall: "NULL function"
            case .invalidFunction(let index): "invalid function \(index)"
            case .invalidBuiltin(let number): "Bad builtin call number \(number)"
            case .unassignedBuiltin(let number): "unimplemented builtin \(number)"
            case .builtinUnavailable(let builtin): "builtin \(builtin.quakeCName) is not available here"
            case .invalidEntity(let entity): "invalid entity \(entity)"
            case .invalidField(let offset): "invalid field offset \(offset)"
            case .invalidPointer(let pointer): "invalid entity field pointer \(pointer)"
            case .invalidString(let offset): "invalid string offset \(offset)"
            case .statementOutOfRange(let index): "statement \(index) is outside the program"
            case .assignmentToWorld: "assignment to world entity"
            case .noFreeEntities: "ED_Alloc: no free edicts"
            case .missingDefinition(let name): "the program does not define \(name)"
            case .wrongType(let name, let found): "\(name) has type \(found)"
            case .programError(let message): message
            }
        }
    }

    /// The cause of the error.
    public let fault: Fault

    /// The QuakeC function that was running, or `nil` when the fault happened before any did.
    public let function: String?

    /// The index of the statement that was running, or `nil` when it isn't known.
    public let statement: Int?

    /// Creates an error that reports `fault` at a place in the program.
    ///
    /// ```swift
    /// let error = VirtualMachineError(.nullFunctionCall, function: "think", statement: 4)
    /// print(error)  // "NULL function in think at statement 4"
    /// ```
    ///
    /// - Parameters:
    ///   - fault: The cause.
    ///   - function: The name of the QuakeC function that was running, or `nil` if none was.
    ///   - statement: The index of the statement that was running, or `nil` if it isn't known.
    public init(_ fault: Fault, function: String? = nil, statement: Int? = nil) {
        self.fault = fault
        self.function = function
        self.statement = statement
    }

    public var description: String {
        guard let function else { return fault.description }
        return "\(fault) in \(function)" + (statement.map { " at statement \($0)" } ?? "")
    }
}
