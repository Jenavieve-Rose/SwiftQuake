// SPDX-License-Identifier: GPL-2.0-or-later
// The Swift side of Reference/vkquake/capture_vk.c's asset modes (2.0 Phase 12). Each kind prints the same table
// the vkQuake capture writes, so `Reference/vkquake/verify_assets.py` can compare them byte for byte.
import Foundation
import QuakeAssets
import QuakeImages

/// One `quaketool assets` capture.
///
/// `ToolCommand` makes one from the command line's options with ``init(options:)``, then calls ``run(files:)``
/// against the game's search path. Each kind produces the text table that the matching mode of vkQuake's
/// capture program writes, so the two outputs can be compared byte for byte.
///
/// ```swift
/// let capture = try AssetCapture(options: ["--kind": "images", "--names": "names.txt"])
/// let table = try capture.run(files: files)
/// ```
enum AssetCapture {
    /// `--kind paths --probes <file>`: for each path in the file, the pack or folder the search path finds it
    /// in (`<folder>/<pack>` or `<folder>`), or `-` when it is absent (T12.1).
    case paths(probes: URL)
    /// `--kind bsp --maps <file>`: each listed map decoded under the extended rules, as `BSPCapture` (T12.2).
    case bsp(maps: URL)
    /// `--kind images --names <file>`: each listed name (no extension) as `Image_LoadImage` finds and decodes it:
    /// width, height, `rgba` or `indexed`, and an FNV-1a hash of the pixels, or `-` when absent (T12.5).
    case images(names: URL)

    /// Creates the capture a command line asks for.
    ///
    /// - Parameter options: The command line's options by name: `--kind` picks the capture, and `--probes`,
    ///   `--maps` or `--names` give the input file that kind reads.
    /// - Throws: `ToolCommand.UsageError` when `--kind` is missing or unknown, or its input file isn't named.
    init(options: [String: String]) throws {
        switch options["--kind"] {
        case "paths":
            guard let probes = options["--probes"] else {
                throw ToolCommand.UsageError(description: "--probes is required")
            }
            self = .paths(probes: URL(filePath: probes))
        case "bsp":
            guard let maps = options["--maps"] else { throw ToolCommand.UsageError(description: "--maps is required") }
            self = .bsp(maps: URL(filePath: maps))
        case "images":
            guard let names = options["--names"] else {
                throw ToolCommand.UsageError(description: "--names is required")
            }
            self = .images(names: URL(filePath: names))
        default:
            throw ToolCommand.UsageError(description: "--kind must be paths, bsp or images")
        }
    }

    /// Returns the capture's output table as UTF-8 text.
    ///
    /// Each line of the input file gives one line, or for `.bsp` one block, of output.
    ///
    /// - Parameter files: The game's search path to look things up in.
    /// - Returns: The bytes of the table to write out.
    /// - Throws: The file error when the input file can't be read as UTF-8 text.
    func run(files: GameFileSystem) throws -> [UInt8] {
        switch self {
        case .paths(let probes):
            let paths = try String(contentsOf: probes, encoding: .utf8).split(whereSeparator: \.isNewline)
            return Array(paths.map { "\($0)\t\(Self.source(of: String($0), in: files))\n" }.joined().utf8)
        case .bsp(let maps):
            let paths = try String(contentsOf: maps, encoding: .utf8).split(whereSeparator: \.isNewline)
            return Array(paths.map { BSPCapture.capture(path: String($0), files: files) }.joined().utf8)
        case .images(let names):
            let lines = try String(contentsOf: names, encoding: .utf8).split(whereSeparator: \.isNewline)
            return Array(lines.map { Self.image(String($0), in: files) }.joined().utf8)
        }
    }

    /// Returns where the search path finds a file, for the `paths` kind.
    ///
    /// - Parameters:
    ///   - path: The file's path under the game folders.
    ///   - files: The game's search path.
    /// - Returns: `<folder>/<pack>` or `<folder>`, or `-` when the file is absent.
    private static func source(of path: String, in files: GameFileSystem) -> String {
        guard let file = try? files.file(path) else { return "-" }
        return file.source == file.folder ? file.folder : "\(file.folder)/\(file.source)"
    }

    /// Returns the table line for one image, for the `images` kind.
    ///
    /// - Parameters:
    ///   - name: The image's name without an extension.
    ///   - files: The game's search path.
    /// - Returns: The name, width, height, format and FNV-1a hash of the pixels in hexadecimal, separated by
    ///   tabs, or the name and `-` when the image is absent or doesn't decode. The line ends with a newline.
    private static func image(_ name: String, in files: GameFileSystem) -> String {
        guard let image = try? files.image(named: name) else { return "\(name)\t-\n" }
        let hash = image.pixels.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return "\(name)\t\(image.width)\t\(image.height)\t\(image.format.rawValue)\t\(String(hash, radix: 16))\n"
    }
}
