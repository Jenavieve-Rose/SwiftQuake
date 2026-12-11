// SPDX-License-Identifier: GPL-2.0-or-later
// Commands and their messages follow id Software's WinQuake cmd.c and keys.c.
import QuakeFoundation

extension CommandInterpreter {
    /// Commands WinQuake's `Cmd_Init` and `Key_Init` register, and vkQuake's `cvarlist`. `cmd`, which forwards
    /// text to the server, arrives with the client.
    static let builtInNames: Set<String> = [
        "stuffcmds", "exec", "echo", "alias", "wait", "bind", "unbind", "unbindall", "cvarlist",
    ]

    /// Runs a built-in command, or returns `nil` when the name is not one.
    mutating func run(_ command: ConsoleCommand, output: inout String) -> Outcome? {
        let arguments = command.arguments
        switch command.name.lowercased() {
        case "wait":
            return .waitForNextFrame
        case "echo":
            output += arguments.map { $0 + " " }.joined() + "\n"
        case "alias":
            defineAlias(arguments, output: &output)
        case "exec":
            runScript(arguments, output: &output)
        case "stuffcmds":
            guard arguments.isEmpty else {
                output += "stuffcmds : execute command line parameters\n"
                break
            }
            let commands = Self.launchCommands(fromArguments: launchArguments)
            if !commands.isEmpty { insert(commands, output: &output) }
        case "bind":
            runBind(arguments, output: &output)
        case "unbind":
            guard arguments.count == 1 else {
                output += "unbind <key> : remove commands from a key\n"
                break
            }
            guard let key = Key(name: arguments[0]) else {
                output += "\"\(arguments[0])\" isn't a valid key\n"
                break
            }
            unbind(key)
        case "unbindall":
            unbindAll()
        case "cvarlist":
            output += variables.listing(beginningWith: arguments.first)
        default:
            return nil
        }
        return .continue
    }

    private mutating func defineAlias(_ arguments: [String], output: inout String) {
        guard let name = arguments.first else {
            output += "Current alias commands:\n"
            output += aliases.map { "\($0.name) : \($0.expansion)\n" }.joined()
            return
        }
        guard name.utf8.count <= Self.maximumAliasNameLength else {
            output += "Alias name is too long\n"
            return
        }
        // The C loop's test `i != c` is always true, so every word keeps a trailing space.
        let expansion = arguments.dropFirst().map { $0 + " " }.joined() + "\n"
        let alias = Alias(name: name, expansion: expansion)
        if let index = aliases.firstIndex(where: { $0.name == name }) {
            aliases[index] = alias
        } else {
            aliases.insert(alias, at: 0)
        }
    }

    private mutating func runScript(_ arguments: [String], output: inout String) {
        guard arguments.count == 1 else {
            output += "exec <filename> : execute a script file\n"
            return
        }
        guard let script = scripts.script(named: arguments[0]) else {
            output += "couldn't exec \(arguments[0])\n"
            return
        }
        output += "execing \(arguments[0])\n"
        insert(script, output: &output)
    }

    private mutating func runBind(_ arguments: [String], output: inout String) {
        guard arguments.count == 1 || arguments.count == 2 else {
            output += "bind <key> [command] : attach a command to a key\n"
            return
        }
        guard let key = Key(name: arguments[0]) else {
            output += "\"\(arguments[0])\" isn't a valid key\n"
            return
        }
        guard arguments.count == 2 else {
            if let command = bindings[key] {
                output += "\"\(arguments[0])\" = \"\(command)\"\n"
            } else {
                output += "\"\(arguments[0])\" is not bound\n"
            }
            return
        }
        bind(key, to: arguments[1])
    }

    /// The text `stuffcmds` inserts: each `+` in the joined command line starts a command that runs
    /// until the next `+` or `-`, so `+map e1m1 -dev` gives `map e1m1 \n`.
    public static func launchCommands(fromArguments arguments: [String]) -> String {
        let text = Array(arguments.joined(separator: " ").utf8)
        var commands: [UInt8] = []
        var index = 0
        while index < text.count {
            defer { index += 1 }
            guard text[index] == UInt8(ascii: "+") else { continue }
            let start = index + 1
            let end = text[start...].firstIndex { $0 == UInt8(ascii: "+") || $0 == UInt8(ascii: "-") } ?? text.count
            commands += text[start..<end] + [UInt8(ascii: "\n")]
            index = end - 1
        }
        return String(decoding: commands, as: UTF8.self)
    }
}
