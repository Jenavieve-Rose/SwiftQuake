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

    static let usage = """
        usage: quaketool program --data <id1 folder>
               quaketool spawn --data <id1 folder> --map <name> [--fields]
               quaketool replay --data <id1 folder> --demo <name> --frames 32,128,256 --out <folder> [--timedemo]
               quaketool render --data <id1 folder> --demo <name> --frames 32,128,256 --out <folder> [--timedemo]
               quaketool encounter --data <id1 folder>
               quaketool route --data <id1 folder> --route <route table> --out <folder>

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
        let directory = URL(filePath: data, directoryHint: .isDirectory)
        switch name {
        case "program":
            self = .program(data: directory)
        case "spawn":
            guard let map = options["--map"] else { throw UsageError(description: "--map is required") }
            self = .spawn(data: directory, map: map, includesFields: flags.contains("--fields"))
        case "replay":
            self = .replay(data: directory, options: try Self.replayOptions(options, flags: flags))
        case "render":
            self = .render(data: directory, options: try Self.replayOptions(options, flags: flags))
        case "encounter":
            self = .encounter(data: directory)
        case "route":
            guard let route = options["--route"], let output = options["--out"] else {
                throw UsageError(description: "--route and --out are required")
            }
            self = .route(
                data: directory, route: URL(filePath: route),
                output: URL(filePath: output, directoryHint: .isDirectory))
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
