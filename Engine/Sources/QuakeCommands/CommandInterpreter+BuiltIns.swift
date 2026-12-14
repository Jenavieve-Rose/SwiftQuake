// SPDX-License-Identifier: GPL-2.0-or-later
// Commands and their messages follow id Software's WinQuake cmd.c and keys.c.
import QuakeFoundation

extension CommandInterpreter {
    /// The lower-case names of the commands the interpreter runs itself.
    ///
    /// These are the commands WinQuake's `Cmd_Init` and `Key_Init` register, and vkQuake's `cvarlist`. `cmd`,
    /// which forwards text to the server, isn't one of them: it arrives with the client. A built-in is found
    /// before a registered command, an alias or a variable of the same name, and ``registerCommand(_:)``
    /// refuses these names.
    static let builtInNames: Set<String> = [
        "stuffcmds", "exec", "echo", "alias", "wait", "bind", "unbind", "unbindall", "cvarlist",
    ]

    /// Runs `command` if it is a built-in; returns `nil` otherwise.
    ///
    /// The name is matched without regard to case. The built-ins, with the C function each
    /// follows (WinQuake's, except for `cvarlist`), are:
    ///
    /// - `wait` (`Cmd_Wait_f`): Stops this pass, so the rest of the buffer runs next frame.
    /// - `echo` (`Cmd_Echo_f`): Prints each argument followed by a space, then a newline.
    /// - `alias` (`Cmd_Alias_f`): Defines an alias, or lists the aliases when it has no arguments.
    /// - `exec` (`Cmd_Exec_f`): Inserts a script from ``scripts`` ahead of the pending text.
    /// - `stuffcmds` (`Cmd_StuffCmds_f`): Inserts the `+command` parts of ``launchArguments``.
    /// - `bind` (`Key_Bind_f`): Binds a key to console text, or prints what a key is bound to.
    /// - `unbind` (`Key_Unbind_f`): Empties one key's binding.
    /// - `unbindall` (`Key_Unbindall_f`): Empties every binding.
    /// - `cvarlist` (`Cvar_List_f` in `vkQuake/cvar.c`): Lists the registered variables, or only those whose
    ///   names begin with its first argument (see ``ConsoleVariables/listing(beginningWith:)``).
    ///
    /// `exec`, `stuffcmds`, `bind` and `unbind` print WinQuake's usage line instead of running when they have
    /// the wrong number of arguments.
    ///
    /// - Parameters:
    ///   - command: The tokenized line to run.
    ///   - output: The console text of this pass. The command's messages are added to its end.
    /// - Returns: ``Outcome/waitForNextFrame`` for `wait`, ``Outcome/continue`` for any other
    ///   built-in, or `nil` when `command` isn't a built-in and nothing was done.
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

    /// Runs the `alias` command: defines or redefines an alias, or lists them all.
    ///
    /// This follows WinQuake's `Cmd_Alias_f` (`cmd.c`):
    ///
    /// - With no arguments, it prints `Current alias commands:` and then every alias, newest first,
    ///   as `name : expansion`.
    /// - A name longer than ``maximumAliasNameLength`` bytes prints `Alias name is too long` and
    ///   defines nothing.
    /// - Otherwise the remaining arguments become the expansion: each one followed by a space, then
    ///   a newline. The C loop means to leave the space off the last word, but its test is always
    ///   true, so every word keeps one.
    ///
    /// An alias whose name matches an existing one exactly, case included, replaces it in place. Any
    /// other alias goes to the front of ``aliases``.
    ///
    /// - Parameters:
    ///   - arguments: The words after `alias`: the alias's name, then the words of its expansion.
    ///   - output: The console text of this pass. The list or the error message is added to its end.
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

    /// Runs the `exec` command: inserts a script's text ahead of the pending lines.
    ///
    /// This follows WinQuake's `Cmd_Exec_f` (`cmd.c`). The script comes from ``scripts``. When it is
    /// found, `execing` and its name are printed and the text is inserted with
    /// ``insert(_:output:)``, so the whole script runs before the line after the `exec`. When it
    /// isn't found, `couldn't exec` and the name are printed. Anything but exactly one argument
    /// prints the usage line.
    ///
    /// - Parameters:
    ///   - arguments: The words after `exec`: the script's name, such as `config.cfg`.
    ///   - output: The console text of this pass. The command's messages are added to its end.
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

    /// Runs the `bind` command: binds a key to console text, or prints the key's binding.
    ///
    /// This follows WinQuake's `Key_Bind_f` (`keys.c`):
    ///
    /// - With a key and a command, it binds the key. A command of several words must be quoted, so
    ///   that it arrives as one argument.
    /// - With only a key, it prints `"key" = "command"`, or `"key" is not bound` for a key that has
    ///   never been bound. A key that `unbind` emptied prints an empty command.
    /// - With any other number of arguments, it prints the usage line.
    /// - A name that ``Key/init(name:)`` doesn't know prints `isn't a valid key`.
    ///
    /// - Parameters:
    ///   - arguments: The words after `bind`: the key's name, then optionally the text to bind.
    ///   - output: The console text of this pass. The command's messages are added to its end.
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

    /// Returns the console text that `stuffcmds` inserts for a launch command line.
    ///
    /// As in WinQuake's `Cmd_StuffCmds_f` (`cmd.c`), the arguments are joined with spaces, and each
    /// `+` in the result starts a command that runs until the next `+` or `-`, or to the end. Each
    /// command is followed by a newline. Everything outside a command, such as `-game test`, is left
    /// out.
    ///
    /// The search for `+` and `-` doesn't look at word boundaries, so a `-` inside a word also ends
    /// a command: `+echo big-ish` gives `echo big`.
    ///
    /// ```swift
    /// CommandInterpreter.launchCommands(fromArguments: ["-game", "test", "+map", "e1m1", "-dev"])
    /// // "map e1m1 \n"
    /// ```
    ///
    /// - Parameter arguments: The launch command line without the program's name, one word in each
    ///   element.
    /// - Returns: The commands, each ended by a newline, or an empty string when no argument holds
    ///   a `+`.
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
