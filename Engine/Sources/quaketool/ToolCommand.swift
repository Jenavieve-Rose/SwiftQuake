// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeVM

/// One parsed `quaketool` invocation.
enum ToolCommand {
    /// `program --data <id1>`: the facts of the game's `progs.dat`.
    case program(data: URL)
    /// `spawn --data <id1> --map <name> [--fields]`: the C reference's spawn trace for a map.
    case spawn(data: URL, map: String, includesFields: Bool)
    /// `replay --data <id1> --demo <name> --frames 32,128,256 --out <dir> [--timedemo]`: plays a demo and writes
    /// its opcode trace and client checkpoints for `Reference/verify_replay.py`.
    case replay(data: URL, options: ReplayCapture.Options)
    /// `render` with the same options: plays a demo through the software renderer and writes the view's stages
    /// and the finished screen at each checkpoint for `Reference/verify_software.py`.
    case render(data: URL, options: ReplayCapture.Options)
    /// `encounter --data <id1>`: the C reference's local-play encounter on `e1m1`, as a table.
    case encounter(data: URL)
    /// `route --data <id1> --route <table> --out <folder>`: walks the route to `e1m2` and writes
    /// `route.tsv` and `contacts.tsv` for `Reference/verify_encounter.py`.
    case route(data: URL, route: URL, output: URL)
    /// `mix --data <id1> --script <scene> --output <file>`: mixes a sound scene on `e1m1` into raw 16-bit
    /// stereo for `Reference/verify_mix.py`.
    case mix(data: URL, script: URL, output: URL)
    /// `save --data <id1> --load <file.sav> --output <file.sav>`: loads a save and saves it again at once,
    /// for `Reference/verify_save.py`.
    case save(data: URL, input: URL, output: URL)
    /// `netpeer --data <id1>`: a game in real time driven over standard input, for
    /// `Reference/verify_network.py`.
    case netpeer(data: URL)

    static let usage = """
        usage: quaketool program --data <id1 folder>
               quaketool spawn --data <id1 folder> --map <name> [--fields]
               quaketool replay --data <id1 folder> --demo <name> --frames 32,128,256 --out <folder> [--timedemo]
               quaketool render --data <id1 folder> --demo <name> --frames 32,128,256 --out <folder> [--timedemo]
               quaketool encounter --data <id1 folder>
               quaketool route --data <id1 folder> --route <route table> --out <folder>
               quaketool mix --data <id1 folder> --script <scene> --output <file>
               quaketool save --data <id1 folder> --load <file.sav> --output <file.sav>
               quaketool netpeer --data <id1 folder>

        """

    struct UsageError: Error, CustomStringConvertible {
        let description: String
    }

    init(arguments: [String]) throws {
        guard let name = arguments.first else { throw UsageError(description: "no command given") }
        var options: [String: String] = [:]
        var flags: Set<String> = []
        var remaining = arguments.dropFirst()[...]
        while let option = remaining.popFirst() {
            if option == "--fields" || option == "--timedemo" {
                flags.insert(option)
            } else if let value = remaining.popFirst(), option.hasPrefix("--") {
                options[option] = value
            } else {
                throw UsageError(description: "unexpected argument \(option)")
            }
        }
        guard let data = options["--data"] else { throw UsageError(description: "--data is required") }
        self = try Self.command(
            named: name, data: URL(filePath: data, directoryHint: .isDirectory), options: options, flags: flags)
    }

    private static func command(
        named name: String, data directory: URL, options: [String: String], flags: Set<String>
    ) throws -> ToolCommand {
        switch name {
        case "program":
            return .program(data: directory)
        case "spawn":
            guard let map = options["--map"] else { throw UsageError(description: "--map is required") }
            return .spawn(data: directory, map: map, includesFields: flags.contains("--fields"))
        case "replay":
            return .replay(data: directory, options: try replayOptions(options, flags: flags))
        case "render":
            return .render(data: directory, options: try replayOptions(options, flags: flags))
        case "encounter":
            return .encounter(data: directory)
        case "route":
            guard let route = options["--route"], let output = options["--out"] else {
                throw UsageError(description: "--route and --out are required")
            }
            return .route(
                data: directory, route: URL(filePath: route),
                output: URL(filePath: output, directoryHint: .isDirectory))
        case "mix":
            guard let script = options["--script"], let output = options["--output"] else {
                throw UsageError(description: "--script and --output are required")
            }
            return .mix(data: directory, script: URL(filePath: script), output: URL(filePath: output))
        case "save":
            guard let input = options["--load"], let output = options["--output"] else {
                throw UsageError(description: "--load and --output are required")
            }
            return .save(data: directory, input: URL(filePath: input), output: URL(filePath: output))
        case "netpeer":
            return .netpeer(data: directory)
        default:
            throw UsageError(description: "unknown command \(name)")
        }
    }

    /// Runs the command and returns what it prints, as raw 8-bit text.
    func run() throws -> [UInt8] {
        switch self {
        case .program(let data):
            let program = try Self.loadProgram(GameAssets(directory: data))
            return Array(ProgramFacts(program).description.utf8)
        case .spawn(let data, let map, let includesFields):
            let assets = try GameAssets(directory: data)
            var spawner = LevelSpawner(program: try Self.loadProgram(assets), resources: assets)
            spawner.recordsTrace = includesFields
            let level = try spawner.spawn(try assets.map(named: map), named: map)
            return SpawnTrace(level, includesFields: includesFields).bytes
        case .replay(let data, let options):
            return Array(try ReplayCapture(options: options).run(assets: GameAssets(directory: data)).utf8)
        case .render(let data, let options):
            return Array(try RenderCapture(options: options).run(assets: GameAssets(directory: data)).utf8)
        case .encounter(let data):
            return Array(try ScriptedPlay.encounter(assets: GameAssets(directory: data)).utf8)
        case .route(let data, let route, let output):
            let legs = try ScriptedPlay.Waypoint.parse(String(contentsOf: route, encoding: .utf8))
            let record = try ScriptedPlay.route(legs, assets: GameAssets(directory: data))
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try Data(record.table.utf8).write(to: output.appending(path: "route.tsv"))
            try Data(record.contacts.utf8).write(to: output.appending(path: "contacts.tsv"))
            return []
        case .mix(let data, let script, let output):
            let text = try String(contentsOf: script, encoding: .utf8)
            try Data(try ScriptedMix.mix(script: text, assets: GameAssets(directory: data))).write(to: output)
            return []
        case .save(let data, let input, let output):
            return Array(
                try ScriptedSave.resave(assets: GameAssets(directory: data), input: input, output: output).utf8)
        case .netpeer(let data):
            try NetworkPeer.run(assets: GameAssets(directory: data))
        }
    }

    private static func replayOptions(_ options: [String: String], flags: Set<String>) throws -> ReplayCapture.Options {
        guard let demo = options["--demo"], let output = options["--out"] else {
            throw UsageError(description: "--demo and --out are required")
        }
        let frames = try (options["--frames"] ?? "32,128,256").split(separator: ",").map { text in
            guard let frame = Int(text), frame > 0 else { throw UsageError(description: "bad frame number \(text)") }
            return frame
        }
        return ReplayCapture.Options(
            demo: demo, isTimedemo: flags.contains("--timedemo"), checkpoints: Set(frames),
            output: URL(filePath: output, directoryHint: .isDirectory))
    }

    private static func loadProgram(_ assets: GameAssets) throws -> QuakeProgram {
        let file = try assets.files.file("progs.dat")
        return try QuakeProgram(data: file.contents, file: file.path)
    }
}
