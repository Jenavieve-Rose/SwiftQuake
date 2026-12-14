// SPDX-License-Identifier: GPL-2.0-or-later
// Execution order follows id Software's WinQuake cmd.c (Cbuf_Execute, Cmd_ExecuteString), cvar.c and keys.c.
import QuakeFoundation

/// Runs console text: built-in commands, registered commands, aliases and variable assignments.
///
/// A line's first word is looked up as WinQuake does: commands first (built-in, then registered),
/// then aliases, then variables. Registered commands, such as `+forward` or `map`, are handed to
/// the caller. Output is the console text WinQuake would print, newlines included.
///
/// The interpreter owns the pending command text (a ``CommandBuffer``), the aliases, the console
/// variables and the key bindings. Text goes in with ``enqueue(_:)`` or ``enqueueFirst(_:)`` and runs when
/// ``execute(forwarding:)`` is called, normally once per frame. The built-in commands are in
/// `CommandInterpreter+BuiltIns.swift`, and tab completion is in `CommandInterpreter+Completion.swift`.
///
/// ```swift
/// var interpreter = CommandInterpreter()
/// interpreter.registerCommand("map")
/// interpreter.enqueue("sensitivity 5; map e1m1")
/// let text = interpreter.execute { command in
///     command.name == "map" ? "loading \(command.arguments[0])\n" : ""
/// }
/// ```
public struct CommandInterpreter: Sendable {
    /// The most alias and script expansions one execution pass allows before it counts as runaway recursion.
    ///
    /// WinQuake has no limit and hangs on `alias loop loop`.
    public static let expansionLimit = 4096
    /// The longest alias name in bytes: `Cmd_Alias_f` rejects names of `MAX_ALIAS_NAME` (32) bytes or more.
    public static let maximumAliasNameLength = 31

    /// An alias as `alias` stores it: the name as typed and the expansion with its newline.
    ///
    /// ``CommandInterpreter`` keeps its aliases newest first in `aliases`. When a line's first word matches
    /// an alias name (ignoring case), the expansion is inserted ahead of the pending lines.
    struct Alias: Sendable {
        /// The alias name as typed.
        let name: String

        /// The text the alias runs, ending with the newline that `alias` appends.
        let expansion: String
    }

    /// The console variables and their current values.
    ///
    /// Registered commands change them through ``CommandContext/variables``; callers outside the module
    /// use ``setVariable(_:to:)`` or ``setVariable(named:to:)``.
    public private(set) var variables: ConsoleVariables

    /// The key bindings that `bind`, `unbind` and `unbindall` edit.
    public private(set) var bindings: KeyBindings

    /// The launch command line without the program name.
    ///
    /// `stuffcmds` runs its `+command` parts.
    public var launchArguments: [String] = []

    /// Where `exec` reads script files from.
    public var scripts: any ScriptSource

    /// The aliases, newest first, as WinQuake links each new alias at the head of its list.
    var aliases: [Alias] = []

    /// The command text waiting to run.
    var buffer = CommandBuffer()

    /// Lower-cased names of commands the caller handles.
    private var registeredCommands: Set<String> = []

    /// How many times alias, `exec` or `stuffcmds` text has been inserted during the current pass.
    ///
    /// ``executeWithContext(running:)`` resets it at the start of each pass and compares it with
    /// ``expansionLimit``.
    private var expansionCount = 0

    /// Creates an interpreter with an empty buffer and no aliases.
    ///
    /// - Parameters:
    ///   - variables: The registered variables. The default holds the engine's own variables.
    ///   - bindings: The key bindings. The default has none.
    ///   - scripts: Where `exec` finds script files. The default finds none.
    public init(
        variables: ConsoleVariables = ConsoleVariables(),
        bindings: KeyBindings = KeyBindings(),
        scripts: any ScriptSource = NoScripts()
    ) {
        self.variables = variables
        self.bindings = bindings
        self.scripts = scripts
    }

    /// Adds console text after what is pending, as `Cbuf_AddText` does.
    ///
    /// - Parameter text: One or more lines of console text, separated by newlines or semicolons.
    /// - Returns: `true` if the text was added; `false` if it doesn't fit in the buffer.
    @discardableResult
    public mutating func enqueue(_ text: String) -> Bool {
        buffer.append(text)
    }

    /// Adds console text ahead of what is pending, as `exec` does.
    ///
    /// - Parameter text: One or more lines of console text.
    /// - Returns: `true` if the text was added; `false` if it doesn't fit in the buffer.
    @discardableResult
    public mutating func enqueueFirst(_ text: String) -> Bool {
        buffer.prepend(text)
    }

    /// Makes a command name reach the caller.
    ///
    /// Like `Cmd_AddCommand`, it refuses a name that is already a variable or a command, built-in or
    /// registered. Names are compared ignoring case.
    ///
    /// - Parameter name: The command name, such as `map`.
    /// - Returns: `true` if the name was registered; `false` if it was already taken.
    @discardableResult
    public mutating func registerCommand(_ name: String) -> Bool {
        let key = name.lowercased()
        guard !variables.isRegistered(name), !Self.builtInNames.contains(key), !registeredCommands.contains(key)
        else { return false }
        registeredCommands.insert(key)
        return true
    }

    /// The lower-cased names of the commands registered with ``registerCommand(_:)``.
    var registeredCommandNames: Set<String> { registeredCommands }

    /// Returns `true` if `name` was registered with ``registerCommand(_:)``; otherwise, `false`.
    ///
    /// Built-in commands aren't included, and the comparison ignores case.
    ///
    /// - Parameter name: The command name to look for.
    /// - Returns: Whether the caller handles a command of that name.
    public func isCommandRegistered(_ name: String) -> Bool {
        registeredCommands.contains(name.lowercased())
    }

    /// Registers a variable at its default value, as `Cvar_RegisterVariable` does.
    ///
    /// - Parameter variable: The variable to add.
    /// - Returns: `true` if it was registered; `false` if the name is already a command or a variable.
    @discardableResult
    public mutating func registerVariable(_ variable: ConsoleVariable) -> Bool {
        guard !registeredCommands.contains(variable.name.lowercased()) else { return false }
        return variables.register(variable)
    }

    /// Assigns a registered variable by name, as `Cvar_Set` does.
    ///
    /// - Parameters:
    ///   - name: The variable's name. It is case-sensitive.
    ///   - value: The new value as text.
    /// - Returns: `true` if the variable exists and was assigned; `false` for an unknown name.
    @discardableResult
    public mutating func setVariable(named name: String, to value: String) -> Bool {
        variables.set(name, to: value)
    }

    /// Runs pending lines until the buffer empties or a `wait` defers the rest to the next frame.
    ///
    /// ```swift
    /// let text = interpreter.execute { command in
    ///     "ran \(command.name)\n"
    /// }
    /// ```
    ///
    /// - Parameter handle: A closure called for each registered command as it runs, with the command; it
    ///   returns the console text the command prints.
    /// - Returns: The console text printed while executing.
    public mutating func execute(forwarding handle: (ConsoleCommand) -> String = { _ in "" }) -> String {
        executeWithContext { command, _ in handle(command) }
    }

    /// Runs pending lines like ``execute(forwarding:)``, giving each registered command the
    /// variables to read or change and a place to append console text, which runs later in the
    /// same pass as `Cbuf_AddText` text does.
    ///
    /// The pass ends when the buffer is empty, when `wait` runs, or when alias and script expansions
    /// exceed ``expansionLimit``; in that case the buffer is cleared and `Stopped recursive command
    /// expansion` is printed. A first word that is no command, alias or variable prints `Unknown command`.
    ///
    /// ```swift
    /// let text = interpreter.executeWithContext { command, context in
    ///     context.appendedText = "echo done\n"
    ///     return ""
    /// }
    /// ```
    ///
    /// - Parameter handle: A closure called for each registered command as it runs. Its arguments are the
    ///   command and a ``CommandContext`` it may change; its result is the console text the command
    ///   prints. Changes to the context's variables are kept after it returns.
    /// - Returns: The console text printed while executing.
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

    /// The text WinQuake writes to `config.cfg`: key bindings, then archived variables, one per line.
    public var archivedConfiguration: String {
        (bindings.archivedLines + variables.archivedAssignments).map { $0 + "\n" }.joined()
    }

    // MARK: Shared by the built-in commands

    /// What a built-in command tells the execution loop to do next.
    ///
    /// Only `wait` returns ``waitForNextFrame``; every other command returns ``continue``.
    enum Outcome {
        /// Carry on with the next pending line.
        case `continue`

        /// Stop the pass and leave the rest of the buffer for the next frame (`wait`).
        case waitForNextFrame
    }

    /// Inserts text ahead of the pending lines, as `Cbuf_InsertText` does for aliases, `exec` and `stuffcmds`.
    ///
    /// WinQuake drops text that cannot fit with an overflow message, and stops with a fatal error when
    /// the pending text no longer fits after it. Here both cases drop the inserted text with the message.
    ///
    /// - Parameters:
    ///   - text: The lines to run next.
    ///   - output: The console text of the pass; `Cbuf_AddText: overflow` is appended when the text doesn't fit.
    mutating func insert(_ text: String, output: inout String) {
        expansionCount += 1
        if !buffer.prepend(text) { output += "Cbuf_AddText: overflow\n" }
    }

    /// Adds text after the pending lines, as `Cbuf_AddText` does when called from inside a command.
    ///
    /// - Parameters:
    ///   - text: The lines to run after everything pending.
    ///   - output: The console text of the pass; `Cbuf_AddText: overflow` is appended when the text doesn't fit.
    private mutating func insertAtEnd(_ text: String, output: inout String) {
        if !buffer.append(text) { output += "Cbuf_AddText: overflow\n" }
    }

    /// Binds `key` to `command`.
    ///
    /// - Parameters:
    ///   - key: The key to bind.
    ///   - command: The console text the key runs.
    public mutating func bind(_ key: Key, to command: String) { bindings.bind(key, to: command) }
    /// Removes the binding of `key`.
    ///
    /// - Parameter key: The key to unbind.
    public mutating func unbind(_ key: Key) { bindings.unbind(key) }
    /// Removes every key binding.
    mutating func unbindAll() { bindings.unbindAll() }

    /// Prints a variable, or assigns its first argument, as `Cvar_Command` does.
    ///
    /// - Parameters:
    ///   - command: A line whose name might be a variable.
    ///   - output: The console text of the pass; the variable's current value is appended when `command`
    ///     has no arguments.
    /// - Returns: `true` if the name is a registered variable; `false` otherwise.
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
    /// Returns `true` if the strings are equal when case is ignored; otherwise, `false`.
    ///
    /// This follows `Q_strcasecmp`.
    ///
    /// - Parameter other: The string to compare with.
    /// - Returns: Whether the two strings differ at most in case.
    func caseInsensitivelyEquals(_ other: String) -> Bool {
        lowercased() == other.lowercased()
    }
}

/// What a registered command may change while the interpreter runs it.
///
/// ``CommandInterpreter/executeWithContext(running:)`` passes one to the caller's closure for each
/// registered command. It starts with a copy of the interpreter's variables, which the interpreter takes
/// back when the closure returns, and an empty ``appendedText``.
///
/// ```swift
/// _ = interpreter.executeWithContext { command, context in
///     context.variables.set("sensitivity", to: "4")
///     return ""
/// }
/// ```
public struct CommandContext: Sendable {
    /// A copy of the interpreter's variables; changes made to it replace the interpreter's when the command returns.
    public var variables: ConsoleVariables

    /// Console text to add after everything pending (`Cbuf_AddText`).
    public var appendedText = ""

    /// Creates a context holding `variables`.
    ///
    /// - Parameter variables: The variables the command reads and changes.
    public init(variables: ConsoleVariables) {
        self.variables = variables
    }
}
