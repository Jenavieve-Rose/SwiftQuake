// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeMetalRenderer
import QuakeServer
import QuakeSoftwareRenderer
import QuakeVM

/// One parsed `quaketool` invocation.
///
/// `quaketool` is a headless tool for the checks that compare SwiftQuake with the C reference. The first
/// argument names the command and the rest are `--option value` pairs; `--fields` and `--timedemo` are flags
/// that take no value. Every command needs `--data`, the game's `id1` folder. ``init(arguments:)`` parses the
/// arguments into one case, and ``run()`` carries the command out and returns the bytes to print.
///
/// ```swift
/// let command = try ToolCommand(arguments: ["program", "--data", "/Games/Quake/id1"])
/// let output = try command.run()
/// FileHandle.standardOutput.write(Data(output))
/// ```
enum ToolCommand {
    /// `program --data <id1>`: the facts of the game's `progs.dat`.
    case program(data: URL)
    /// `spawn --data <id1> [--game <folder>] --map <name> [--fields]`: the C reference's spawn trace for a map,
    /// with `--game` naming a mission pack folder beside `id1`.
    case spawn(data: URL, game: String?, map: String, includesFields: Bool)
    /// `replay --data <id1> --demo <name> --frames 32,128,256 --out <dir> [--timedemo]`: plays a demo and writes
    /// its opcode trace and client checkpoints for `Reference/verify_replay.py`.
    case replay(data: URL, options: ReplayCapture.Options)
    /// `render` with the same options: plays a demo through the software renderer and writes the view's stages
    /// and the finished screen at each checkpoint for `Reference/verify_software.py`.
    case render(data: URL, options: ReplayCapture.Options)
    /// `encounter --data <id1>`: the C reference's local-play encounter on `e1m1`, as a table.
    case encounter(data: URL)
    /// `campaign --data <id1> [--game <folder>] --map <name>`: the C reference's campaign checkpoint of a level.
    case campaign(data: URL, game: String?, map: String)
    /// `benchmark --data <id1> [--demo demo1] [--repeats 3] [--sizes 320x200,...]`: timedemo frame times in
    /// both renderers (10.3), or in the software renderer alone at the sizes given.
    case benchmark(data: URL, demos: [String], repeats: Int, sizes: [(Int, Int)]?)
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

    /// The text `quaketool` prints after an error: one line for each command and its options.
    static let usage = """
        usage: quaketool program --data <id1 folder>
               quaketool spawn --data <id1 folder> [--game <folder>] --map <name> [--fields]
               quaketool replay --data <id1 folder> --demo <name> --frames 32,128,256 --out <folder> [--timedemo]
               quaketool render --data <id1 folder> --demo <name> --frames 32,128,256 --out <folder> [--timedemo] [--size 640x480]
               quaketool encounter --data <id1 folder>
               quaketool campaign --data <id1 folder> [--game <folder>] --map <name>
               quaketool benchmark --data <id1 folder> [--demo demo1,demo2,demo3] [--repeats 3] [--sizes 640x480,...]
               quaketool route --data <id1 folder> --route <route table> --out <folder>
               quaketool mix --data <id1 folder> --script <scene> --output <file>
               quaketool save --data <id1 folder> --load <file.sav> --output <file.sav>
               quaketool netpeer --data <id1 folder>

        """

    /// The error thrown when the command line can't be turned into a command.
    ///
    /// `main.swift` prints it after `quaketool:`, then ``usage``, and exits with status 1.
    ///
    /// ```swift
    /// throw ToolCommand.UsageError(description: "--data is required")
    /// ```
    struct UsageError: Error, CustomStringConvertible {
        /// What is wrong, such as `--data is required` or `unknown command`.
        let description: String
    }

    /// Creates a command from the arguments after the program's name.
    ///
    /// Options may come in any order. `--fields` and `--timedemo` are flags; every other `--name` takes the
    /// next argument as its value. If an option is repeated, the last value wins.
    ///
    /// ```swift
    /// let command = try ToolCommand(arguments: ["spawn", "--data", "id1", "--map", "e1m1", "--fields"])
    /// ```
    ///
    /// - Parameter arguments: The command's name, then its options and flags.
    /// - Throws: ``UsageError`` when there are no arguments, an option has no value or doesn't start with
    ///   `--`, `--data` is missing, the command is unknown, or a command's own options are missing or bad.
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

    /// Returns the command that a name and its parsed options describe.
    ///
    /// Each command checks for the options it needs. `benchmark` defaults to `demo1,demo2,demo3` and three
    /// repeats, never fewer than one; a size in `--sizes` that isn't two integers separated by `x` is dropped.
    ///
    /// - Parameters:
    ///   - name: The command's name, such as `spawn`.
    ///   - directory: The game's `id1` folder, from `--data`.
    ///   - options: Every `--name value` pair on the command line, keyed by the name with its dashes.
    ///   - flags: The flags that were given, with their dashes.
    /// - Returns: The matching case of ``ToolCommand``.
    /// - Throws: ``UsageError`` when a required option is missing, a value is malformed or `name` is unknown.
    private static func command(
        named name: String, data directory: URL, options: [String: String], flags: Set<String>
    ) throws -> ToolCommand {
        switch name {
        case "program":
            return .program(data: directory)
        case "spawn":
            guard let map = options["--map"] else { throw UsageError(description: "--map is required") }
            return .spawn(
                data: directory, game: options["--game"], map: map, includesFields: flags.contains("--fields"))
        case "replay":
            return .replay(data: directory, options: try replayOptions(options, flags: flags))
        case "render":
            return .render(data: directory, options: try replayOptions(options, flags: flags))
        case "benchmark":
            let demos = (options["--demo"] ?? "demo1,demo2,demo3").split(separator: ",").map(String.init)
            let sizes = options["--sizes"].map { list in
                list.split(separator: ",").compactMap { size -> (Int, Int)? in
                    let parts = size.split(separator: "x").compactMap { Int($0) }
                    return parts.count == 2 ? (parts[0], parts[1]) : nil
                }
            }
            return .benchmark(
                data: directory, demos: demos, repeats: max(1, Int(options["--repeats"] ?? "3") ?? 3), sizes: sizes)
        case "campaign":
            guard let map = options["--map"] else { throw UsageError(description: "--map is required") }
            return .campaign(data: directory, game: options["--game"], map: map)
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
    ///
    /// Commands that write files (`route` and `mix`) print nothing. `netpeer` doesn't return: it serves the
    /// game over standard input and output until it ends.
    ///
    /// ```swift
    /// let output = try ToolCommand.program(data: idOneFolder).run()
    /// ```
    ///
    /// - Returns: The bytes for standard output; empty when the command's result is in files.
    /// - Throws: Any error from loading the game's files, running the command or writing its output.
    func run() throws -> [UInt8] {
        switch self {
        case .program(let data):
            let program = try Self.loadProgram(GameAssets(directory: data))
            return Array(ProgramFacts(program).description.utf8)
        case .spawn(let data, let game, let map, let includesFields):
            let assets = try GameAssets(files: GameFileSystem(directory: data, game: game))
            let level = try GameServer.spawnLevel(
                named: map, map: try assets.map(named: map), program: try Self.loadProgram(assets),
                resources: assets, recordsTrace: includesFields)
            return SpawnTrace(level, includesFields: includesFields).bytes
        case .replay(let data, let options):
            return Array(try ReplayCapture(options: options).run(assets: GameAssets(directory: data)).utf8)
        case .render(let data, let options):
            return Array(try RenderCapture(options: options).run(assets: GameAssets(directory: data)).utf8)
        case .benchmark(let data, let demos, let repeats, let sizes):
            return Array(try Self.benchmarkTable(data: data, demos: demos, repeats: repeats, sizes: sizes).utf8)
        case .campaign(let data, let game, let map):
            let assets = try GameAssets(files: GameFileSystem(directory: data, game: game))
            return Array(try ScriptedPlay.campaign(assets: assets, map: map).utf8)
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

    /// Returns every demo's timedemo frame times in each benchmark configuration, as one table.
    ///
    /// The table starts with `Benchmark.header` and has the rows `Benchmark/run(assets:)` returns for each demo
    /// and configuration, run on the main actor.
    ///
    /// - Parameters:
    ///   - data: The game's `id1` folder.
    ///   - demos: The names of the demos to time.
    ///   - repeats: How many times each configuration plays each demo.
    ///   - sizes: Software screen sizes as width and height pairs, or `nil` for the standard configurations
    ///     (see ``benchmarkConfigurations(demo:repeats:softwareSizes:)``).
    /// - Returns: The finished table as text.
    /// - Throws: Any error from loading the game's files or running a benchmark.
    private static func benchmarkTable(
        data: URL, demos: [String], repeats: Int, sizes: [(Int, Int)]?
    ) throws -> String {
        let assets = try GameAssets(directory: data)
        return try MainActor.assumeIsolated {
            var table = Benchmark.header
            for demo in demos {
                for configuration in Self.benchmarkConfigurations(demo: demo, repeats: repeats, softwareSizes: sizes) {
                    table += try Benchmark(configuration: configuration).run(assets: assets)
                }
            }
            return table
        }
    }

    /// Returns the capture options that `replay` and `render` share.
    ///
    /// `--frames` defaults to `32,128,256`, and every frame number must be a positive integer. `--size`
    /// is two integers separated by `x`, such as `640x480`, and is optional.
    ///
    /// - Parameters:
    ///   - options: Every `--name value` pair on the command line.
    ///   - flags: The flags that were given; `--timedemo` selects timedemo playback.
    /// - Returns: The demo, checkpoint frames, output folder and screen size.
    /// - Throws: ``UsageError`` when `--demo` or `--out` is missing, or `--frames` or `--size` is malformed.
    private static func replayOptions(_ options: [String: String], flags: Set<String>) throws -> ReplayCapture.Options {
        guard let demo = options["--demo"], let output = options["--out"] else {
            throw UsageError(description: "--demo and --out are required")
        }
        let frames = try (options["--frames"] ?? "32,128,256").split(separator: ",").map { text in
            guard let frame = Int(text), frame > 0 else { throw UsageError(description: "bad frame number \(text)") }
            return frame
        }
        let size = try options["--size"].map { text -> (width: Int, height: Int) in
            let parts = text.split(separator: "x").compactMap { Int($0) }
            guard parts.count == 2 else { throw UsageError(description: "bad size \(text): use 640x480") }
            return (parts[0], parts[1])
        }
        return ReplayCapture.Options(
            demo: demo, isTimedemo: flags.contains("--timedemo"), checkpoints: Set(frames),
            output: URL(filePath: output, directoryHint: .isDirectory), screenSize: size)
    }

    /// Returns the game's `progs.dat` as a loaded program.
    ///
    /// - Parameter assets: The game's files.
    /// - Returns: The program read from `progs.dat`.
    /// - Throws: An error when `progs.dat` is missing or malformed.
    private static func loadProgram(_ assets: GameAssets) throws -> QuakeProgram {
        let file = try assets.files.file("progs.dat")
        return try QuakeProgram(data: file.contents, file: file.path)
    }

    /// Returns the benchmark configurations for one demo.
    ///
    /// By default these are the software renderer at WinQuake's 320 by 200 and its largest modes, and Metal
    /// in a 1080p window and a 14-inch Retina window, at classic and native resolution. With `softwareSizes`,
    /// they are the software renderer at those sizes only. The software render target is twice the screen's
    /// size in each direction.
    ///
    /// ```swift
    /// let configurations = ToolCommand.benchmarkConfigurations(demo: "demo1", repeats: 3)
    /// ```
    ///
    /// - Parameters:
    ///   - demo: The name of the demo to time.
    ///   - repeats: How many times each configuration plays the demo.
    ///   - softwareSizes: Software screen sizes as width and height pairs, or `nil` for the standard set.
    /// - Returns: The configurations in the order they run: software first, then Metal.
    static func benchmarkConfigurations(
        demo: String, repeats: Int, softwareSizes: [(Int, Int)]? = nil
    ) -> [Benchmark.Configuration] {
        let software = (softwareSizes ?? [(320, 200), (640, 480), (1280, 1024)]).map { width, height in
            Benchmark.Configuration(
                demo: demo, backend: .software, screen: ScreenGeometry(width: width, height: height),
                targetWidth: width * 2, targetHeight: height * 2, resolution: .classic, repeats: repeats)
        }
        let metal = [(1920, 1080, RenderResolution.classic), (1920, 1080, .native), (3024, 1964, .native)].map {
            width, height, resolution in
            Benchmark.Configuration(
                demo: demo, backend: .metal, screen: .classic, targetWidth: width, targetHeight: height,
                resolution: resolution, repeats: repeats)
        }
        return softwareSizes == nil ? software + metal : software
    }
}
