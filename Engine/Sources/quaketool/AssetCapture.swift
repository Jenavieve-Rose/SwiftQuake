// SPDX-License-Identifier: GPL-2.0-or-later
// The Swift side of Reference/vkquake/capture_vk.c's asset modes (2.0 Phase 12). Each kind prints the same table
// the vkQuake capture writes, so `Reference/vkquake/verify_assets.py` can compare them byte for byte.
import Foundation
import QuakeAssets
import QuakeImages

/// One `quaketool assets` capture.
enum AssetCapture {
    /// `--kind paths --probes <file>`: for each path in the file, the pack or folder the search path finds it
    /// in (`<folder>/<pack>` or `<folder>`), or `-` when it is absent (T12.1).
    case paths(probes: URL)
    /// `--kind bsp --maps <file>`: each listed map decoded under the extended rules, as `BSPCapture` (T12.2).
    case bsp(maps: URL)
    /// `--kind images --names <file>`: each listed name (no extension) as `Image_LoadImage` finds and decodes it:
    /// width, height, `rgba` or `indexed`, and an FNV-1a hash of the pixels, or `-` when absent (T12.5).
    case images(names: URL)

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

    private static func source(of path: String, in files: GameFileSystem) -> String {
        guard let file = try? files.file(path) else { return "-" }
        return file.source == file.folder ? file.folder : "\(file.folder)/\(file.source)"
    }

    private static func image(_ name: String, in files: GameFileSystem) -> String {
        guard let image = try? files.image(named: name) else { return "\(name)\t-\n" }
        let hash = image.pixels.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return "\(name)\t\(image.width)\t\(image.height)\t\(image.format.rawValue)\t\(String(hash, radix: 16))\n"
    }
}
