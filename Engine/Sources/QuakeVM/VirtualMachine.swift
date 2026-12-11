// SPDX-License-Identifier: GPL-2.0-or-later
// Execution follows id Software's WinQuake pr_exec.c (PR_ExecuteProgram, PR_EnterFunction,
// PR_LeaveFunction).
import QuakeFoundation

/// Runs a QuakeC program: owns its globals, entities and strings, and executes functions.
///
/// One `VirtualMachine` belongs to one server; it is a value, so a copy is a full snapshot.
/// Builtins are run by a `BuiltinProvider` passed to `execute(_:builtins:)`, which receives the
/// machine itself so it can read arguments and change state.
public struct VirtualMachine: Sendable {
    /// WinQuake's `runaway` counter: one call may run fewer statements than this.
    public static let statementBudget = 100_000
    /// WinQuake's `MAX_STACK_DEPTH`. The engine's own call takes one of the frames.
    public static let maximumCallDepth = EngineProfile.classic.limits.callDepth.capacity
    /// WinQuake's `LOCALSTACK_SIZE`: words of caller locals saved across nested calls.
    public static let localStackCapacity = EngineProfile.classic.limits.localStack.capacity

    public let program: QuakeProgram
    /// The caps of the profile the machine runs under: call depth, local stack and entities.
    public let limits: EngineLimits
    public var globals: GlobalMemory
    public var entities: EntityStore
    public var strings: StringTable
    /// Shared with the rest of the engine so the C and Swift random sequences stay identical.
    public var random = QuakeRandomGenerator()
    /// WinQuake's `sv.state == ss_active`: once set, the world entity can no longer be changed
    /// and precaching is an error.
    public var isLevelActive = false
    /// How many parameters the current builtin call received (`pr_argc`).
    public private(set) var argumentCount = 0
    /// Set by the `traceon` builtin; tools may print statements while it is on.
    public internal(set) var isTracing = false
    /// ED_ParseEpair's `string[128]`: an uninitialised stack buffer that keeps the previous vector's text, which
    /// a vector with fewer than three numbers reads past its own end into. See `EntityFieldParser`.
    var vectorParseBuffer = [UInt8](repeating: 0, count: 128)

    let systemGlobals: SystemGlobals
    let systemFields: SystemFields

    struct CallFrame: Sendable {
        let function: Int
        let savedLocalCount: Int
        /// Where the caller resumes, or `nil` for the engine's own call.
        let returnStatement: Int?
    }

    private var callStack: [CallFrame] = []
    private var localStack: [UInt32] = []

    /// A fresh machine with the program's initial globals, the world and `clientSlots` players.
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

    /// Runs a QuakeC function to completion. Builtins it calls go to `builtins`.
    ///
    /// A builtin may call `execute` again (touch and think functions do); each call has its own
    /// statement budget. A fault abandons every frame, as `PR_RunError` does.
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

    /// PR_EnterFunction: save the callee's locals, copy the parameters in, and return its first
    /// statement. Builtins never get here.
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

    /// PR_LeaveFunction: restore the caller's view of the locals and return where it resumes.
    private mutating func leave() -> Int? {
        let frame = callStack.removeLast()
        let locals = program.functions[frame.function].locals
        globals.words.replaceSubrange(locals, with: localStack.suffix(frame.savedLocalCount))
        localStack.removeLast(frame.savedLocalCount)
        return frame.returnStatement
    }

    /// Runs one builtin for a `call` instruction.
    mutating func callBuiltin(
        number: Int, argumentCount: Int, builtins: inout some BuiltinProvider
    ) throws(VirtualMachineError.Fault) {
        guard let builtin = Builtin(rawValue: number) else { throw .invalidBuiltin(number) }
        guard builtin.provider != .none else { throw .unassignedBuiltin(number) }
        self.argumentCount = argumentCount
        try builtins.call(builtin, machine: &self)
    }
}
