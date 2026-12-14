// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeFoundation

extension ToolCommand {
    /// Returns the command called `name`, built from the options and flags that followed it.
    ///
    /// Each command checks for the options it needs and fills in defaults for the rest, such as
    /// `--profile classic` for `spawn` and `--map e1m1` for `encounter`.
    ///
    /// ```swift
    /// let command = try ToolCommand.command(
    ///     named: "spawn", data: directory, options: ["--map": "e1m1"], flags: [])
    /// ```
    ///
    /// - Parameters:
    ///   - name: The command's name, such as `spawn` or `assets`.
    ///   - directory: The game's data folder.
    ///   - options: The command line's options with values, by name including the leading dashes.
    ///   - flags: The command line's options without values, including the leading dashes.
    /// - Returns: The command to run.
    /// - Throws: `UsageError` when `name` is unknown, a required option is missing or a value is malformed.
    static func command(
        named name: String, data directory: URL, options: [String: String], flags: Set<String>
    ) throws -> ToolCommand {
        switch name {
        case "program":
            return .program(data: directory)
        case "spawn":
            guard let map = options["--map"] else { throw UsageError(description: "--map is required") }
            guard let profile = EngineProfile(rawValue: options["--profile"] ?? "classic") else {
                throw UsageError(description: "--profile must be classic or extended")
            }
            return .spawn(
                data: directory, game: options["--game"], map: map, includesFields: flags.contains("--fields"),
                profile: profile)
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
            let profile = try options["--profile"].map { name throws(UsageError) in
                guard let profile = EngineProfile(rawValue: name) else {
                    throw UsageError(description: "--profile must be classic or extended")
                }
                return profile
            }
            return .encounter(
                data: directory, game: options["--game"], map: options["--map"] ?? "e1m1", profile: profile)
        case "undrawn":
            guard let map = options["--map"] else { throw UsageError(description: "--map is required") }
            let profile = try options["--profile"].map { name throws(UsageError) in
                guard let profile = EngineProfile(rawValue: name) else {
                    throw UsageError(description: "--profile must be classic or extended")
                }
                return profile
            }
            let capture = UndrawnCapture(map: map, profile: profile)
            return .undrawn(data: directory, game: options["--game"], capture: capture)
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
        case "wire":
            if let demo = options["--demo"] { return .wire(data: directory, target: .demo(demo)) }
            if flags.contains("--encounter") { return .wire(data: directory, target: .encounter) }
            guard let map = options["--map"] else {
                throw UsageError(description: "--demo, --encounter or --map is required")
            }
            return .wire(data: directory, target: .campaign(game: options["--game"], map: map))
        case "profile":
            guard let map = options["--map"] else { throw UsageError(description: "--map is required") }
            guard let requested = Int32(options["--protocol"] ?? "15") else {
                throw UsageError(description: "--protocol takes a number")
            }
            return .profile(data: directory, game: options["--game"], map: map, requestedProtocol: requested)
        case "assets":
            return .assets(data: directory, game: options["--game"], capture: try AssetCapture(options: options))
        default:
            throw UsageError(description: "unknown command \(name)")
        }
    }

    /// Returns the options shared by the `replay` and `render` commands.
    ///
    /// - Parameters:
    ///   - options: The command line's options with values. `--demo` and `--out` are required; `--frames` is a
    ///     comma-separated list of positive frame numbers (default `32,128,256`) and `--size` is `WIDTHxHEIGHT`.
    ///   - flags: The command line's options without values; `--timedemo` selects timed playback.
    /// - Returns: The replay options.
    /// - Throws: `UsageError` when a required option is missing or a frame number or size is malformed.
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
}
