// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeClient
import QuakeCommands
import QuakeServer
import Testing

@testable import QuakeHost

/// The declarative registry (2.0 Phase 12, T12.8) registers exactly what 1.x registered, in the same order, and
/// `cvarlist` lists that set.
@Suite("Console variable registry")
struct ConsoleVariableRegistryTests {
    /// 1.x's client list, as `LocalGame.register` held it before the registry: name, default, archived.
    private static let previousClientList: [(String, String, Bool)] = [
        ("_cl_name", "player", true),
        ("_cl_color", "0", true),
        ("cl_upspeed", "200", false),
        ("cl_forwardspeed", "200", true),
        ("cl_backspeed", "200", true),
        ("cl_sidespeed", "350", false),
        ("cl_movespeedkey", "2.0", false),
        ("cl_yawspeed", "140", false),
        ("cl_pitchspeed", "150", false),
        ("cl_anglespeedkey", "1.5", false),
        ("v_centermove", "0.15", false),
        ("v_centerspeed", "500", false),
        ("fraglimit", "0", false),
        ("timelimit", "0", false),
        ("noexit", "0", false),
        ("samelevel", "0", false),
        ("temp1", "0", false),
        ("registered", "1", false),
        ("viewsize", "100", true),
        ("gamma", "1", true),
        ("m_pitch", "0.022", true),
        ("m_yaw", "0.022", true),
        ("m_forward", "1", true),
        ("m_side", "0.8", true),
        ("lookspring", "0", true),
        ("lookstrafe", "0", true),
        ("scr_conspeed", "300", false),
        ("con_notifytime", "3", false),
        ("crosshair", "1", true),
        ("cl_crossx", "0", false),
        ("cl_crossy", "0", false),
        ("cl_wheelweapons", "1", true),
        ("hostname", "UNNAMED", false),
        ("vid_mode", "-1", false),
        ("_vid_default_mode_win", "\(VideoMode.defaultMode)", true),
        ("vid_integerscale", "0", true),
        ("vid_fullscreen", "0", false),
        ("vid_fill", "0", true),
        ("r_resolution", "0", true),
        ("scr_hudstyle", "0", true),
        ("scr_hudscale", "0", true),
        ("scr_sbaralpha", "0.75", true),
        ("sw_hudscale", "1", true),
        ("scr_showfps", "0", true),
        ("cl_smoothmotion", "1", true),
        ("snd_spatial", "0", true),
        ("vid_width", "0", false),
        ("vid_height", "0", false),
    ]

    private static var registered: CommandInterpreter {
        var interpreter = CommandInterpreter()
        LocalGame.register(on: &interpreter)
        return interpreter
    }

    @Test("the registry registers 1.x's variables in 1.x's order")
    func sameAsBefore() {
        let server = ServerVariable.allCases.map { ($0.rawValue, $0.defaultValue, false) }
        let expected =
            ConsoleVariable.engineDefaults.map { ($0.name, $0.defaultValue, $0.isArchived) }
            + server + Self.previousClientList
        let variables = Self.registered.variables
        let names = Array(variables.namesNewestFirst.reversed())
        #expect(names == expected.map(\.0))
        for (name, value, isArchived) in expected {
            #expect(variables.value(named: name) == value, "\(name)")
            #expect(variables.definition(named: name)?.isArchived == isArchived, "\(name)")
        }
    }

    @Test("every variable has help text and a default its kind can read")
    func declarations() {
        let variables = Self.registered.variables
        for name in variables.namesNewestFirst {
            guard let definition = variables.definition(named: name) else {
                Issue.record("\(name) has no definition")
                continue
            }
            #expect(!definition.help.isEmpty, "\(name) has no help")
            switch definition.kind {
            case .number: #expect(Double(definition.defaultValue) != nil, "\(name)")
            case .toggle: #expect(["0", "1"].contains(definition.defaultValue), "\(name)")
            case .text: break
            }
        }
    }

    @Test("cvarlist prints the registered set in name order, flagged as vkQuake does")
    func cvarlist() {
        var interpreter = Self.registered
        interpreter.enqueue("cvarlist\n")
        let lines = interpreter.execute().split(separator: "\n").map(String.init)
        let variables = interpreter.variables
        let names = variables.namesNewestFirst.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        #expect(lines.count == names.count + 1)
        #expect(lines.last == "\(names.count) cvars")
        for (line, name) in zip(lines, names) {
            let flags = variables.definition(named: name)?.flags ?? []
            let mark = (flags.contains(.archive) ? "*" : " ") + (flags.contains(.announce) ? "s" : " ")
            #expect(line == "\(mark) \(name) \"\(variables.value(named: name) ?? "")\"")
        }
        #expect(lines.contains("*  sensitivity \"3\""))
        #expect(lines.contains(" s sv_gravity \"800\""))
        interpreter.enqueue("cvarlist cl_cross\n")
        #expect(
            interpreter.execute()
                == "   cl_crossx \"0\"\n   cl_crossy \"0\"\n2 cvars beginning with \"cl_cross\"\n")
    }
}
