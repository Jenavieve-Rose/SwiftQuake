// SPDX-License-Identifier: GPL-2.0-or-later
// Execution follows id Software's WinQuake pr_exec.c (PR_ExecuteProgram, PR_EnterFunction,
// PR_LeaveFunction).
import QuakeFoundation

/// Runs a QuakeC program: owns its globals, entities and strings, and executes functions.
///
/// One `VirtualMachine` belongs to one server; it is a value, so a copy is a full snapshot.
/// Builtins are run by a `BuiltinProvider` passed to `execute(_:builtins:)`, which receives the
/// machine itself so it can read arguments and change state.
///
/// The machine holds the program (read-only) and the three stores QuakeC works on: ``globals`` (the
/// program's global variables and the parameter and return slots), ``entities`` (the fields of every
/// entity) and ``strings`` (the string table). While a function runs, a call stack and a stack of saved
/// locals let functions call each other; both are empty between calls to ``execute(_:builtins:)``. The
/// instruction set itself is in `VirtualMachine+Instructions.swift`, and the saved-game text form of
/// entities and globals in `VirtualMachine+SavedText.swift`.
///
/// The depth of the call stack, the size of the saved locals and the number of entities are capped by
/// ``limits``: WinQuake's values under the classic profile, vkQuake's under the extended one.
///
/// ```swift
/// var machine = VirtualMachine(program: program, clientSlots: 1)
/// var builtins = RecordingBuiltins()
/// if let main = machine.program.function(named: "main") {
///     try machine.execute(main, builtins: &builtins)
/// }
/// ```
public struct VirtualMachine: Sendable {
    /// WinQuake's `runaway` counter: one call may run fewer statements than this.
    public static let statementBudget = 100_000

    /// The depth of the call stack under the classic profile, as WinQuake's `MAX_STACK_DEPTH`.
    ///
    /// The engine's own call takes one of the frames. The depth this machine allows is in ``limits``.
    public static let maximumCallDepth = EngineProfile.classic.limits.callDepth.capacity

    /// The size of the local stack under the classic profile, as WinQuake's `LOCALSTACK_SIZE`.
    ///
    /// It counts the words of caller locals saved across nested calls. The size this machine allows is in
    /// ``limits``.
    public static let localStackCapacity = EngineProfile.classic.limits.localStack.capacity

    /// The compiled QuakeC program: its functions, statements, definitions and string pool.
    public let program: QuakeProgram

    /// The caps of the profile the machine runs under: call depth, local stack and entities.
    ///
    /// The machine checks the first two on every call, and ``entities`` is made with the third as its
    /// capacity. The other caps in the set aren't the machine's to check.
    public let limits: EngineLimits

    /// The program's global variables, including the return slot and the parameter slots.
    public var globals: GlobalMemory

    /// The fields of every entity.
    public var entities: EntityStore

    /// The strings the program can refer to: the program's own pool, then strings made at run time.
    public var strings: StringTable

    /// Shared with the rest of the engine so the C and Swift random sequences stay identical.
    public var random = QuakeRandomGenerator()

    /// A Boolean value that indicates whether the level is running (`sv.state == ss_active` in WinQuake).
    ///
    /// Once it is, the world entity can no longer be changed and precaching is an error.
    public var isLevelActive = false

    /// How many parameters the current builtin call received (`pr_argc`).
    public private(set) var argumentCount = 0

    /// A Boolean value that indicates whether QuakeC has turned tracing on with the `traceon` builtin.
    ///
    /// Tools may print statements while it is on.
    public internal(set) var isTracing = false

    /// ED_ParseEpair's `string[128]`: an uninitialised stack buffer that keeps the previous vector's text,
    /// which a vector with fewer than three numbers reads past its own end into.
    ///
    /// See `EntityFieldParser`.
    var vectorParseBuffer = [UInt8](repeating: 0, count: 128)

    /// The offsets of the globals the engine itself reads and writes, such as `time` and `self`.
    let systemGlobals: SystemGlobals

    /// The offsets of the entity fields the engine itself reads and writes, such as `nextthink`.
    let systemFields: SystemFields

    /// One function call in progress.
    ///
    /// ``enter(_:returningTo:)`` pushes a frame and ``leave()`` pops it.
    struct CallFrame: Sendable {
        /// The index of the running function in the program's function table.
        let function: Int

        /// How many words of the caller's locals were pushed on the local stack for this call.
        let savedLocalCount: Int

        /// Where the caller resumes, or `nil` for the engine's own call.
        let returnStatement: Int?
    }

    /// The calls in progress, outermost first; empty when no function is running.
    private var callStack: [CallFrame] = []

    /// The caller's locals saved by each call in ``callStack``, one frame's words after another.
    private var localStack: [UInt32] = []

    /// Creates a machine with the program's initial globals, the world and `clientSlots` players.
    ///
    /// ```swift
    /// let machine = VirtualMachine(program: program, clientSlots: 8, limits: .extended)
    /// ```
    ///
    /// - Parameters:
    ///   - program: The compiled QuakeC program to run.
    ///   - clientSlots: The number of entities after the world reserved for players.
    ///   - limits: The caps to run under, from the level's profile. The default is WinQuake's.
    public init(program: QuakeProgram, clientSlots: Int = 1, limits: EngineLimits = .classic) {
        self.program = program
        self.limits = limits
        globals = GlobalMemory(program.initialGlobals)
        entities = EntityStore(
            wordsPerEntity: program.wordsPerEntity, clientSlots: clientSlots, capacity: limits.entities.capacity)
        strings = StringTable(pool: program.stringPool)
        systemGlobals = SystemGlobals(program)
        systemFields = SystemFields(program)
    }

    /// The current `time` global, which stamps freed entities and `state` instructions.
    public var time: Float {
        systemGlobals.time.map { globals[$0] } ?? 0
    }

    /// The function running now, for error messages and traces.
    public var currentFunction: QuakeProgram.Function? {
        callStack.last.map { program.functions[$0.function] }
    }

    // MARK: Execution

    /// Runs a QuakeC function to completion.
    ///
    /// Builtins it calls go to `builtins`.
    ///
    /// A builtin may call `execute` again (touch and think functions do); each call has its own
    /// statement budget. A fault abandons every frame, as `PR_RunError` does.
    ///
    /// Set the `self`, `other` and parameter globals before the call, as WinQuake's callers do. The
    /// function's return value is left in the return slot of ``globals``.
    ///
    /// ```swift
    /// machine.globals[try require(machine.systemGlobals.selfEntity, "self")] = entity
    /// try machine.execute(think, builtins: &host)
    /// ```
    ///
    /// - Parameters:
    ///   - function: The QuakeC function to run.
    ///   - builtins: The provider that runs builtin functions the program calls.
    /// - Throws: ``VirtualMachineError`` with ``VirtualMachineError/Fault/nullFunctionCall`` if `function`
    ///   is null or isn't in the program, or any other fault the run raises, tagged with the function and
    ///   statement that raised it.
    public mutating func execute(
        _ function: FunctionReference, builtins: inout some BuiltinProvider
    ) throws(VirtualMachineError) {
        guard !function.isNone, program.functions.indices.contains(function.index) else {
            throw VirtualMachineError(.nullFunctionCall, function: currentFunction?.name)
        }
        let exitDepth = callStack.count
        var statement = 0
        do throws(VirtualMachineError.Fault) {
            statement = try enter(function.index, returningTo: nil)
            var budget = Self.statementBudget
            while true {
                budget -= 1
                guard budget > 0 else { throw .runawayLoop(limit: Self.statementBudget) }
                guard program.statements.indices.contains(statement) else { throw .statementOutOfRange(statement) }
                switch try perform(program.statements[statement], builtins: &builtins) {
                case .next:
                    statement += 1
                case .jump(let target):
                    statement = target
                case .call(let callee):
                    statement = try enter(callee, returningTo: statement + 1)
                case .return:
                    guard let resume = leave(), callStack.count > exitDepth else { return }
                    statement = resume
                }
            }
        } catch {
            let failure = VirtualMachineError(error, function: currentFunction?.name, statement: statement)
            callStack.removeAll()
            localStack.removeAll()
            throw failure
        }
    }

    /// Pushes a call frame for a bytecode function and returns its first statement (`PR_EnterFunction`).
    ///
    /// Saves the callee's locals on the local stack, then copies the parameters from the parameter
    /// slots into the locals. Builtins never get here.
    ///
    /// - Parameters:
    ///   - index: The function's index in the program's function table.
    ///   - resume: The statement to continue at when the function returns, or `nil` for the engine's own
    ///     call.
    /// - Returns: The index of the function's first statement.
    /// - Throws: ``VirtualMachineError/Fault/invalidFunction(_:)`` if the function isn't bytecode,
    ///   ``VirtualMachineError/Fault/callStackOverflow(limit:)`` or
    ///   ``VirtualMachineError/Fault/localStackOverflow(limit:)`` if the call would pass the stack depth or
    ///   local stack size in ``limits``.
    private mutating func enter(_ index: Int, returningTo resume: Int?) throws(VirtualMachineError.Fault) -> Int {
        let function = program.functions[index]
        guard case .bytecode(let firstStatement) = function.body else { throw .invalidFunction(index) }
        guard callStack.count + 1 < limits.callDepth.capacity else {
            throw .callStackOverflow(limit: limits.callDepth.capacity)
        }
        let locals = function.locals
        guard localStack.count + locals.count <= limits.localStack.capacity else {
            throw .localStackOverflow(limit: limits.localStack.capacity)
        }
        localStack.append(contentsOf: globals.words[locals])
        callStack.append(CallFrame(function: index, savedLocalCount: locals.count, returnStatement: resume))
        var destination = locals.lowerBound
        for (parameter, width) in function.parameterWidths.enumerated() {
            let source = GlobalMemory.parameterOffset(parameter)
            globals.words.replaceSubrange(
                destination..<destination + width, with: globals.words[source..<source + width])
            destination += width
        }
        return firstStatement
    }

    /// Pops the top call frame, restoring the caller's locals (`PR_LeaveFunction`).
    ///
    /// - Returns: The statement where the caller resumes, or `nil` for the engine's own call.
    private mutating func leave() -> Int? {
        let frame = callStack.removeLast()
        let locals = program.functions[frame.function].locals
        globals.words.replaceSubrange(locals, with: localStack.suffix(frame.savedLocalCount))
        localStack.removeLast(frame.savedLocalCount)
        return frame.returnStatement
    }

    /// Runs one builtin for a `call` instruction.
    ///
    /// Records `argumentCount` so the builtin can read it from ``argumentCount`` (WinQuake's `pr_argc`),
    /// then hands the call to `builtins`.
    ///
    /// - Parameters:
    ///   - number: The builtin's number, as the program's builtin function names it.
    ///   - argumentCount: How many parameters the `call` instruction passed.
    ///   - builtins: The provider that runs the builtin.
    /// - Throws: ``VirtualMachineError/Fault/invalidBuiltin(_:)`` if `number` names no builtin,
    ///   ``VirtualMachineError/Fault/unassignedBuiltin(_:)`` if its slot is unassigned, or any fault the
    ///   provider throws.
    mutating func callBuiltin(
        number: Int, argumentCount: Int, builtins: inout some BuiltinProvider
    ) throws(VirtualMachineError.Fault) {
        guard let builtin = Builtin(rawValue: number) else { throw .invalidBuiltin(number) }
        guard builtin.provider != .none else { throw .unassignedBuiltin(number) }
        self.argumentCount = argumentCount
        try builtins.call(builtin, machine: &self)
    }
}
