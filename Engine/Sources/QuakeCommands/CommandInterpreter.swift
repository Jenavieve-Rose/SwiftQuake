// SPDX-License-Identifier: GPL-2.0-or-later
// Execution order follows id Software's WinQuake cmd.c (Cbuf_Execute, Cmd_ExecuteString), cvar.c and keys.c.
import QuakeFoundation

/// Runs console text: built-in commands, registered commands, aliases and variable assignments.
///
/// A line's first word is looked up as WinQuake does: commands first (built-in, then registered),
/// then aliases, then variables. Registered commands, such as `+forward` or `map`, are handed to
/// the caller. Output is the console text WinQuake would print, newlines included.
public struct CommandInterpreter: Sendable {
    /// Alias and script expansions in one call before expansion is treated as runaway recursion.
    /// WinQuake has no limit and hangs on `alias loop loop`.
    public static let expansionLimit = 4096
    /// `Cmd_Alias_f` rejects alias names of `MAX_ALIAS_NAME` (32) bytes or more.
    public static let maximumAliasNameLength = 31

    /// An alias as `alias` stores it: the name as typed and the expansion with its newline.
    struct Alias: Sendable {
        let name: String
        let expansion: String
    }

    public private(set) var variables: ConsoleVariables
    public private(set) var bindings: KeyBindings
    /// The launch command line without the program name. `stuffcmds` runs its `+command` parts.
    public var launchArguments: [String] = []
    public var scripts: any ScriptSource

    /// Newest first, as WinQuake links each new alias at the head of its list.
    var aliases: [Alias] = []
    var buffer = CommandBuffer()
    /// Lower-cased names of commands the caller handles.
    private var registeredCommands: Set<String> = []
    private var expansionCount = 0

    public init(
        variables: ConsoleVariables = ConsoleVariables(),
        bindings: KeyBindings = KeyBindings(),
        scripts: any ScriptSource = NoScripts()
    ) {
        self.variables = variables
        self.bindings = bindings
        self.scripts = scripts
    }

    /// Adds console text after what is pending. Returns `false` when it does not fit in the buffer.
    @discardableResult
    public mutating func enqueue(_ text: String) -> Bool {
        buffer.append(text)
    }

    /// Adds console text ahead of what is pending, as `exec` does.
    @discardableResult
    public mutating func enqueueFirst(_ text: String) -> Bool {
        buffer.prepend(text)
    }

    /// Makes a command name reach the caller. Like `Cmd_AddCommand`, it refuses a name that is
    /// already a variable or a command.
    @discardableResult
    public mutating func registerCommand(_ name: String) -> Bool {
        let key = name.lowercased()
        guard !variables.isRegistered(name), !Self.builtInNames.contains(key), !registeredCommands.contains(key)
        else { return false }
        registeredCommands.insert(key)
        return true
    }

    var registeredCommandNames: Set<String> { registeredCommands }

    public func isCommandRegistered(_ name: String) -> Bool {
        registeredCommands.contains(name.lowercased())
    }

    public mutating func setVariable(_ variable: ConsoleVariable, to value: String) {
        variables.set(variable, to: value)
    }

    /// `Cvar_RegisterVariable`. Returns `false` when the name is taken.
    @discardableResult
    public mutating func registerVariable(_ variable: ConsoleVariable) -> Bool {
        guard !registeredCommands.contains(variable.name.lowercased()) else { return false }
        return variables.register(variable)
    }

    /// `Cvar_Set` on a registered variable. Returns `false` for an unknown name.
    @discardableResult
    public mutating func setVariable(named name: String, to value: String) -> Bool {
        variables.set(name, to: value)
    }

    /// Runs pending lines until the buffer empties or a `wait` defers the rest to the next frame.
    ///
    /// - Parameter handle: runs each registered command and returns the console text it prints.
    /// - Returns: the console text printed while executing.
    public mutating func execute(forwarding handle: (ConsoleCommand) -> String = { _ in "" }) -> String {
        executeWithContext { command, _ in handle(command) }
    }

    /// Runs pending lines like `execute(forwarding:)`, giving each registered command the
    /// variables to read or change and a place to append console text, which runs later in the
    /// same pass as `Cbuf_AddText` text does.
    public mutating func executeWithContext(
        running handle: (ConsoleCommand, inout CommandContext) -> String
    ) -> String {
        var output = ""
        expansionCount = 0
        while let line = buffer.removeNextLine() {
            guard let command = ConsoleCommand(words: CommandTokenizer.words(in: line)) else { continue }
            if runBuiltIn(command, output: &output) == .waitForNextFrame { break }
            if expansionCount > Self.expansionLimit {
                buffer.removeAll()
                output += "Stopped recursive command expansion\n"
                break
            }
        }
        return output

        func runBuiltIn(_ command: ConsoleCommand, output: inout String) -> Outcome {
            if let outcome = run(command, output: &output) { return outcome }
            if registeredCommands.contains(command.name.lowercased()) {
                var context = CommandContext(variables: variables)
                output += handle(command, &context)
                variables = context.variables
                if !context.appendedText.isEmpty { insertAtEnd(context.appendedText, output: &output) }
            } else if let alias = aliases.first(where: { $0.name.caseInsensitivelyEquals(command.name) }) {
                insert(alias.expansion, output: &output)
            } else if !runVariableCommand(command, output: &output) {
                output += "Unknown command \"\(command.name)\"\n"
            }
            return .continue
        }
    }

    /// The contents WinQuake writes to `config.cfg`: key bindings, then archived variables.
    public var archivedConfiguration: String {
        (bindings.archivedLines + variables.archivedAssignments).map { $0 + "\n" }.joined()
    }

    // MARK: Shared by the built-in commands

    enum Outcome {
        case `continue`, waitForNextFrame
    }

    /// Inserts text ahead of the pending lines, as `Cbuf_InsertText` does for aliases, `exec` and `stuffcmds`.
    ///
    /// WinQuake drops text that cannot fit with an overflow message, and stops with a fatal error when
    /// the pending text no longer fits after it. Here both cases drop the inserted text with the message.
    mutating func insert(_ text: String, output: inout String) {
        expansionCount += 1
        if !buffer.prepend(text) { output += "Cbuf_AddText: overflow\n" }
    }

    /// `Cbuf_AddText` from inside a command.
    private mutating func insertAtEnd(_ text: String, output: inout String) {
        if !buffer.append(text) { output += "Cbuf_AddText: overflow\n" }
    }

    public mutating func bind(_ key: Key, to command: String) { bindings.bind(key, to: command) }
    public mutating func unbind(_ key: Key) { bindings.unbind(key) }
    mutating func unbindAll() { bindings.unbindAll() }

    /// `Cvar_Command`: print a variable, or assign its first argument.
    private mutating func runVariableCommand(_ command: ConsoleCommand, output: inout String) -> Bool {
        guard let current = variables.value(named: command.name) else { return false }
        if let newValue = command.arguments.first {
            variables.set(command.name, to: newValue)
        } else {
            output += "\"\(command.name)\" is \"\(current)\"\n"
        }
        return true
    }
}

extension String {
    /// `Q_strcasecmp`: equal when only the case of ASCII letters differs.
    func caseInsensitivelyEquals(_ other: String) -> Bool {
        lowercased() == other.lowercased()
    }
}

/// What a registered command may change while the interpreter runs it.
public struct CommandContext: Sendable {
    public var variables: ConsoleVariables
    /// Console text to add after everything pending (`Cbuf_AddText`).
    public var appendedText = ""

    public init(variables: ConsoleVariables) {
        self.variables = variables
    }
}
