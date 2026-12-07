// SPDX-License-Identifier: GPL-2.0-or-later
// Execution order follows id Software's WinQuake cmd.c, cvar.c and keys.c.
import QuakeFoundation

/// Runs console text: built-in commands, aliases and variable assignments.
///
/// Commands the interpreter does not own, such as `map` or `+forward`, are forwarded to the caller.
public struct CommandInterpreter: Sendable {
    /// Lines executed in one call before expansion is treated as runaway recursion.
    public static let expansionLimit = 2048
    /// `Cmd_Alias_f` rejects alias names of 32 bytes or more.
    public static let maximumAliasNameLength = 31

    public private(set) var variables: ConsoleVariables
    public private(set) var bindings: KeyBindings
    /// Text run by `stuffcmds`: the `+command` arguments from the command line.
    public var launchCommands = ""
    public var scripts: any ScriptSource

    private var aliases: [String: String] = [:]
    private var buffer = CommandBuffer()

    public init(
        variables: ConsoleVariables = ConsoleVariables(),
        bindings: KeyBindings = KeyBindings(),
        scripts: any ScriptSource = NoScripts()
    ) {
        self.variables = variables
        self.bindings = bindings
        self.scripts = scripts
    }

    @discardableResult
    public mutating func enqueue(_ text: String) -> Bool {
        buffer.append(text)
    }

    @discardableResult
    public mutating func enqueueFirst(_ text: String) -> Bool {
        buffer.prepend(text)
    }

    public mutating func setVariable(_ variable: ConsoleVariable, to value: String) {
        variables.set(variable, to: value)
    }

    /// Runs pending lines until the buffer empties or a `wait` defers the rest to the next frame.
    ///
    /// - Parameter forward: receives each command the interpreter does not handle itself.
    /// - Returns: console output produced while executing, one entry per line.
    public mutating func execute(forwarding forward: (ConsoleCommand) -> Void) -> [String] {
        var output: [String] = []
        for _ in 0..<Self.expansionLimit {
            guard let line = buffer.removeNextLine() else { return output }
            guard let command = ConsoleCommand(words: CommandTokenizer.words(in: line)) else { continue }
            switch run(command, output: &output) {
            case .continue: continue
            case .waitForNextFrame: return output
            case .forward: forward(command)
            }
        }
        buffer.removeAll()
        output.append("Stopped recursive command expansion")
        return output
    }

    /// The contents written to `config.cfg`.
    public var archivedConfiguration: String {
        let lines = ["unbindall"] + bindings.archivedLines + variables.archivedAssignments
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Built-in commands

    private enum Outcome {
        case `continue`, waitForNextFrame, forward
    }

    private mutating func run(_ command: ConsoleCommand, output: inout [String]) -> Outcome {
        let arguments = command.arguments
        switch command.name.lowercased() {
        case "wait":
            return .waitForNextFrame
        case "echo":
            output.append(arguments.joined(separator: " "))
        case "alias" where arguments.isEmpty:
            output.append("Current alias commands:")
            output += aliases.sorted { $0.key < $1.key }.map { "\($0.key) : \($0.value)" }
        case "alias" where arguments[0].utf8.count > Self.maximumAliasNameLength:
            output.append("Alias name is too long")
        case "alias":
            aliases[arguments[0].lowercased()] = arguments.dropFirst().joined(separator: " ") + "\n"
        case "bind" where arguments.count >= 2:
            bindings.bind(arguments[0], to: arguments.dropFirst().joined(separator: " "))
        case "bind" where arguments.count == 1:
            output.append(bindings[arguments[0]] ?? "\"\(arguments[0])\" is not bound")
        case "unbind" where arguments.count == 1:
            bindings.unbind(arguments[0])
        case "unbindall":
            bindings.unbindAll()
        case "exec" where arguments.count == 1:
            runScript(named: arguments[0], output: &output)
        case "stuffcmds":
            if !buffer.prepend(launchCommands) { output.append("Launch commands exceed the command buffer") }
        default:
            return runAliasOrVariable(command, output: &output)
        }
        return .continue
    }

    private mutating func runScript(named name: String, output: inout [String]) {
        guard let script = scripts.script(named: name) else {
            output.append("Cannot load \(name)")
            return
        }
        if !buffer.prepend(script) { output.append("\(name) exceeds the command buffer") }
    }

    private mutating func runAliasOrVariable(_ command: ConsoleCommand, output: inout [String]) -> Outcome {
        if let expansion = aliases[command.name.lowercased()] {
            if !buffer.prepend(expansion) { output.append("Alias \(command.name) exceeds the command buffer") }
            return .continue
        }
        if let current = variables.value(named: command.name) {
            if let newValue = command.arguments.first {
                variables.set(command.name, to: newValue)
            } else {
                output.append("\"\(command.name)\" is \"\(current)\"")
            }
            return .continue
        }
        return .forward
    }
}
